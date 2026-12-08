import Foundation

/// Several simulators or devices (`select ... --multiple`): build once for the first one
/// that's available, then install and launch on all of them in parallel.
///
/// One build runs on every destination of the same platform and architecture whose OS is
/// at least the app's `MinimumOSVersion`; the destinations' own OS versions don't matter.
/// Asset catalogs are the exception: Debug builds thin them for the build destination
/// unless `ENABLE_ONLY_ACTIVE_RESOURCES=NO`, which xcb passes with several destinations.
extension App {
    /// A selected simulator or device, with what xcb could find out about it.
    struct LaunchTarget: Equatable {
        let id: String
        /// Display name; the ID when unknown.
        var name: String
        /// iOS version, or empty when unknown.
        var os = ""
        /// Build architecture such as `arm64`, or empty when unknown.
        var architecture = ""

        var label: String {
            os.isEmpty ? name : "\(name) (iOS \(os))"
        }
    }

    /// What happened on one destination.
    enum LaunchOutcome: Equatable {
        case launched(String)
        /// Installed, but there was no bundle ID to launch it with.
        case installed
        case skipped(String)
        case failed(String, output: String)

        var succeeded: Bool {
            switch self {
            case .launched, .installed: true
            case .skipped, .failed: false
            }
        }
    }

    // MARK: - Architecture

    /// The Mac's architecture. Checks the hardware rather than how xcb was compiled, so an
    /// x86_64 xcb under Rosetta still reports arm64 on Apple Silicon.
    static var hostArchitecture: String {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let found = sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0
        return found && value == 1 ? "arm64" : "x86_64"
    }

    /// Architecture of each simulator by UDID; empty when simctl's JSON can't be read.
    func simulatorArchitectures() -> [String: String] {
        let devices = Shell.capture(["xcrun", "simctl", "list", "-j", "devices"])
        let runtimes = Shell.capture(["xcrun", "simctl", "list", "-j", "runtimes"])
        guard devices.status == 0, runtimes.status == 0 else { return [:] }
        return Parsers.simulatorArchitectures(
            devicesJSON: Data(devices.output.utf8),
            runtimesJSON: Data(runtimes.output.utf8),
            host: Self.hostArchitecture
        )
    }

    /// The architectures among `items`, by architecture, when there's more than one.
    /// Items with an unknown (empty) architecture are left out rather than blocking.
    static func architectureConflict(_ items: [(label: String, architecture: String)]) -> [String: [String]]? {
        let known = items.filter { !$0.architecture.isEmpty }
        let groups = Dictionary(grouping: known, by: \.architecture).mapValues { $0.map(\.label) }
        return groups.count > 1 ? groups : nil
    }

    /// One build only runs on one architecture, so a set that mixes them is refused.
    func requireSameArchitecture(_ items: [(label: String, architecture: String)], noun: String) throws {
        guard let groups = Self.architectureConflict(items) else { return }
        echo("\(red)Error: The selected \(noun)s don't all have the same architecture, so one build can't run on all of them\(reset)")
        for architecture in groups.keys.sorted() {
            for label in groups[architecture] ?? [] {
                echo("\(yellow)  \(label): \(architecture)\(reset)")
            }
        }
        echo("\(yellow)Tip: Run 'xcb select \(noun) --multiple' and pick \(noun)s with the same architecture\(reset)")
        playSound(1)
        throw ExitCode(1)
    }

    // MARK: - Resolving destinations

    /// The selected simulators or devices that are available, primary first, with their
    /// names, OS versions and architectures, and why any others can't be used.
    /// Fails when none are available or their architectures differ.
    func resolveTargets() throws -> (available: [LaunchTarget], unavailable: [(LaunchTarget, LaunchOutcome)]) {
        let device = options.destinationType == "device"
        let ids = options.destinationIDs
        let primaryName = device ? options.deviceName : options.simulatorName
        func unknown(_ id: String) -> LaunchTarget {
            LaunchTarget(id: id, name: id == ids.first ? primaryName.or(id) : id)
        }

        var available: [LaunchTarget] = []
        var unavailable: [(LaunchTarget, LaunchOutcome)] = []
        if device {
            echo("\(blue)Checking devices...\(reset)")
            guard let devices = connectedDevices() else {
                echo("\(yellow)⚠ Could not list devices with devicectl; skipping the connection check\(reset)")
                return (ids.map(unknown), [])
            }
            var used: [Parsers.Device] = []
            for id in ids {
                if let found = devices.first(where: { $0.matches(id) }) {
                    // Saved twice, by UDID and by CoreDevice ID: install on it once
                    guard !used.contains(found) else { continue }
                    used.append(found)
                    available.append(LaunchTarget(id: id, name: found.name, os: found.os, architecture: found.architecture))
                } else {
                    unavailable.append((unknown(id), .skipped("not connected")))
                }
            }
            if available.isEmpty {
                echo("\(red)Error: None of the selected devices are connected\(reset)")
                echo("\(yellow)Tip: Unlock them, connect via USB or the same network, and accept \"Trust This Computer\"\(reset)")
                if !devices.isEmpty {
                    echo("\(yellow)Connected devices (switch with 'xcb select device --multiple'):\(reset)")
                    Parsers.sorted(devices).forEach { echo("\(yellow)  \($0.name) — \($0.model) (iOS \($0.os))\(reset)") }
                }
                playSound(1)
                throw ExitCode(1)
            }
        } else {
            echo("\(blue)Checking simulators...\(reset)")
            let simulators = Parsers.simulators(inSimctl: Shell.capture(["xcrun", "simctl", "list", "devices", "available"]).output)
            guard !simulators.isEmpty else {
                echo("\(yellow)⚠ Could not list simulators with simctl; skipping the check\(reset)")
                return (ids.map(unknown), [])
            }
            let architectures = simulatorArchitectures()
            for id in ids {
                if let found = simulators.first(where: { $0.id == id }) {
                    available.append(LaunchTarget(id: id, name: found.name, os: found.os, architecture: architectures[id] ?? ""))
                } else {
                    unavailable.append((unknown(id), .skipped("not found; it may have been deleted")))
                }
            }
            if available.isEmpty {
                echo("\(red)Error: None of the selected simulators exist\(reset)")
                echo("\(yellow)Tip: Run 'xcb select simulator --multiple' to pick them again\(reset)")
                playSound(1)
                throw ExitCode(1)
            }
        }

        for (target, outcome) in unavailable {
            if case .skipped(let reason) = outcome {
                echo("\(yellow)⚠ \(target.label): \(reason), skipping it\(reset)")
            }
        }
        try requireSameArchitecture(available.map { ($0.label, $0.architecture) }, noun: device ? "device" : "simulator")
        return (available, unavailable)
    }

    /// Lists the destinations found, and points the build at the first, which is the
    /// primary unless it's unavailable. `building` marks the one the build is for.
    func useTargets(_ targets: [LaunchTarget], building: Bool) {
        echo("\(cyan)📱 Destinations:\(reset)")
        for (index, target) in targets.enumerated() {
            echo("   \(target.label)\(building && index == 0 ? " \(dim)(builds for this one)\(reset)" : "")")
        }
        echo("")
        if let first = targets.first {
            destination = destinationSpecifier(for: first.id)
        }
    }

    // MARK: - ENABLE_ONLY_ACTIVE_RESOURCES

    /// The `ENABLE_ONLY_ACTIVE_RESOURCES` value to pass to builds, and why; nil to pass none.
    var onlyActiveResourcesSetting: (enabled: Bool, reason: String)? {
        if let enabled = options.onlyActiveResources {
            let reason = options.onlyActiveResourcesFromConfig ? "ONLY_ACTIVE_RESOURCES in .xcbrc"
                : enabled ? "--only-active-resources" : "--no-only-active-resources"
            return (enabled, reason)
        }
        guard options.hasMultipleDestinations else { return nil }
        return (false, "several destinations; pass --only-active-resources to keep it on")
    }

    /// Build setting arguments for `xcodebuild build`.
    var onlyActiveResourcesArguments: [String] {
        onlyActiveResourcesSetting.map { ["ENABLE_ONLY_ACTIVE_RESOURCES=\($0.enabled ? "YES" : "NO")"] } ?? []
    }

    /// Header line for builds when xcb sets `ENABLE_ONLY_ACTIVE_RESOURCES`.
    func showOnlyActiveResources() {
        guard let setting = onlyActiveResourcesSetting else { return }
        echo("   Only active resources: \(setting.enabled ? "on" : "off") (\(setting.reason))")
        if setting.enabled && options.hasMultipleDestinations {
            echo("   \(yellow)⚠ Assets are built only for the first destination; the others may show missing or blurry images\(reset)")
        }
    }

    // MARK: - Launching

    /// Installs and launches `app` on every target in parallel, then prints a summary.
    /// Targets whose iOS is older than the app's minimum are skipped. Throws exit 1 if
    /// the app didn't launch on every selected destination, including `unavailable` ones.
    func launchAll(_ app: BuiltApp, on targets: [LaunchTarget], unavailable: [(LaunchTarget, LaunchOutcome)]) throws {
        var outcomes: [(LaunchTarget, LaunchOutcome)] = []
        var runnable: [LaunchTarget] = []
        let minimumOS = minimumOSVersion(ofApp: app.path)
        for target in targets {
            if let minimumOS, Self.isOlder(target.os, than: minimumOS) {
                outcomes.append((target, .skipped("iOS \(target.os) is older than the app's minimum, iOS \(minimumOS)")))
            } else {
                runnable.append(target)
            }
        }

        let device = options.destinationType == "device"
        if !device && !runnable.isEmpty {
            echo("📱 Launching simulators...")
            for target in runnable {
                Shell.capture(["xcrun", "simctl", "boot", target.id])
            }
            Shell.run(SimulatorApp.openArguments())
        }

        let results = LaunchResults(count: runnable.count)
        let launching = runnable
        DispatchQueue.concurrentPerform(iterations: launching.count) { index in
            let target = launching[index]
            let outcome = device ? Self.launchOnDevice(app, target) : Self.launchOnSimulator(app, target)
            results.set(index, outcome)
        }
        outcomes += zip(runnable, results.all)

        // Summary in the order they were selected
        let order = options.destinationIDs
        let all = (outcomes + unavailable).sorted { a, b in
            (order.firstIndex(of: a.0.id) ?? .max) < (order.firstIndex(of: b.0.id) ?? .max)
        }
        echo("")
        echo(rule)
        for (target, outcome) in all {
            switch outcome {
            case .launched(let bundleID):
                echo("\(green)✅ \(target.label): launched \(bundleID)\(reset)")
            case .installed:
                echo("\(yellow)⚠ \(target.label): installed, but no bundle ID to launch it with\(reset)")
            case .skipped(let reason):
                echo("\(yellow)⏭  \(target.label): skipped, \(reason)\(reset)")
            case .failed(let step, let output):
                echo("\(red)❌ \(target.label): \(step) failed\(reset)")
                for line in lines(output).filter({ !$0.trimmingCharacters(in: .whitespaces).isEmpty }).suffix(5) {
                    echo("\(dim)     \(line)\(reset)")
                }
            }
        }
        echo(rule)

        let failed = all.filter { !$0.1.succeeded }.count
        if failed > 0 {
            echo("\(red)Launched on \(all.count - failed) of \(all.count) \(device ? "devices" : "simulators")\(reset)")
            playSound(1)
            throw ExitCode(1)
        }
    }

    private static func launchOnSimulator(_ app: BuiltApp, _ target: LaunchTarget) -> LaunchOutcome {
        // bootstatus waits until SpringBoard is ready; launching earlier is denied
        echo("   [\(target.name)] ⏳ Waiting for the simulator to be ready...")
        let boot = Shell.capture(["xcrun", "simctl", "bootstatus", target.id, "-b"], mergeStderr: true)
        if boot.status != 0 { return .failed("boot", output: boot.output) }

        echo("   [\(target.name)] 📲 Installing app...")
        let install = Shell.capture(["xcrun", "simctl", "install", target.id, app.path], mergeStderr: true)
        if install.status != 0 { return .failed("install", output: install.output) }

        guard let bundleID = app.bundleID else { return .installed }
        echo("   [\(target.name)] 🚀 Launching app...")
        let launch = Shell.capture(["xcrun", "simctl", "launch", target.id, bundleID], mergeStderr: true)
        return launch.status == 0 ? .launched(bundleID) : .failed("launch", output: launch.output)
    }

    private static func launchOnDevice(_ app: BuiltApp, _ target: LaunchTarget) -> LaunchOutcome {
        echo("   [\(target.name)] 📲 Installing app...")
        let install = Shell.capture(["xcrun", "devicectl", "device", "install", "app", "--device", target.id, app.path], mergeStderr: true)
        if install.status != 0 { return .failed("install", output: install.output) }

        guard let bundleID = app.bundleID else { return .installed }
        echo("   [\(target.name)] 🚀 Launching app...")
        let launch = Shell.capture(["xcrun", "devicectl", "device", "process", "launch", "--device", target.id, bundleID], mergeStderr: true)
        return launch.status == 0 ? .launched(bundleID) : .failed("launch", output: launch.output)
    }

    /// Whether a known iOS version is older than the app's minimum. Unknown (empty) isn't.
    static func isOlder(_ os: String, than minimum: String) -> Bool {
        !os.isEmpty && Parsers.compareVersions(os, minimum) == .orderedAscending
    }

    /// The app's `MinimumOSVersion` from its Info.plist.
    func minimumOSVersion(ofApp path: String) -> String? {
        guard let data = FileManager.default.contents(atPath: "\(path)/Info.plist"),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return nil
        }
        return plist["MinimumOSVersion"] as? String
    }

    /// Dry-run lines for installing and launching on every selected destination.
    /// `afterBuild` starts the comment with "Then:".
    func showLaunchCommands(afterBuild: Bool) {
        let then = afterBuild ? "Then: " : ""
        if options.destinationType == "device" {
            echo("\(yellow)# \(then)install and launch on each device, in parallel\(reset)")
            for id in options.destinationIDs {
                echo("\(yellow)xcrun devicectl device install app --device \"\(id)\" <app-path>\(reset)")
                echo("\(yellow)xcrun devicectl device process launch --device \"\(id)\" <bundle-id>\(reset)")
            }
        } else {
            echo("\(yellow)# \(then)boot each simulator, install app, launch app, in parallel\(reset)")
            for id in options.destinationIDs {
                echo("\(yellow)xcrun simctl boot \(id)\(reset)")
                echo("\(yellow)xcrun simctl install \(id) <app-path>\(reset)")
                echo("\(yellow)xcrun simctl launch \(id) <bundle-id>\(reset)")
            }
        }
    }
}

/// Outcomes written from parallel launches, one slot per destination.
private final class LaunchResults: @unchecked Sendable {
    private let lock = NSLock()
    private var outcomes: [App.LaunchOutcome]

    init(count: Int) {
        outcomes = Array(repeating: .skipped("not started"), count: count)
    }

    func set(_ index: Int, _ outcome: App.LaunchOutcome) {
        lock.withLock { outcomes[index] = outcome }
    }

    var all: [App.LaunchOutcome] {
        lock.withLock { outcomes }
    }
}
