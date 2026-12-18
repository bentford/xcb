import Testing
@testable import XCBCore

@Suite struct TraceFilesTests {
    @Test(arguments: [
        ("App-20261218_062720.trace", "App", true),
        ("App-Widgets-20261218_062720.trace", "App", false),
        ("App-Widgets-20261218_062720.trace", "App-Widgets", true),
        ("My-App-20261218_062720.trace", "My/App", true),
        ("App-20261218_062720.trace", "Other", false),
        ("App-2026121_062720.trace", "App", false),
        ("App-20261218-062720.trace", "App", false),
        ("App-20261218_062720.xcresult", "App", false),
        ("Anything.trace", "", true),
        ("notes.txt", "", false),
    ])
    func matchesTracesForTheScheme(name: String, scheme: String, matches: Bool) {
        #expect(App.isTrace(name, forScheme: scheme) == matches)
    }

    @Test func replacesSlashesInFileNames() {
        #expect(App.traceFileStem("Group/App") == "Group-App")
        #expect(App.traceFileStem("App") == "App")
    }
}
