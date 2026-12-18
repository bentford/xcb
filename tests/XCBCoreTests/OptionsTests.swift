import Testing
@testable import XCBCore

@Suite struct OptionsTests {
    func parse(_ args: String) throws -> Options {
        var options = Options()
        try options.parse(args.split(separator: " ").map(String.init))
        return options
    }

    @Test(arguments: [
        ("build", Action.build),
        ("build run", .buildRun),
        ("test", .test),
        ("test coverage", .coverage),
        ("run", .run),
        ("clean", .clean),
        ("purge", .purge),
        ("setup", .setup),
        ("log", .log),
        ("trace", .trace),
        ("trace report", .traceReport),
    ])
    func mapsActionsAndSubActions(args: String, expected: Action) throws {
        #expect(try parse(args).action == expected)
    }

    @Test func mapsLegacySelectIphoneToSimulator() throws {
        #expect(try parse("select iphone").selectTarget == .simulator)
    }

    @Test func parsesFlags() throws {
        let options = try parse("test coverage -s App -w App.xcworkspace -d device --device-id D --only-testing T/C --filter Kit --detailed -q -a")
        #expect(options.scheme == "App")
        #expect(options.workspace == "App.xcworkspace")
        #expect(options.destinationType == "device")
        #expect(options.deviceID == "D")
        #expect(options.onlyTesting == ["T/C"])
        #expect(options.filter == "Kit")
        #expect(options.detailed && options.quiet && options.audible)
    }

    @Test func parsesLogFlags() throws {
        let options = try parse("log --subsystem com.example.app -c Networking --category Auth*")
        #expect(options.subsystem == "com.example.app")
        #expect(options.categories == ["Networking", "Auth*"])
        #expect(options.logLevel == "debug")
    }

    @Test(arguments: ["default", "info", "debug"])
    func parsesLogLevel(level: String) throws {
        #expect(try parse("log --level \(level)").logLevel == level)
    }

    @Test func parsesShowWithoutTarget() throws {
        let options = try parse("show")
        #expect(options.action == .show)
        #expect(options.showTarget == nil)
    }

    @Test(arguments: ShowTarget.allCases)
    func parsesShowTargets(target: ShowTarget) throws {
        #expect(try parse("show \(target.rawValue)").showTarget == target)
    }

    @Test func rejectsUnknownShowTarget() {
        #expect(throws: UsageError.self) { try parse("show bogus") }
    }

    @Test func showTakesFlags() throws {
        let options = try parse("show scheme -s App")
        #expect(options.showTarget == .scheme)
        #expect(options.scheme == "App")
    }

    @Test func mapsSelectSubsystem() throws {
        #expect(try parse("select subsystem").selectTarget == .subsystem)
    }

    @Test func loadsSubsystemFromConfig() throws {
        var options = Options()
        options.apply(config: ["LOG_SUBSYSTEM": "com.example.app"])
        try options.parse(["log"])
        #expect(options.subsystem == "com.example.app")
    }

    @Test func flagsOverrideConfig() throws {
        var options = Options()
        options.apply(config: ["SCHEME": "Saved", "WORKSPACE": "Saved.xcworkspace"])
        try options.parse(["build", "-s", "Override"])
        #expect(options.scheme == "Override")
        #expect(options.workspace == "Saved.xcworkspace")
    }

    @Test(arguments: ["--only-testing T/C", "--only-testing:T/C", "--only T/C"])
    func parsesOnlyTestingFormsAndItsOldName(flag: String) throws {
        #expect(try parse("test \(flag)").onlyTesting == ["T/C"])
    }

    @Test(arguments: ["--skip-testing T/C", "--skip-testing:T/C"])
    func parsesSkipTestingForms(flag: String) throws {
        #expect(try parse("test \(flag)").skipTesting == ["T/C"])
    }

    @Test func repeatsTestSelection() throws {
        let options = try parse("test --only-testing A --only B/C --only-testing:D --skip-testing A/X --skip-testing:A/Y/z")
        #expect(options.onlyTesting == ["A", "B/C", "D"])
        #expect(options.skipTesting == ["A/X", "A/Y/z"])
    }

    @Test(arguments: ["--only-testing:", "--skip-testing:", "--only-testing", "--skip-testing"])
    func requiresATestIdentifier(flag: String) throws {
        #expect(throws: UsageError.self) { try parse("test \(flag)") }
    }

    @Test(arguments: ["--last-results", "--skip-build"])
    func parsesLastResultsAndItsOldName(flag: String) throws {
        #expect(try parse("test coverage \(flag)").lastResults)
    }

    @Test func skipsPackageUpdatesOnlyWhenAskedTo() throws {
        #expect(try parse("build").skipPackageUpdates == false)
        #expect(try parse("build --skip-package-updates").skipPackageUpdates)
    }

    @Test(arguments: [("1", true), ("true", true), ("YES", true), ("0", false), ("false", false), ("", false)])
    func loadsSkipPackageUpdatesFromConfig(value: String, expected: Bool) {
        var options = Options()
        options.apply(config: ["SKIP_PACKAGE_UPDATES": value])
        #expect(options.skipPackageUpdates == expected)
    }

    @Test func flagOverridesSavedSkipPackageUpdates() throws {
        var options = Options()
        options.apply(config: ["SKIP_PACKAGE_UPDATES": "1"])
        try options.parse(["build", "--no-skip-package-updates"])
        #expect(options.skipPackageUpdates == false)
    }

    @Test(arguments: [("0", false), ("false", false), ("NO", false), ("off", false), ("1", true), ("", true), ("nope", true)])
    func loadsFastAppLookupFromConfig(value: String, expected: Bool) {
        var options = Options()
        options.apply(config: ["FAST_APP_LOOKUP": value])
        #expect(options.fastAppLookup == expected)
    }

    @Test func fastAppLookupFlagsOverrideConfig() throws {
        var off = Options()
        off.apply(config: ["FAST_APP_LOOKUP": "0"])
        try off.parse(["run", "--fast-app-lookup"])
        #expect(off.fastAppLookup)

        var on = Options()
        try on.parse(["run", "--no-fast-app-lookup"])
        #expect(on.fastAppLookup == false)
    }

    @Test func helpShowsWherePackageUpdateSkippingComesFrom() throws {
        var saved = Options()
        saved.apply(config: ["SKIP_PACKAGE_UPDATES": "1", "FAST_APP_LOOKUP": "0"])
        #expect(saved.usage().contains("Don't check remote packages for updates (on, from .xcbrc)"))
        #expect(saved.usage().contains("Find the app in DerivedData (run actions) (off)"))

        #expect(try parse("build --skip-package-updates").usage().contains("for updates (on)"))
        #expect(Options().usage().contains("for updates (off)"))
    }

    @Test func loadsExtraDestinationsFromConfig() throws {
        var options = Options()
        options.apply(config: ["SIMULATOR_ID": "A", "SIMULATOR_IDS": "B, A,,C", "DEVICE_ID": "d1", "DEVICE_IDS": "D1,D2"])
        try options.parse(["build"])
        #expect(options.destinationIDs == ["A", "B", "C"])
        #expect(options.hasMultipleDestinations)
        options.destinationType = "device"
        #expect(options.destinationIDs == ["d1", "D2"])
    }

    @Test func oneDestinationOnTheCommandLineReplacesTheSavedSet() throws {
        var options = Options()
        options.apply(config: ["SIMULATOR_ID": "A", "SIMULATOR_IDS": "B", "DEVICE_ID": "D1", "DEVICE_IDS": "D2"])
        try options.parse(["build", "--simulator-id", "X"])
        #expect(options.destinationIDs == ["X"])
        try options.parse(["build", "-d", "device", "--device-id", "Y"])
        #expect(options.destinationIDs == ["Y"])
    }

    @Test func anotherDestinationOnTheCommandLineDropsTheSavedName() throws {
        var options = Options()
        options.apply(config: ["SIMULATOR_ID": "A", "SIMULATOR_NAME": "iPhone 17", "SIMULATOR_OS": "26.2",
                               "DEVICE_ID": "d1", "DEVICE_NAME": "My iPhone"])
        try options.parse(["build", "--simulator-id", "X", "--device-id", "D2"])
        #expect(options.simulatorName.isEmpty && options.simulatorOS.isEmpty)
        #expect(options.deviceName.isEmpty)
    }

    @Test func theSavedDestinationOnTheCommandLineKeepsItsName() throws {
        var options = Options()
        options.apply(config: ["SIMULATOR_ID": "A", "SIMULATOR_NAME": "iPhone 17", "SIMULATOR_OS": "26.2",
                               "DEVICE_ID": "d1", "DEVICE_NAME": "My iPhone"])
        try options.parse(["build", "--simulator-id", "a", "--device-id", "D1"])
        #expect(options.simulatorName == "iPhone 17" && options.simulatorOS == "26.2")
        #expect(options.deviceName == "My iPhone")
    }

    @Test func onlyActiveResourcesIsUnsetByDefault() throws {
        #expect(try parse("build").onlyActiveResources == nil)
        #expect(try parse("build --only-active-resources").onlyActiveResources == true)
        #expect(try parse("build --no-only-active-resources").onlyActiveResources == false)
    }

    @Test func onlyActiveResourcesFlagOverridesConfig() throws {
        var options = Options()
        options.apply(config: ["ONLY_ACTIVE_RESOURCES": "1"])
        #expect(options.onlyActiveResources == true && options.onlyActiveResourcesFromConfig)
        try options.parse(["build", "--no-only-active-resources"])
        #expect(options.onlyActiveResources == false && !options.onlyActiveResourcesFromConfig)
    }

    @Test(arguments: ["select simulator --multiple", "select device --multiple", "select destination --multiple"])
    func parsesMultiple(args: String) throws {
        #expect(try parse(args).multiple)
    }

    @Test(arguments: ["build --multiple", "select scheme --multiple"])
    func rejectsMultipleOutsideDestinationPickers(args: String) {
        #expect(throws: UsageError.self) { try parse(args) }
    }

    @Test func parsesPurgeTargets() throws {
        #expect(try parse("purge").purgeTarget == nil)
        #expect(try parse("purge coverage").purgeTarget == .coverage)
        #expect(try parse("purge traces --force").purgeTarget == .traces)
        #expect(throws: UsageError.self) { try parse("purge bogus") }
    }

    @Test func parsesTraceFlags() throws {
        let options = try parse("trace --from-launch --duration 500ms --json --include-system --top 5")
        #expect(options.action == .trace)
        #expect(options.fromLaunch && options.json && options.includeSystem)
        #expect(options.traceDuration == "500ms")
        #expect(options.top == 5)
    }

    @Test func traceDefaults() throws {
        let options = try parse("trace")
        #expect(!options.fromLaunch && !options.json && !options.includeSystem)
        #expect(options.traceDuration.isEmpty && options.top == nil)
    }

    @Test func parsesTraceReportPath() throws {
        let options = try parse("trace report /tmp/x.trace --top 3")
        #expect(options.action == .traceReport)
        #expect(options.tracePath == "/tmp/x.trace")
        #expect(options.top == 3)
        #expect(try parse("trace report --json").tracePath.isEmpty)
    }

    @Test(arguments: [("10s", "10s"), ("500ms", "500ms"), ("2m", "2m"), ("1h", "1h"), ("15", "15s")])
    func acceptsTraceDurations(value: String, expected: String) throws {
        #expect(try Options.traceDuration(value) == expected)
    }

    @Test(arguments: ["", "s", "0s", "-5s", "1.5s", "10x", "ten", "10 s"])
    func rejectsTraceDurations(value: String) {
        #expect(throws: UsageError.self) { try Options.traceDuration(value) }
    }

    @Test(arguments: [
        "trace nope", "trace --top 0", "trace --top x", "trace --duration",
        "build --json", "run --include-system", "log --top 5",
        "trace report --from-launch", "trace report --duration 5s", "build --from-launch",
    ])
    func rejectsInvalidTraceCommandLines(args: String) {
        #expect(throws: UsageError.self) { try parse(args) }
    }

    @Test(arguments: ["", "foobar", "build nope", "test nope", "select", "select nope", "run extra", "log extra", "log -c", "log --level", "log --level error", "build --bogus", "build -s", "build --help"])
    func rejectsInvalidCommandLines(args: String) {
        #expect(throws: UsageError.self) { try parse(args) }
    }
}
