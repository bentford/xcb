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

    @Test func warningsAndErrorsAfterPassingTestRun() {
        #expect(ErrorSummary.kind(forTestStatus: 0) == .warningsAndErrors)
    }

    @Test func summaryKindAfterFailedTestRun() {
        #expect(ErrorSummary.kind(forTestStatus: 65) == .testFailures)
        #expect(ErrorSummary.kind(forTestStatus: 1) == .buildErrors)
        #expect(ErrorSummary.kind(forTestStatus: 70) == .buildErrors)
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
