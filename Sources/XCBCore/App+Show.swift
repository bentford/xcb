import Foundation

/// `show`: the settings xcb will use, where each comes from (`.xcbrc`, a flag, the default,
/// or detected), and whether it still works, e.g. that the saved simulator still exists.
/// Never runs xcodebuild, so it stays quick.
extension App {
    func show(_ target: ShowTarget?) throws {
        let values = config.load()
        let facts = ShowFacts.live(self)
        guard let target else {
            if !FileManager.default.fileExists(atPath: config.path) {
                echo("\(yellow)No .xcbrc in this directory. Run 'xcb setup' to create one.\(reset)")
                echo("")
            }
            // Checking devices takes a few seconds, so only when they're the destination
            let checkDevices = options.destinationType == "device"
            for target in ShowTarget.allCases {
                let report = ShowReport.make(target, options: options, config: values, facts: facts, checkDevices: checkDevices)
                report.render().forEach { echo($0) }
            }
            return
        }
        let report = ShowReport.make(target, options: options, config: values, facts: facts, checkDevices: true)
        report.render().forEach { echo($0) }
        if !report.isUsable {
            throw ExitCode(1)
        }
    }
}

enum ShowTarget: String, CaseIterable {
    case workspace, scheme, destination, simulator, device, subsystem
    case packageUpdates = "package-updates"
    case appLookup = "app-lookup"
    case onlyActiveResources = "only-active-resources"
}

/// What `show` looks up beyond the settings themselves. Each is only called when needed.
struct ShowFacts {
    var fileExists: (String) -> Bool
    /// Whether the scheme has an .xcscheme file in the workspace or its projects.
    var schemeFileExists: () -> Bool
    /// Available simulators, or nil if simctl failed.
    var simulators: () -> [Parsers.Simulator]?
    /// Connected devices, or nil if devicectl failed.
    var devices: () -> [Parsers.Device]?
    /// The built app's bundle ID, found without xcodebuild; nil if not built.
    var bundleID: () -> String?

    static func live(_ app: App) -> ShowFacts {
        // Look each up once, however many targets ask
        var simulators: [Parsers.Simulator]??
        var devices: [Parsers.Device]??
        return ShowFacts(
            fileExists: { FileManager.default.fileExists(atPath: $0) },
            schemeFileExists: {
                let workspace = URL(fileURLWithPath: app.options.workspace).standardizedFileURL.path
                return !AppLocator(workspace: workspace, scheme: app.options.scheme, platform: "").schemeFiles().isEmpty
            },
            simulators: {
                if let simulators { return simulators }
                let result = Shell.capture(["xcrun", "simctl", "list", "devices", "available"])
                let found = result.status == 0 ? Parsers.simulators(inSimctl: result.output) : nil
                simulators = .some(found)
                return found
            },
            devices: {
                if let devices { return devices }
                let found = app.connectedDevices()
                devices = .some(found)
                return found
            },
            bundleID: {
                guard !app.options.workspace.isEmpty, !app.options.scheme.isEmpty else { return nil }
                // `log` only streams from simulators, so use the simulator build
                return app.findBuiltAppQuickly(simulator: true)?.0.bundleID
            }
        )
    }
}

/// One target's line in `show`, plus any extra lines under it.
struct ShowReport: Equatable {
    enum Status: Equatable {
        case ok
        case notSet
        /// Set, but it won't work, e.g. the simulator no longer exists.
        case problem
    }

    let target: ShowTarget
    var status: Status = .ok
    var value: String
    /// Where the value came from: `.xcbrc`, `flag`, `default`, or how it was detected.
    var source: String?
    /// Lines under the value, e.g. the other selected simulators.
    var details: [String] = []
    /// A caution that doesn't make the setting unusable.
    var note: String?
    var tip: String?

    var isUsable: Bool { status == .ok }

    static let labelWidth = ShowTarget.allCases.map(\.rawValue.count).max()! + 2

    func render() -> [String] {
        let label = target.rawValue.padding(toLength: Self.labelWidth, withPad: " ", startingAt: 0)
        // A problem marks its own text red, since the main value may be fine (see `bad`)
        let color = status == .notSet ? dim : ""
        let from = source.map { "  \(dim)(\($0))\(reset)" } ?? ""
        let indent = String(repeating: " ", count: Self.labelWidth)
        var lines = ["\(bold)\(label)\(reset)\(color)\(value)\(reset)\(from)"]
        lines += details.map { "\(indent)\($0)" }
        if let note { lines.append("\(indent)\(yellow)⚠ \(note)\(reset)") }
        if let tip { lines.append("\(indent)\(yellow)Tip: \(tip)\(reset)") }
        return lines
    }

    // MARK: - Building reports

    /// `.xcbrc` when the value is the saved one, otherwise `flag`. Nil when empty.
    /// Simulator and device IDs compare ignoring case, as everywhere else in xcb.
    static func source(_ value: String, savedAs key: String, in config: [String: String]) -> String? {
        guard !value.isEmpty else { return nil }
        let saved = config[key] ?? ""
        let same = ["SIMULATOR_ID", "DEVICE_ID"].contains(key)
            ? saved.caseInsensitiveCompare(value) == .orderedSame
            : saved == value
        return same ? ".xcbrc" : "flag"
    }

    /// Where an on/off setting came from.
    static func source(_ value: Bool?, savedAs key: String, in config: [String: String], default: Bool?) -> String {
        if let saved = Options.onOff(config[key]) { return saved == value ? ".xcbrc" : "flag" }
        return value == `default` ? "default" : "flag"
    }

    /// A caution when `.xcbrc` has an on/off value xcb doesn't understand, so it uses the default.
    static func unrecognized(_ key: String, in config: [String: String]) -> String? {
        guard let raw = config[key], !raw.isEmpty, Options.onOff(raw) == nil else { return nil }
        return "\(key)=\"\(raw)\" in .xcbrc isn't 1 or 0, so it's ignored"
    }

    static func notSet(_ target: ShowTarget, _ value: String = "not set", tip: String) -> ShowReport {
        ShowReport(target: target, status: .notSet, value: value, tip: tip)
    }

    /// `ids` without `primary` or repeats, ignoring case, like `Options.destinationIDs`.
    static func others(_ ids: [String], than primary: String) -> [String] {
        var seen = [primary]
        return ids.filter { id in
            guard !id.isEmpty, !seen.contains(where: { $0.caseInsensitiveCompare(id) == .orderedSame }) else { return false }
            seen.append(id)
            return true
        }
    }

    /// Text for the part of a setting that won't work.
    static func bad(_ text: String) -> String {
        "\(red)\(text)\(reset)"
    }

    static func simulatorLabel(_ simulator: Parsers.Simulator) -> String {
        "\(simulator.name) (iOS \(simulator.os))"
    }

    static func deviceLabel(_ device: Parsers.Device) -> String {
        "\(device.name) — \(device.model) (iOS \(device.os))"
    }

    static func make(
        _ target: ShowTarget, options: Options, config: [String: String], facts: ShowFacts, checkDevices: Bool
    ) -> ShowReport {
        switch target {
        case .workspace:
            let workspace = options.workspace
            guard !workspace.isEmpty else { return notSet(target, tip: "Run 'xcb select workspace'") }
            var report = ShowReport(target: target, value: workspace, source: source(workspace, savedAs: "WORKSPACE", in: config))
            if !facts.fileExists(workspace) {
                report.status = .problem
                report.value = bad(workspace + " (not found)")
                report.tip = "Run 'xcb select workspace'"
            }
            return report

        case .scheme:
            let scheme = options.scheme
            guard !scheme.isEmpty else { return notSet(target, tip: "Run 'xcb select scheme'") }
            var report = ShowReport(target: target, value: scheme, source: source(scheme, savedAs: "SCHEME", in: config))
            // Xcode can autocreate schemes without a file, so a missing file is only a caution
            if !options.workspace.isEmpty, facts.fileExists(options.workspace), !facts.schemeFileExists() {
                report.note = "No \(scheme).xcscheme in the workspace; fine if Xcode creates schemes automatically"
            }
            return report

        case .destination:
            let type = options.destinationType
            guard !type.isEmpty else { return ShowReport(target: target, value: "simulator", source: "default") }
            var report = ShowReport(target: target, value: type, source: source(type, savedAs: "DESTINATION_TYPE", in: config))
            if !["simulator", "device"].contains(type) {
                report.status = .problem
                report.value = bad(type + " (unknown; use simulator or device)")
                report.tip = "Run 'xcb select destination'"
            }
            return report

        case .simulator:
            return simulatorReport(options: options, config: config, facts: facts)

        case .device:
            return deviceReport(options: options, config: config, facts: facts, check: checkDevices)

        case .subsystem:
            if !options.subsystem.isEmpty {
                return ShowReport(target: target, value: options.subsystem,
                                  source: source(options.subsystem, savedAs: "LOG_SUBSYSTEM", in: config))
            }
            guard let bundleID = facts.bundleID() else {
                return notSet(target, "the app's bundle ID, unknown until it's built",
                              tip: "Run 'xcb build', or 'xcb select subsystem' to choose one")
            }
            return ShowReport(target: target, value: bundleID, source: "the app's bundle ID")

        case .packageUpdates:
            let skip = options.skipPackageUpdates
            return ShowReport(
                target: target,
                value: skip ? "not checked for updates" : "checked for updates",
                source: source(skip, savedAs: "SKIP_PACKAGE_UPDATES", in: config, default: false),
                note: unrecognized("SKIP_PACKAGE_UPDATES", in: config)
            )

        case .appLookup:
            let fast = options.fastAppLookup
            return ShowReport(
                target: target,
                value: fast ? "fast (DerivedData)" : "build settings (slow)",
                source: source(fast, savedAs: "FAST_APP_LOOKUP", in: config, default: true),
                note: unrecognized("FAST_APP_LOOKUP", in: config)
            )

        case .onlyActiveResources:
            let only = options.onlyActiveResources
            let value = switch only {
            case true?: "on"
            case false?: "off"
            case nil: "off with several destinations, else the project's"
            }
            return ShowReport(
                target: target, value: value,
                source: source(only, savedAs: "ONLY_ACTIVE_RESOURCES", in: config, default: nil),
                note: unrecognized("ONLY_ACTIVE_RESOURCES", in: config)
            )
        }
    }

    private static func simulatorReport(options: Options, config: [String: String], facts: ShowFacts) -> ShowReport {
        let id = options.simulatorID
        guard !id.isEmpty else { return notSet(.simulator, tip: "Run 'xcb select simulator'") }
        let from = source(id, savedAs: "SIMULATOR_ID", in: config)
        let os = options.simulatorOS.isEmpty ? "" : " (iOS \(options.simulatorOS))"
        let saved = options.simulatorName.isEmpty ? id : options.simulatorName + os

        guard let simulators = facts.simulators() else {
            return ShowReport(target: .simulator, value: saved, source: from, note: "Couldn't list simulators with simctl")
        }
        func find(_ id: String) -> Parsers.Simulator? {
            simulators.first { $0.id.caseInsensitiveCompare(id) == .orderedSame }
        }

        var report = ShowReport(target: .simulator, value: saved, source: from)
        if let found = find(id) {
            report.value = simulatorLabel(found)
        } else {
            report.status = .problem
            report.value = bad("\(options.simulatorName.or(id)) (no longer exists)")
        }
        var missing = report.status == .problem
        for extra in others(options.extraSimulatorIDs, than: id) {
            if let found = find(extra) {
                report.details.append("+ \(simulatorLabel(found))")
            } else {
                report.details.append(bad("+ \(extra) (no longer exists)"))
                missing = true
            }
        }
        if missing {
            report.status = .problem
            report.tip = "Run 'xcb select simulator'"
        }
        return report
    }

    private static func deviceReport(options: Options, config: [String: String], facts: ShowFacts, check: Bool) -> ShowReport {
        let id = options.deviceID
        guard !id.isEmpty else { return notSet(.device, tip: "Run 'xcb select device'") }
        let saved = options.deviceName.or(id)
        let from = source(id, savedAs: "DEVICE_ID", in: config)
        let extras = others(options.extraDeviceIDs, than: id)

        guard check else {
            var report = ShowReport(target: .device, value: saved, source: from.map { "\($0), connection not checked" })
            report.details = extras.map { "+ \($0)" }
            return report
        }
        guard let devices = facts.devices() else {
            return ShowReport(target: .device, value: saved, source: from, note: "Couldn't list devices with devicectl")
        }

        var report = ShowReport(target: .device, value: saved, source: from)
        if let found = devices.first(where: { $0.matches(id) }) {
            report.value = deviceLabel(found)
        } else {
            report.status = .problem
            report.value = bad("\(saved) (not connected)")
        }
        for extra in extras {
            if let found = devices.first(where: { $0.matches(extra) }) {
                report.details.append("+ \(deviceLabel(found))")
            } else {
                report.details.append(bad("+ \(extra) (not connected)"))
                report.status = .problem
            }
        }
        if report.status == .problem {
            report.tip = "Unlock and connect it, or run 'xcb select device'"
        }
        return report
    }
}
