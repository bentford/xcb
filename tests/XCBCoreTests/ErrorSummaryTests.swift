import Foundation
import Testing
@testable import XCBCore

@Suite struct ErrorSummaryTests {
    @Test func extractsSwiftTestingFailures() {
        let failures = ErrorSummary.testFailureLines(in: """
            note: Build complete!
            ◇ Test run started.
            ◇ Suite MyTests started.
            ◇ Test myPassingTest() started.
            ✔ Test myPassingTest() passed after 0.001 seconds.
            ◇ Test myFailingTest() started.
            ✘ Test myFailingTest() recorded an issue at MyTests.swift:42:9: Expectation failed: (a → 1) == (2)
            ✘ Test myFailingTest() failed after 0.010 seconds with 1 issue.
            ✘ Suite MyTests failed after 0.011 seconds with 1 issue.
            ✘ Test run with 2 tests failed after 0.011 seconds with 1 issue.
            """)
        #expect(failures.count == 4)
        #expect(failures[0].contains("recorded an issue at MyTests.swift:42:9"))
        #expect(failures.contains { $0.contains("Suite MyTests failed") })
        #expect(!failures.contains { $0.contains("myPassingTest") || $0.contains("Build complete") })
    }

    @Test func extractsXCTestFailures() {
        let failures = ErrorSummary.testFailureLines(in: """
            note: Build complete!
            Test Case '-[MyTests testSomething]' started.
            /path/to/MyTests.swift:42: error: -[MyTests testSomething] : XCTAssertEqual failed: ("foo") is not equal to ("bar")
            Test Case '-[MyTests testSomething]' failed (0.001 seconds).
            """)
        #expect(failures.count == 1)
        #expect(failures[0].contains("XCTAssertEqual failed"))
    }

    @Test func extractsXCTestFailuresWithUnknownLocation() {
        let failures = ErrorSummary.testFailureLines(in: """
            <unknown>:0: error: -[AppTests.FooTests testBar] : failed: caught "NSInvalidArgumentException"
            Test Case '-[AppTests.FooTests testBar]' failed (0.001 seconds).
            """)
        #expect(failures.count == 1)
        #expect(failures[0].contains("caught"))
    }

    @Test func extractsIndentedSwiftTestingFailures() {
        #expect(ErrorSummary.testFailureLines(in: "  ✘ Test foo() failed after 0.001 seconds with 1 issue.").count == 1)
    }

    @Test func ignoresOtherCrossLines() {
        // Such as from a lint script phase
        #expect(ErrorSummary.testFailureLines(in: "✘ lint rule trailing_whitespace failed").isEmpty)
    }

    @Test func scriptPhaseCrossLineDoesNotHideBuildFailure() {
        let log = "✘ lint rule trailing_whitespace failed\n" + Self.quietBuildFailedLog
        #expect(ErrorSummary.kind(forTestStatus: 65, log: log) == .buildErrors)
    }

    @Test func recognizesEchoedSourceLines() {
        #expect(ErrorSummary.isEchoedSource("16 |         let broken: Int = \"nope\""))
        #expect(ErrorSummary.isEchoedSource("   |                           `- error: cannot convert"))
        #expect(!ErrorSummary.isEchoedSource("<unknown>:0: error: -[A b] : failed"))
        #expect(!ErrorSummary.isEchoedSource("✘ Test foo() failed"))
    }

    @Test func noFailuresWhenTestsPass() {
        #expect(ErrorSummary.testFailureLines(in: """
            note: Build complete!
            ◇ Test run started.
            ✔ Test myPassingTest() passed after 0.001 seconds.
            """).isEmpty)
    }

    @Test func capsAtFiftyLines() {
        let log = (1...80).map { "✘ Test t\($0)() failed" }.joined(separator: "\n")
        #expect(ErrorSummary.testFailureLines(in: log).count == 50)
    }

    // Raw `xcodebuild test` log endings for a build that fails and for failing tests (#39),
    // from WarnApp with a compile error added
    static let buildFailedLog = """
        /Users/x/App/Foo.swift:22:19: error: cannot convert value of type 'String' to specified type 'Int'
        Test session results: /Users/x/Logs/Test/Test-App.xcresult

        Testing failed:
        \tCannot convert value of type 'String' to specified type 'Int'
        \tTesting cancelled because the build failed.

        ** TEST FAILED **


        The following build commands failed:
        \tSwiftCompile normal arm64 /Users/x/App/Foo.swift (in target 'App' from project 'App')
        \tTesting workspace App with scheme App
        (2 failures)
        """
    static let testsFailedLog = """
        ✘ Test myFailingTest() recorded an issue at MyTests.swift:42:9: Expectation failed
        Test session results: /Users/x/Logs/Test/Test-App.xcresult

        ** TEST FAILED **
        """

    @Test func warningsAndErrorsAfterPassingTestRun() {
        #expect(ErrorSummary.kind(forTestStatus: 0, log: "") == .warningsAndErrors)
        #expect(ErrorSummary.kind(forTestStatus: 0, buildOnly: true, log: "") == .warningsAndErrors)
    }

    @Test func summaryKindAfterFailedTestRun() {
        #expect(ErrorSummary.kind(forTestStatus: 65, log: Self.testsFailedLog) == .testFailures)
        #expect(ErrorSummary.kind(forTestStatus: 1, log: "") == .buildErrors)
        #expect(ErrorSummary.kind(forTestStatus: 70, log: "") == .buildErrors)
    }

    @Test func buildErrorsWhenBuildFailsDuringTestRun() {
        #expect(ErrorSummary.buildFailed(log: Self.buildFailedLog))
        #expect(!ErrorSummary.buildFailed(log: Self.testsFailedLog))
        #expect(ErrorSummary.kind(forTestStatus: 65, log: Self.buildFailedLog) == .buildErrors)
    }

    // Raw `xcodebuild test -quiet` log ending for a compile error: no build commands list
    static let quietBuildFailedLog = """
        /Users/x/App/Foo.swift:22:19: error: cannot convert value of type 'String' to specified type 'Int'
        Testing failed:
        \tCannot convert value of type 'String' to specified type 'Int'
        \tTesting cancelled because the build failed.

        ** TEST FAILED **
        """

    @Test func eitherMarkerMeansTheBuildFailed() {
        #expect(ErrorSummary.kind(forTestStatus: 65, log: Self.quietBuildFailedLog) == .buildErrors)
        #expect(ErrorSummary.buildFailed(log: "** TEST FAILED **\nThe following build commands failed:\n\tLd App\n(1 failure)"))
    }

    @Test func cancelledLineSettlesBuildFailureOverFailureLookingLines() {
        // An Objective-C diagnostic that names a method looks like an XCTest failure
        let log = "/Users/x/App/Foo.m:10:1: error: -[Foo bar] is unavailable\n" + Self.quietBuildFailedLog
        #expect(ErrorSummary.kind(forTestStatus: 65, log: log) == .buildErrors)
    }

    @Test func cancelledLineOutsideTestingFailedBlockDoesNotCount() {
        // Such as a test that prints a captured log, then the test host crashes
        #expect(!ErrorSummary.buildFailed(log: """
            Test log fixture:
            \tTesting cancelled because the build failed.
            Testing cancelled because the build failed.
            ** TEST FAILED **
            """))
    }

    @Test func blankLineInsideFailedCommandsListDoesNotEndIt() {
        #expect(ErrorSummary.buildFailed(log: """
            The following build commands failed:

            \tSwiftCompile normal arm64 /Users/x/App/Foo.swift (in target 'App' from project 'App')
            (1 failure)
            """))
    }

    @Test func extractsSwiftTestingFailuresWithAPrefix() {
        #expect(ErrorSummary.testFailureLines(in: "\u{1B}[31m✘ Test foo() recorded an issue at A.swift:1:1").count == 1)
    }

    @Test func failedCommandsListWithOnlyTestingIsNotABuildFailure() {
        // Such as from a test host that crashed, if xcodebuild lists the test action alone
        #expect(!ErrorSummary.buildFailed(log: """
            ** TEST FAILED **

            The following build commands failed:
            \tTesting workspace App with scheme App
            (1 failure)
            Ld App
            """))
    }

    @Test func echoedSourceLinesAreNotTestFailures() {
        // The compiler echoes source lines under a diagnostic in the raw log
        let log = """
            /Users/x/App/Foo.swift:16:27: error: cannot convert value of type 'String' to specified type 'Int'
            15 |         let label = "✘ Test foo() failed"
            16 |         let broken: Int = "nope"
            17 |         let selector = ": error: -[Foo bar]"
            """ + "\n" + Self.buildFailedLog
        #expect(ErrorSummary.testFailureLines(in: log).isEmpty)
        #expect(ErrorSummary.kind(forTestStatus: 65, log: log) == .buildErrors)
    }

    @Test func markerInsideFailingTestOutputIsNotABuildFailure() {
        let log = """
            Test log parser started
            The following build commands failed:
            ✘ Test parsesLog() recorded an issue at ParserTests.swift:10:5: Expectation failed
            ** TEST FAILED **
            """
        #expect(ErrorSummary.kind(forTestStatus: 65, log: log) == .testFailures)
        #expect(!ErrorSummary.buildFailed(log: "note: The following build commands failed: is printed by xcodebuild"))
    }

    @Test func failedBuildForTestingIsAlwaysABuildFailure() {
        #expect(ErrorSummary.kind(forTestStatus: 65, buildOnly: true, log: "") == .buildErrors)
        #expect(ErrorSummary.kind(forTestStatus: 65, buildOnly: true, log: Self.testsFailedLog) == .buildErrors)
    }

    @Test func exit65WithNoMarkerIsTestFailures() {
        // Such as a log that couldn't be read
        #expect(ErrorSummary.kind(forTestStatus: 65, log: "") == .testFailures)
    }

    @Test func readsLogWithInvalidUTF8() throws {
        let path = NSTemporaryDirectory() + "xcb-invalid-utf8-\(UUID().uuidString).log"
        defer { try? FileManager.default.removeItem(atPath: path) }
        var data = Data("script output: ".utf8)
        data.append(contentsOf: [0xFF, 0xFE, 0x0A])
        data.append(Data(Self.buildFailedLog.utf8))
        try data.write(to: URL(fileURLWithPath: path))
        #expect(ErrorSummary.buildFailed(log: ErrorSummary.readLog(path)))
        #expect(ErrorSummary.readLog(path + ".missing") == "")
    }

    @Test func keepsOnlyWarningAndErrorLinesFromFormattedOutput() {
        // xcbeautify --quiet output for a passing test run with warnings and a script phase error
        let formatted = """
            [\u{1B}[36mApp\u{1B}[0m] \u{1B}[1mCompiling\u{1B}[0m Foo.swift
            ⚠️  /Users/x/App/Foo.swift:12:9: \u{1B}[33mvariable 'x' was never used\u{1B}[0m
                    let x = 1
            \u{1B}[32m        ~~~~^\u{1B}[0m
            ⚠️  /Users/x/App/Bar.swift:17:13: \u{1B}[33m'foo()' is deprecated\u{1B}[0m
            15 |         let unused = 42
            16 |         var neverMutated = "Hello"
            ⚠️ \u{1B}[33mld: \u{1B}[0m\u{1B}[33mobject file was built for newer iOS version\u{1B}[0m
            [!]  /Users/x/App/Info.plist: plist thing
            [\u{1B}[36mApp\u{1B}[0m] \u{1B}[1mRunning script\u{1B}[0m Lint
            ❌ \u{1B}[31merror: lint found 3 problems\u{1B}[0m
            [x] error: no colors
            Executed 0 tests, with 0 failures (0 unexpected) in 0.000 (0.000) seconds
            Test run started.
            Suite MyTests started
                ⚠️  Test known() recorded a known issue at MyTests.swift:6:9
            Suite MyTests passed after 0.004 seconds
            Test Execute Succeeded
            """
        let summary = ErrorSummary.warningAndErrorLines(inFormatted: formatted)
        #expect(summary.count == 6)
        #expect(summary[0].contains("Foo.swift:12:9"))
        #expect(summary[1].contains("Bar.swift:17:13"))
        #expect(summary[2].contains("ld: "))
        #expect(summary[3].contains("Info.plist"))
        #expect(summary[4].contains("lint found 3 problems"))
        #expect(summary[5].contains("no colors"))
    }

    @Test func noSummaryLinesFromCleanPassingRun() {
        #expect(ErrorSummary.warningAndErrorLines(inFormatted: """
            Executed 0 tests, with 0 failures (0 unexpected) in 0.000 (0.000) seconds
            Test run started.
            Suite MyTests passed after 0.004 seconds
            Test Execute Succeeded
            """).isEmpty)
    }

    @Test func buildErrorsKeepOnlyWarningAndErrorLines() {
        // xcbeautify --quiet output for a failed build
        let summary = ErrorSummary.buildErrorLines(inFormatted: """
            [App] Processing App-Info.plist
            ❌ /Users/x/App/Foo.swift:22:19: cannot convert value of type 'String' to specified type 'Int'
            20 | }
            21 |
            [App] Linking App
            [x] ld: symbol(s) not found for architecture arm64
            """)
        #expect(summary.count == 2)
        #expect(summary[0].contains("Foo.swift:22:19"))
        #expect(summary[1].contains("ld: symbol(s) not found"))
    }

    @Test func buildErrorsShowEverythingWhenNoLineIsMarked() {
        let summary = ErrorSummary.buildErrorLines(inFormatted: """
            xcodebuild: error: Unable to find a destination matching the provided destination specifier:

            \t\t{ id:BAD }
            """)
        #expect(summary == [
            "xcodebuild: error: Unable to find a destination matching the provided destination specifier:",
            "\t\t{ id:BAD }",
        ])
    }

    @Test func buildErrorsShowEverythingWhenOnlyWarningsAreMarked() {
        let summary = ErrorSummary.buildErrorLines(inFormatted: """
            ⚠️  /Users/x/App/Foo.swift:12:9: 'foo()' is deprecated
            xcodebuild: error: something xcbeautify doesn't recognize
            """)
        #expect(summary == [
            "⚠️  /Users/x/App/Foo.swift:12:9: 'foo()' is deprecated",
            "xcodebuild: error: something xcbeautify doesn't recognize",
        ])
    }

    @Test func dropsBlankLines() {
        #expect(ErrorSummary.nonBlankLines("\n  \nerror: one\n\t\nwarning: two\n") == ["error: one", "warning: two"])
    }
}
