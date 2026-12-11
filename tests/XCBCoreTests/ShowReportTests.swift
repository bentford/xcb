import Testing
@testable import XCBCore

@Suite struct ShowReportTests {
    static let iPhone17 = Parsers.Simulator(name: "iPhone 17", id: "SIM-1", os: "26.2")
    static let iPhone16 = Parsers.Simulator(name: "iPhone 16", id: "SIM-2", os: "18.0")
    static let phone = Parsers.Device(name: "Ben's iPhone", id: "UDID-1", model: "iPhone 16 Pro", os: "26.0", coreDeviceID: "CORE-1")

    /// Facts for a workspace that exists, with both simulators and one device available.
    static func facts(
        files: Set<String> = ["App.xcworkspace"],
        schemeFile: Bool = true,
        simulators: [Parsers.Simulator]? = [iPhone17, iPhone16],
        devices: [Parsers.Device]? = [phone],
        bundleID: String? = nil
    ) -> ShowFacts {
        ShowFacts(
            fileExists: { files.contains($0) },
            schemeFileExists: { schemeFile },
            simulators: { simulators },
            devices: { devices },
            bundleID: { bundleID }
        )
    }

    /// Options from `config`, then `flags`, as xcb builds them.
    func make(
        _ target: ShowTarget, _ config: [String: String], flags: [String] = [],
        facts: ShowFacts = facts(), checkDevices: Bool = true
    ) throws -> ShowReport {
        var options = Options()
        options.apply(config: config)
        try options.parse(["show"] + flags)
        return ShowReport.make(target, options: options, config: config, facts: facts, checkDevices: checkDevices)
    }

    /// Rendered lines with ANSI colors removed and trailing label padding collapsed.
    func lines(_ report: ShowReport) -> [String] {
        report.render().map { $0.replacing(/\u{1B}\[[0-9;]*m/, with: "").replacing(/\ {2,}/, with: "  ") }
    }

    // MARK: - Sources

    @Test func savedValueComesFromXcbrc() throws {
        let report = try make(.scheme, ["SCHEME": "App"])
        #expect(report.value == "App")
        #expect(report.source == ".xcbrc")
    }

    @Test func flagOverridesXcbrc() throws {
        let report = try make(.scheme, ["SCHEME": "App"], flags: ["-s", "Other"])
        #expect(report.value == "Other")
        #expect(report.source == "flag")
    }

    @Test func destinationDefaultsToSimulator() throws {
        let report = try make(.destination, [:])
        #expect(report.value == "simulator")
        #expect(report.source == "default")
        #expect(report.isUsable)
    }

    @Test(arguments: [
        ([String: String](), [String](), "checked for updates", "default"),
        (["SKIP_PACKAGE_UPDATES": "1"], [], "not checked for updates", ".xcbrc"),
        (["SKIP_PACKAGE_UPDATES": "1"], ["--no-skip-package-updates"], "checked for updates", "flag"),
        ([:], ["--skip-package-updates"], "not checked for updates", "flag"),
    ])
    func onOffSettingSources(config: [String: String], flags: [String], value: String, source: String) throws {
        let report = try make(.packageUpdates, config, flags: flags)
        #expect(report.value == value)
        #expect(report.source == source)
    }

    @Test func unrecognizedOnOffValueIsIgnoredWithACaution() throws {
        let report = try make(.appLookup, ["FAST_APP_LOOKUP": "nah"])
        #expect(report.value == "fast (DerivedData)")
        #expect(report.source == "default")
        #expect(report.note == "FAST_APP_LOOKUP=\"nah\" in .xcbrc isn't 1 or 0, so it's ignored")
        #expect(report.isUsable)
    }

    // MARK: - Not set

    @Test func notSetGivesATip() throws {
        let report = try make(.device, [:])
        #expect(report.status == .notSet)
        #expect(lines(report) == ["device  not set", "  Tip: Run 'xcb select device'"])
    }

    // MARK: - Workspace and scheme

    @Test func missingWorkspaceIsAProblem() throws {
        let report = try make(.workspace, ["WORKSPACE": "Gone.xcworkspace"])
        #expect(report.status == .problem)
        #expect(lines(report).first == "workspace  Gone.xcworkspace (not found)  (.xcbrc)")
    }

    @Test func schemeWithoutAFileIsOnlyACaution() throws {
        let report = try make(.scheme, ["WORKSPACE": "App.xcworkspace", "SCHEME": "App"], facts: Self.facts(schemeFile: false))
        #expect(report.isUsable)
        #expect(report.note?.hasPrefix("No App.xcscheme in the workspace") == true)
    }

    // MARK: - Simulator

    @Test func simulatorShowsSimctlsNameNotTheSavedOne() throws {
        let report = try make(.simulator, ["SIMULATOR_ID": "sim-1", "SIMULATOR_NAME": "Old Name"])
        #expect(report.value == "iPhone 17 (iOS 26.2)")
        #expect(report.isUsable)
    }

    @Test func deletedSimulatorIsAProblem() throws {
        let report = try make(.simulator, ["SIMULATOR_ID": "GONE", "SIMULATOR_NAME": "iPhone 15"])
        #expect(report.status == .problem)
        #expect(lines(report) == [
            "simulator  iPhone 15 (no longer exists)  (.xcbrc)",
            "  Tip: Run 'xcb select simulator'",
        ])
    }

    @Test func namesTheOtherSelectedSimulators() throws {
        let report = try make(.simulator, ["SIMULATOR_ID": "SIM-1", "SIMULATOR_IDS": "SIM-2,GONE"])
        #expect(report.status == .problem)
        #expect(report.value == "iPhone 17 (iOS 26.2)")
        #expect(lines(report).dropFirst().first == "  + iPhone 16 (iOS 18.0)")
        #expect(lines(report).dropFirst(2).first == "  + GONE (no longer exists)")
    }

    @Test func simulatorFlagDropsTheSavedOthers() throws {
        let report = try make(.simulator, ["SIMULATOR_ID": "SIM-1", "SIMULATOR_IDS": "GONE"], flags: ["--simulator-id", "SIM-2"])
        #expect(report.value == "iPhone 16 (iOS 18.0)")
        #expect(report.source == "flag")
        #expect(report.details.isEmpty)
        #expect(report.isUsable)
    }

    @Test func savedIDInAnotherCaseIsStillFromXcbrc() throws {
        let report = try make(.simulator, ["SIMULATOR_ID": "SIM-1"], flags: ["--simulator-id", "sim-1"])
        #expect(report.source == ".xcbrc")
    }

    @Test func simctlFailureKeepsTheSavedValue() throws {
        let report = try make(.simulator, ["SIMULATOR_ID": "SIM-1", "SIMULATOR_NAME": "iPhone 17", "SIMULATOR_OS": "26.2"],
                              facts: Self.facts(simulators: nil))
        #expect(report.value == "iPhone 17 (iOS 26.2)")
        #expect(report.isUsable)
        #expect(report.note == "Couldn't list simulators with simctl")
    }

    // MARK: - Device

    @Test(arguments: ["UDID-1", "core-1"])
    func connectedDeviceByEitherID(id: String) throws {
        let report = try make(.device, ["DEVICE_ID": id])
        #expect(report.value == "Ben's iPhone — iPhone 16 Pro (iOS 26.0)")
        #expect(report.isUsable)
    }

    @Test func disconnectedDeviceIsAProblem() throws {
        let report = try make(.device, ["DEVICE_ID": "UDID-9", "DEVICE_NAME": "Old iPad"])
        #expect(report.status == .problem)
        #expect(lines(report).first == "device  Old iPad (not connected)  (.xcbrc)")
    }

    @Test func deviceIsNotCheckedWhenNotAsked() throws {
        let report = try make(.device, ["DEVICE_ID": "UDID-9", "DEVICE_NAME": "Old iPad"], checkDevices: false)
        #expect(report.isUsable)
        #expect(report.source == ".xcbrc, connection not checked")
    }

    // MARK: - Subsystem

    @Test func subsystemDefaultsToTheDetectedBundleID() throws {
        let report = try make(.subsystem, [:], facts: Self.facts(bundleID: "com.example.app"))
        #expect(report.value == "com.example.app")
        #expect(report.source == "the app's bundle ID")
    }

    @Test func subsystemIsNotSetBeforeTheAppIsBuilt() throws {
        let report = try make(.subsystem, [:])
        #expect(report.status == .notSet)
        #expect(report.tip == "Run 'xcb build', or 'xcb select subsystem' to choose one")
    }

    @Test func savedSubsystemWins() throws {
        let report = try make(.subsystem, ["LOG_SUBSYSTEM": "com.example.log"], facts: Self.facts(bundleID: "com.example.app"))
        #expect(report.value == "com.example.log")
        #expect(report.source == ".xcbrc")
    }
}
