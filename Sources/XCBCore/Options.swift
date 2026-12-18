import Foundation

enum Action: String {
    case select, setup, purge, clean, build
    case buildRun = "build-run"
    case run, test, coverage, log, show, trace
    case traceReport = "trace-report"
}

enum SelectTarget: String {
    case workspace, scheme, destination, simulator, device, subsystem
}

/// What `purge` removes. Nil (bare `purge`) removes both.
enum PurgeTarget: String {
    case coverage, traces
}

/// Settings from `.xcbrc` (saved via `select` commands) overridden by CLI flags.
struct Options {
    var workspace = ""
    var simulatorName = ""    // Human-readable simulator name (for display only)
    var simulatorID = ""      // simctl UUID for simulator
    var simulatorOS = ""      // iOS version for simulator (for display only)
    var scheme = ""
    var destinationType = ""  // "simulator" or "device"
    var deviceID = ""         // Physical device UDID (select device) or CoreDevice ID; compare with Device.matches
    var deviceName = ""       // Human-readable device name (for display only)
    var subsystem = ""        // os_log subsystem for `log` (defaults to the app's bundle ID)
    /// More simulators or devices to install and launch on, besides `simulatorID` / `deviceID`
    /// (`SIMULATOR_IDS` / `DEVICE_IDS` in `.xcbrc`, saved by `select ... --multiple`).
    var extraSimulatorIDs: [String] = []
    var extraDeviceIDs: [String] = []

    var action: Action = .build
    var selectTarget: SelectTarget?
    var showTarget: ShowTarget?
    var purgeTarget: PurgeTarget?
    var lastResults = false
    var withoutBuilding = false
    var detailed = false
    var onlyTesting: [String] = []  // xcodebuild -only-testing: identifiers
    var skipTesting: [String] = []  // xcodebuild -skip-testing: identifiers
    var force = false
    var filter = ""
    var filterScheme = false
    var dryRun = false
    var clean = false
    var audible = false
    var quiet = false
    var fastAppLookup = true
    var skipPackageUpdates = false
    /// Whether `skipPackageUpdates` came from `.xcbrc` rather than a flag, so the header can say so.
    var skipPackageUpdatesFromConfig = false
    /// `ENABLE_ONLY_ACTIVE_RESOURCES` for builds, when set by a flag or `.xcbrc`.
    /// Nil leaves the default: off with several destinations, the project's own otherwise.
    var onlyActiveResources: Bool?
    /// Whether `onlyActiveResources` came from `.xcbrc` rather than a flag, so the header can say so.
    var onlyActiveResourcesFromConfig = false
    /// `select simulator` / `select device`: pick several.
    var multiple = false
    var categories: [String] = []
    var logLevel = "debug"
    /// `trace report`: the .trace to summarize (default: the latest one xcb recorded).
    var tracePath = ""
    /// `trace`: how long to record, as xctrace's --time-limit (e.g. 10s). Empty: until Ctrl+C.
    var traceDuration = ""
    /// `trace`: launch the app under the profiler instead of attaching to it.
    var fromLaunch = false
    /// `trace`, `trace report`: the report as JSON.
    var json = false
    /// `trace`, `trace report`: show system functions too.
    var includeSystem = false
    /// `trace`, `trace report`: how many of the heaviest functions to list (default 20).
    var top: Int?

    /// An on/off `.xcbrc` value: 1/true/yes/on or 0/false/no/off, any case. Nil for anything
    /// else, so a typo keeps the default.
    static func onOff(_ value: String?) -> Bool? {
        switch value?.lowercased() {
        case "1", "true", "yes", "on": true
        case "0", "false", "no", "off": false
        default: nil
        }
    }

    /// A comma-separated `.xcbrc` list, with blanks dropped. Nil if the key isn't there.
    static func idList(_ value: String?) -> [String]? {
        value.map { $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
    }

    /// Every selected simulator or device for the destination type, the primary first,
    /// without repeats. Devices compare ignoring case, like `Device.matches`.
    var destinationIDs: [String] {
        let device = destinationType == "device"
        let primary = device ? deviceID : simulatorID
        var ids: [String] = []
        for id in [primary] + (device ? extraDeviceIDs : extraSimulatorIDs) where !id.isEmpty {
            if !ids.contains(where: { $0.caseInsensitiveCompare(id) == .orderedSame }) {
                ids.append(id)
            }
        }
        return ids
    }

    /// Whether more than one simulator or device is selected.
    var hasMultipleDestinations: Bool {
        destinationIDs.count > 1
    }

    /// Apply saved defaults from `.xcbrc`.
    mutating func apply(config: [String: String]) {
        workspace = config["WORKSPACE"] ?? workspace
        simulatorName = config["SIMULATOR_NAME"] ?? simulatorName
        simulatorID = config["SIMULATOR_ID"] ?? simulatorID
        simulatorOS = config["SIMULATOR_OS"] ?? simulatorOS
        scheme = config["SCHEME"] ?? scheme
        destinationType = config["DESTINATION_TYPE"] ?? destinationType
        deviceID = config["DEVICE_ID"] ?? deviceID
        deviceName = config["DEVICE_NAME"] ?? deviceName
        subsystem = config["LOG_SUBSYSTEM"] ?? subsystem
        if let skip = Self.onOff(config["SKIP_PACKAGE_UPDATES"]) {
            skipPackageUpdates = skip
            skipPackageUpdatesFromConfig = skip
        }
        fastAppLookup = Self.onOff(config["FAST_APP_LOOKUP"]) ?? fastAppLookup
        if let only = Self.onOff(config["ONLY_ACTIVE_RESOURCES"]) {
            onlyActiveResources = only
            onlyActiveResourcesFromConfig = true
        }
        extraSimulatorIDs = Self.idList(config["SIMULATOR_IDS"]) ?? extraSimulatorIDs
        extraDeviceIDs = Self.idList(config["DEVICE_IDS"]) ?? extraDeviceIDs

        // Backward compatibility: migrate IPHONE_NAME from old .xcbrc files
        let legacyName = config["IPHONE_NAME"] ?? ""
        let legacyOS = config["OS_VERSION"] ?? ""
        if !legacyName.isEmpty && simulatorName.isEmpty {
            simulatorName = legacyName
        }
        // Detect old config that can't be auto-migrated (name/version but no UUID)
        if !(legacyName + legacyOS).isEmpty && simulatorID.isEmpty {
            echo("\(yellow)Note: Your .xcbrc uses the old IPHONE_NAME/OS_VERSION format.\(reset)")
            echo("\(yellow)Run 'xcb select simulator' to update your config.\(reset)")
            echo("")
        }
    }
}

/// Invalid command line: print the message (if any) followed by usage, then exit 1.
struct UsageError: Error {
    let message: String?
    init(_ message: String? = nil) { self.message = message }
}

extension Options {
    /// Parse `<action> [sub-action] [flags...]` on top of the current values.
    mutating func parse(_ arguments: [String]) throws {
        var args = arguments[...]

        // Positional action and sub-action
        var parsedAction: Action?
        if let first = args.first, !first.hasPrefix("-") {
            switch first {
            case "build", "test", "run", "clean", "purge", "select", "setup", "log", "show", "trace":
                args.removeFirst()
                parsedAction = Action(rawValue: first)
                if let sub = args.first, !sub.hasPrefix("-") {
                    args.removeFirst()
                    switch first {
                    case "test":
                        guard sub == "coverage" else { throw UsageError("Error: Unknown test sub-action '\(sub)'") }
                        parsedAction = .coverage
                    case "build":
                        guard sub == "run" else { throw UsageError("Error: Unknown build sub-action '\(sub)'") }
                        parsedAction = .buildRun
                    case "select":
                        if sub == "iphone" {
                            selectTarget = .simulator
                        } else if let target = SelectTarget(rawValue: sub) {
                            selectTarget = target
                        } else {
                            throw UsageError("Error: Unknown select sub-action '\(sub)'")
                        }
                    case "show":
                        guard let target = ShowTarget(rawValue: sub) else {
                            throw UsageError("Error: Unknown show target '\(sub)'")
                        }
                        showTarget = target
                    case "purge":
                        guard let target = PurgeTarget(rawValue: sub) else {
                            throw UsageError("Error: Unknown purge target '\(sub)'")
                        }
                        purgeTarget = target
                    case "trace":
                        guard sub == "report" else { throw UsageError("Error: Unknown trace sub-action '\(sub)'") }
                        parsedAction = .traceReport
                        if let path = args.first, !path.hasPrefix("-") {
                            args.removeFirst()
                            tracePath = path
                        }
                    default:
                        throw UsageError("Error: '\(first)' does not take a sub-action")
                    }
                }
            default:
                break
            }
        }
        guard let parsedAction else { throw UsageError() }
        action = parsedAction

        // Flags
        while let flag = args.popFirst() {
            func value() throws -> String {
                guard let value = args.popFirst() else { throw UsageError("Error: \(flag) requires a value") }
                return value
            }
            // xcodebuild's own form, e.g. --only-testing:MyTests/LoginTests
            func attachedValue() throws -> String {
                let (name, value) = flag.split(at: ":")
                guard !value.isEmpty else { throw UsageError("Error: \(name) requires a value") }
                return value
            }
            switch flag {
            case "-s", "--scheme": scheme = try value()
            case "-w", "--workspace": workspace = try value()
            case "-d", "--destination": destinationType = try value()
            // One destination named on the command line replaces the saved set
            // The saved name and OS describe the saved ID, so drop them for a different one
            case "--simulator-id":
                let id = try value()
                if id.caseInsensitiveCompare(simulatorID) != .orderedSame { (simulatorName, simulatorOS) = ("", "") }
                (simulatorID, extraSimulatorIDs) = (id, [])
            case "--device-id":
                let id = try value()
                if id.caseInsensitiveCompare(deviceID) != .orderedSame { deviceName = "" }
                (deviceID, extraDeviceIDs) = (id, [])
            case "--subsystem": subsystem = try value()
            case "-c", "--category": categories.append(try value())
            case "--level":
                logLevel = try value()
                guard ["default", "info", "debug"].contains(logLevel) else {
                    throw UsageError("Error: --level must be default, info, or debug")
                }
            case "-i", "--iphone":
                echoError("\(yellow)Warning: -i/--iphone is deprecated and was ignored. Use 'xcb select simulator' or --simulator-id instead.\(reset)")
                _ = args.popFirst()
            case "-o", "--os-version":
                echoError("\(yellow)Warning: -o/--os-version is deprecated and was ignored. Use 'xcb select simulator' or --simulator-id instead.\(reset)")
                _ = args.popFirst()
            case "--detailed": detailed = true
            case "--force": force = true
            case "--filter": filter = try value()
            case "--filter-scheme": filterScheme = true
            case "--clean": clean = true
            case "-q", "--quiet": quiet = true
            case "-a", "--audible": audible = true
            case "--dry-run": dryRun = true
            case "--last-results", "--skip-build": lastResults = true  // --skip-build: old name
            case "--without-building": withoutBuilding = true
            case "--no-fast-app-lookup": fastAppLookup = false
            case "--fast-app-lookup": fastAppLookup = true
            case "--skip-package-updates": (skipPackageUpdates, skipPackageUpdatesFromConfig) = (true, false)
            case "--no-skip-package-updates": (skipPackageUpdates, skipPackageUpdatesFromConfig) = (false, false)
            case "--only-active-resources": (onlyActiveResources, onlyActiveResourcesFromConfig) = (true, false)
            case "--no-only-active-resources": (onlyActiveResources, onlyActiveResourcesFromConfig) = (false, false)
            case "--multiple": multiple = true
            case "--from-launch": fromLaunch = true
            case "--duration": traceDuration = try Self.traceDuration(value())
            case "--json": json = true
            case "--include-system": includeSystem = true
            case "--top":
                let raw = try value()
                guard let count = Int(raw), count > 0 else { throw UsageError("Error: --top must be a positive number") }
                top = count
            case "--only-testing", "--only": onlyTesting.append(try value())  // --only: old name
            case "--skip-testing": skipTesting.append(try value())
            case _ where flag.hasPrefix("--only-testing:"): onlyTesting.append(try attachedValue())
            case _ where flag.hasPrefix("--skip-testing:"): skipTesting.append(try attachedValue())
            case "-h", "--help": throw UsageError()
            default: throw UsageError("Unknown option: \(flag)")
            }
        }

        if action == .select && selectTarget == nil {
            throw UsageError("Error: 'select' requires a sub-action (scheme or simulator)")
        }
        if multiple && !(action == .select && [.simulator, .device, .destination].contains(selectTarget)) {
            throw UsageError("Error: --multiple only works with 'select simulator', 'select device', or 'select destination'")
        }
        let traces = [.trace, .traceReport].contains(action)
        for (flag, used) in [("--json", json), ("--include-system", includeSystem), ("--top", top != nil)] where used && !traces {
            throw UsageError("Error: \(flag) only works with 'trace' and 'trace report'")
        }
        for (flag, used) in [("--from-launch", fromLaunch), ("--duration", !traceDuration.isEmpty)] where used && action != .trace {
            throw UsageError("Error: \(flag) only works with 'trace'")
        }
    }

    /// Checks a `--duration` value: a whole number with ms, s, m or h, as xctrace's
    /// --time-limit takes it. A bare number means seconds.
    static func traceDuration(_ value: String) throws -> String {
        let unit = ["ms", "s", "m", "h"].first { value.hasSuffix($0) } ?? ""
        let number = value.dropLast(unit.count)
        guard number.allSatisfy(\.isASCIIDigit), let amount = Int(number), amount > 0 else {
            throw UsageError("Error: --duration must be a number with ms, s, m or h, e.g. 10s")
        }
        return unit.isEmpty ? "\(value)s" : value
    }

    /// `--only-active-resources` state for the help text.
    private var onlyActiveResourcesState: String {
        guard let onlyActiveResources else { return "off with several destinations, else the project's" }
        let state = onlyActiveResources ? "on" : "off"
        return onlyActiveResourcesFromConfig ? "\(state), from .xcbrc" : state
    }

    /// `--skip-package-updates` state for the help text.
    private var packageUpdatesState: String {
        guard skipPackageUpdates else { return "off" }
        return skipPackageUpdatesFromConfig ? "on, from .xcbrc" : "on"
    }

    func usage() -> String {
        """
        Usage: xcb <action> [sub-action] -s <scheme> [options...]

        Actions:
          select workspace       Pick default Xcode workspace
          select scheme          Pick default scheme from workspace
          select destination     Pick default destination (simulator or device)
          select simulator       Pick default simulator (type a number or name to filter)
          select device          Pick default physical device (experimental)
                                 Add --multiple to pick several for build run and run
          select subsystem       Set default log subsystem (blank uses the app's bundle ID)
          setup                  Select workspace, scheme, and destination
          show [target]          Show the settings xcb will use and where each comes from,
                                 checking that they still work. Targets:
                                 workspace, scheme, destination, simulator, device, subsystem,
                                 package-updates, app-lookup, only-active-resources

          clean                  Clean derived data for scheme
          build                  Build only
          build run              Build and run app on simulator(s) or device(s)
          run                    Run last built app on simulator(s) or device(s) (no build)

          test                   Build and run tests
          test coverage          Build and run tests with code coverage report

          log                    Stream the app's debug logs from the simulator

          trace                  Profile the running app on the simulator with Time Profiler,
                                 then print a summary (stop with Ctrl+C or --duration)
          trace report [file]    Summarize a .trace again (default: the latest one xcb recorded)

          purge [target]         Remove xcb's files from /tmp. Targets: coverage (.xcresult
                                 bundles), traces (from trace). Without one, removes both

        Options:
          -s, --scheme <name>    Xcode scheme (\(scheme.or("not set, use 'select scheme'")))
          -w, --workspace <path> Xcode workspace (\(workspace.or("not set, use 'select workspace'")))
          -d, --destination <type> simulator or device [device is experimental] (\(destinationType.or("not set, use 'select destination'")))
          --simulator-id <uuid>  Simulator identifier (\(simulatorID.or("not set, use 'select simulator'")))
          --device-id <uuid>     Physical device identifier (experimental) (\(deviceID.or("not set, use 'select device'")))
          --only-testing <test>  Run only these tests, repeatable (test actions only)
          --skip-testing <test>  Run all tests except these, repeatable (test actions only)
                                 Format: TestTarget[/TestClass[/testMethod]]
                                 xcodebuild's --only-testing:<test> form also works
          --subsystem <name>     Log subsystem (\(subsystem.or("app's bundle ID")))
          -c, --category <name>  Log category, repeatable; '*' wildcards allowed (log only)
          --level <level>        Log level: default, info, or debug (log only, default: debug)
          --last-results         Show the last test coverage results without running tests (test coverage)
          --without-building     Run tests from the last build for testing (test actions)
          --detailed             File-level coverage breakdown (test coverage)
          --clean                Clean before building (build actions only)
          --fast-app-lookup      Find the app in DerivedData (run actions) (\(fastAppLookup ? "on" : "off"))
          --no-fast-app-lookup   Read xcodebuild -showBuildSettings instead (slow)
                                 Save with FAST_APP_LOOKUP="0" in .xcbrc
          --skip-package-updates Don't check remote packages for updates (\(packageUpdatesState))
                                 Save with SKIP_PACKAGE_UPDATES="1" in .xcbrc
          --no-skip-package-updates
                                 Check remote packages for updates even when .xcbrc skips them
          --only-active-resources
                                 Build assets only for the build destination (\(onlyActiveResourcesState))
          --no-only-active-resources
                                 Build assets for every device (ENABLE_ONLY_ACTIVE_RESOURCES=NO)
                                 Applies to build too, so build then run matches build run
                                 Save with ONLY_ACTIVE_RESOURCES="0" or "1" in .xcbrc
          --multiple             Pick several simulators or devices (select simulator, device, or destination)
          --from-launch          Launch the app under the profiler, to include startup (trace)
          --duration <time>      Stop recording after this long, e.g. 500ms, 10s, 2m (trace)
          --json                 Print the report as JSON (trace, trace report)
          --include-system       Show system functions, not just the app's (trace, trace report)
          --top <n>              How many of the heaviest functions to list (trace, trace report, default: 20)
          --filter <text>        Filter by text (select scheme, test coverage)
          --filter-scheme        Filter coverage targets by scheme name
          --dry-run              Show the command without running it
          -q, --quiet            Reduce output to build info and summary only
          -a, --audible          Play a sound when the command finishes
          --force                Skip confirmation (purge only)
          -v, --version          Print xcb version and exit
          --update               Update xcb to the latest version from GitHub
          -h, --help             Show this help

        Examples:
          xcb select workspace            Pick a default workspace
          xcb select scheme              Pick a default scheme
          xcb select simulator           Pick a default simulator
          xcb select device --multiple   Pick several devices to run on at once
          xcb test -s MyScheme
          xcb test -s MyScheme --only-testing MyTests/MyTestClass
          xcb test -s MyScheme --only-testing MyTests/MyTestClass --without-building
          xcb test -s MyScheme --skip-testing MyAppUITests
          xcb test coverage -s MyScheme --detailed
          xcb test coverage --last-results -s MyScheme
          xcb build -s MyApp
          xcb build run -s MyApp
          xcb run -s MyApp
          xcb log -c Networking -c 'Auth*'
          xcb trace --duration 10s        Profile the running app for 10 seconds
          xcb trace --from-launch --json  Profile app startup; print the report as JSON
          xcb trace report --include-system
          xcb setup                       Interactive setup (workspace, scheme, destination)
          xcb show                        Show the settings xcb will use
          xcb show simulator              Check the simulator; exits 1 if it can't be used
          xcb purge --force
          xcb purge traces                Remove only traces
        """
    }
}

extension String {
    /// This string, or `fallback` if empty (like bash `${VAR:-fallback}`).
    func or(_ fallback: String) -> String {
        isEmpty ? fallback : self
    }

    /// The parts before and after the first `separator`; the second is empty if there isn't one.
    func split(at separator: Character) -> (String, String) {
        guard let index = firstIndex(of: separator) else { return (self, "") }
        return (String(self[..<index]), String(self[self.index(after: index)...]))
    }
}

extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
