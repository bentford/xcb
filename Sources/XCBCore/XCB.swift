import Foundation

public enum XCB {
    /// Runs xcb with the full argv (including the executable name) and returns the exit status.
    public static func main(_ argv: [String]) -> Int32 {
        do {
            try run(Array(argv.dropFirst()))
            return 0
        } catch let exit as ExitCode {
            return exit.code
        } catch {
            echoError("\(red)Error: \(error)\(reset)")
            return 1
        }
    }

    static func run(_ args: [String]) throws {
        switch args.first {
        case "--parse-build-settings":
            // Hidden subcommand for tests: read showBuildSettings output on stdin,
            // print the parsed app name + path (tab-delimited). Not documented in usage.
            let input = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
            if let app = Parsers.appProduct(inBuildSettings: input) {
                echo("\(app.name)\t\(app.directory)")
            }
            return
        case "--version", "-v":
            echo("xcb \(xcbVersion)")
            return
        case "--update":
            try Updater.run(dryRun: args.dropFirst().first == "--dry-run")
            return
        default:
            break
        }

        let config = ConfigFile()
        var options = Options()
        options.apply(config: config.load())
        do {
            try options.parse(args)
        } catch let error as UsageError {
            if let message = error.message {
                echo(message)
            }
            echo(options.usage())
            throw ExitCode(1)
        }

        try App(options: options, config: config).execute()
    }
}

/// Executes a parsed command. Split across extensions by action.
final class App {
    var options: Options
    let config: ConfigFile

    /// `-destination` value for xcodebuild, set by `validateDestination()`.
    var destination = ""

    init(options: Options, config: ConfigFile) {
        self.options = options
        self.config = config
    }

    /// `test coverage --last-results` reports on an existing .xcresult instead of running tests.
    var reusesResults: Bool {
        options.action == .coverage && options.lastResults
    }

    func execute() throws {
        switch options.action {
        case .select:
            try select(options.selectTarget!)
            return
        case .setup:
            try selectWorkspace()
            try selectScheme()
            try selectDestination()
            return
        case .purge:
            try purge()
            return
        case .log:
            try log()
            return
        case .show:
            try show(options.showTarget)
            return
        case .trace:
            try trace()
            return
        case .traceReport:
            try traceReport()
            return
        default:
            break
        }

        if options.lastResults && options.action != .coverage {
            echo("\(yellow)⚠ --last-results is ignored in \(options.action.rawValue) action (it's for test coverage)\(reset)")
            options.lastResults = false
        }

        // Warn about test-run flags when no tests will run
        let ignoredBecause = reusesResults ? "with --last-results, which doesn't run tests"
            : "in \(options.action.rawValue) action"
        let runsTests = [.test, .coverage].contains(options.action) && !reusesResults
        if !options.onlyTesting.isEmpty && !runsTests {
            echo("\(yellow)⚠ --only-testing is ignored \(ignoredBecause)\(reset)")
            options.onlyTesting = []
        }
        if !options.skipTesting.isEmpty && !runsTests {
            echo("\(yellow)⚠ --skip-testing is ignored \(ignoredBecause)\(reset)")
            options.skipTesting = []
        }
        if options.withoutBuilding && !runsTests {
            echo("\(yellow)⚠ --without-building is ignored \(ignoredBecause)\(reset)")
            options.withoutBuilding = false
        }

        var xcresultPath = ""
        if reusesResults {
            if !options.dryRun {
                echo("\(blue)🔍 Searching for most recent .xcresult...\(reset)")
                guard let found = findMostRecentXcresult(matching: options.scheme) else {
                    echo("\(red)Error: No .xcresult found in current directory or DerivedData\(reset)")
                    echo("\(yellow)Tip: Run tests with coverage first\(reset)")
                    throw ExitCode(1)
                }
                xcresultPath = found
                echo("\(green)✓ Found: \(basename(found))\(reset)")
            }
        } else {
            if options.scheme.isEmpty {
                echo("\(red)Error: Scheme is required\(reset)")
                echo("\(yellow)Tip: Run 'xcb select scheme' or pass -s <scheme>\(reset)")
                throw ExitCode(1)
            }
            try validateDestination()
        }

        switch options.action {
        case .clean: try clean()
        case .build: try build(andRun: false)
        case .buildRun: try build(andRun: true)
        case .run: try runLastBuild()
        case .test, .coverage: try test(xcresultPath: xcresultPath)
        case .select, .setup, .purge, .log, .show, .trace, .traceReport: break
        }
    }

    func validateDestination() throws {
        if options.workspace.isEmpty {
            echo("\(red)Error: Workspace is not set\(reset)")
            echo("\(yellow)Tip: Run 'xcb select workspace' or pass -w <workspace>\(reset)")
            throw ExitCode(1)
        }

        // Default to simulator for backward compatibility
        if options.destinationType.isEmpty {
            options.destinationType = "simulator"
        }

        switch options.destinationType {
        case "simulator":
            if options.simulatorID.isEmpty {
                echo("\(red)Error: Simulator is not set\(reset)")
                echo("\(yellow)Tip: Run 'xcb select simulator' or pass --simulator-id <uuid>\(reset)")
                throw ExitCode(1)
            }
            destination = destinationSpecifier(for: options.simulatorID)
            lookUpSimulatorName()
        case "device":
            if options.deviceID.isEmpty {
                echo("\(red)Error: Device identifier is not set\(reset)")
                echo("\(yellow)Tip: Run 'xcb select device' or pass --device-id <uuid>\(reset)")
                throw ExitCode(1)
            }
            destination = destinationSpecifier(for: options.deviceID)
        default:
            echo("\(red)Error: Unknown destination type '\(options.destinationType)'\(reset)")
            echo("\(yellow)Tip: Use 'simulator' or 'device'\(reset)")
            throw ExitCode(1)
        }
    }

    /// Fill in the simulator's name and OS from simctl when they aren't known, as when
    /// --simulator-id names a simulator other than the one saved in .xcbrc.
    /// Leaves them empty if simctl doesn't list it, so the header shows the ID.
    /// Skipped for --dry-run, which shows the ID instead of waiting on simctl.
    func lookUpSimulatorName() {
        guard options.simulatorName.isEmpty, !options.dryRun else { return }
        let output = Shell.capture(["xcrun", "simctl", "list", "devices", "available"]).output
        let simulators = Parsers.simulators(inSimctl: output)
        guard let found = simulators.first(where: { $0.id.caseInsensitiveCompare(options.simulatorID) == .orderedSame }) else { return }
        options.simulatorName = found.name
        options.simulatorOS = found.os
    }

    /// `-destination` value for the simulator or device with `id`, by destination type.
    func destinationSpecifier(for id: String) -> String {
        options.destinationType == "device" ? "platform=iOS,id=\(id)" : "platform=iOS Simulator,id=\(id)"
    }

    // MARK: - Shared helpers

    /// Connected physical iOS devices, or nil when devicectl fails or its output can't be read.
    func connectedDevices() -> [Parsers.Device]? {
        let jsonPath = NSTemporaryDirectory() + "xcb-devices-\(ProcessInfo.processInfo.processIdentifier).json"
        defer { try? FileManager.default.removeItem(atPath: jsonPath) }
        let result = Shell.capture(["xcrun", "devicectl", "list", "devices", "--json-output", jsonPath])
        guard result.status == 0, let data = FileManager.default.contents(atPath: jsonPath) else { return nil }
        return try? Parsers.devices(inDevicectlJSON: data)
    }

    /// Fails fast when the selected device is not connected, instead of after xcodebuild
    /// resolves the package graph and reports only "Unable to find a device matching…".
    /// If devicectl itself fails, warns and lets xcodebuild try.
    func requireConnectedDevice() throws {
        guard options.destinationType == "device" else { return }
        echo("\(blue)Checking device...\(reset)")
        guard let devices = connectedDevices() else {
            echo("\(yellow)⚠ Could not list devices with devicectl; skipping the connection check\(reset)")
            return
        }
        if devices.contains(where: { $0.matches(options.deviceID) }) { return }

        echo("\(red)Error: \(options.deviceName.or(options.deviceID)) is not connected\(reset)")
        echo("\(yellow)Tip: Unlock it, connect via USB or the same network, and accept \"Trust This Computer\"\(reset)")
        if devices.isEmpty {
            echo("\(yellow)No iOS devices are connected\(reset)")
        } else {
            echo("\(yellow)Connected devices (switch with 'xcb select device'):\(reset)")
            Parsers.sorted(devices).forEach { echo("\(yellow)  \($0.name) — \($0.model) (iOS \($0.os))\(reset)") }
        }
        playSound(1)
        throw ExitCode(1)
    }

    func requireXcbeautify() throws {
        if Shell.which("xcbeautify") == nil {
            echo("\(red)Error: xcbeautify is not installed\(reset)")
            echo("\(yellow)Install with: brew install xcbeautify\(reset)")
            throw ExitCode(1)
        }
    }

    func playSound(_ status: Int32) {
        guard options.audible, Shell.which("afplay") != nil else { return }
        let sound = status == 0 ? "/System/Library/Sounds/Glass.aiff" : "/System/Library/Sounds/Basso.aiff"
        Shell.spawnDetached(["afplay", sound])
    }

    /// Print the destination line for status output. `all` adds how many more
    /// destinations are selected (for build and run); other actions use only the first.
    func showDestination(all: Bool = false) {
        let more = all && options.hasMultipleDestinations ? " + \(options.destinationIDs.count - 1) more" : ""
        if options.destinationType == "device" {
            echo("   Destination: \(options.deviceName.or(options.deviceID)) device\(more)")
        } else {
            var label = options.simulatorName.or(options.simulatorID)
            if !options.simulatorOS.isEmpty {
                label += " (iOS \(options.simulatorOS))"
            }
            echo("   Destination: \(label) simulator\(more)")
        }
    }

    /// Header line when xcodebuild won't check packages for updates, saying where that was
    /// set, since a setting saved in .xcbrc is easy to forget.
    func showPackageUpdates() {
        guard options.skipPackageUpdates else { return }
        let source = options.skipPackageUpdatesFromConfig
            ? "SKIP_PACKAGE_UPDATES in .xcbrc; pass --no-skip-package-updates to check"
            : "--skip-package-updates"
        echo("   Packages: not checking for updates (\(source))")
    }

    /// Print a dry-run command in yellow, one argument per line with `\` continuations.
    func showCommand(_ command: String, _ arguments: [String]) {
        let all = [command] + arguments.map { "    \($0)" }
        for (index, line) in all.enumerated() {
            let continuation = index < all.count - 1 ? " \\" : ""
            echo("\(yellow)\(line)\(continuation)\(reset)")
        }
    }

    func xcodebuild(_ verb: String, quiet: Bool = false, _ extra: [String] = []) -> [String] {
        var args = ["xcodebuild", verb]
        if quiet {
            args.append("-quiet")
        }
        args += ["-workspace", options.workspace, "-scheme", options.scheme, "-destination", destination]
        // Opt-in: checking remote packages adds ~20 s per run on large workspaces, but
        // skipping it can leave packages stale after Package.resolved changes.
        if options.skipPackageUpdates {
            args.append("-skipPackageUpdates")
        }
        return args + extra
    }

    /// Dry-run lines for the standard -workspace/-scheme/-destination arguments.
    var targetArguments: [String] {
        [
            "-workspace \"\(options.workspace)\"",
            "-scheme \"\(options.scheme)\"",
            "-destination \"\(destination)\"",
        ] + (options.skipPackageUpdates ? ["-skipPackageUpdates"] : [])
    }

    func buildLogPath(_ timestamp: String = timestamp()) -> String {
        "/tmp/xcodebuild-\(options.scheme)-\(timestamp).log"
    }

    /// Run xcodebuild through xcbeautify, keeping the raw log for the error summary.
    func runBeautified(_ args: [String], logPath: String) throws -> Int32 {
        try Shell.runTee(args, logPath: logPath, filter: ["xcbeautify"])
    }

    /// Runs `xcodebuild clean`, printing only its last line of output.
    func runClean() -> Int32 {
        let (status, output) = Shell.capture(xcodebuild("clean"), mergeStderr: true)
        if let last = output.split(separator: "\n").last {
            echo(String(last))
        }
        return status
    }
}
