import Foundation

/// Post-build summary of warnings, errors, and (optionally) test failures, formatted by xcbeautify.
enum ErrorSummary {
    /// Failure lines from a raw build log, capped at 50.
    /// ✘ = Swift Testing failures; ": error: -[" = XCTest assertion failures
    static func testFailureLines(in log: String) -> [String] {
        lines(log)
            .filter { $0.contains("✘ ") || $0.contains(": error: -[") }
            .prefix(50)
            .map(String.init)
    }

    /// Warning and error lines from xcbeautify's formatted output, which start with ⚠️ or ❌
    /// ([!] or [x] without colors). A passing run can still have errors that didn't fail the
    /// build, such as from a script phase. Drops the test and task lines, and the source lines
    /// xcbeautify prints under a compile diagnostic: with Swift's newer diagnostics, those
    /// aren't the line the diagnostic is on.
    static func warningAndErrorLines(inFormatted text: String) -> [String] {
        lines(text)
            .filter { line in ["⚠️", "❌", "[!]", "[x]"].contains { line.hasPrefix($0) } }
            .map(String.init)
    }

    static func nonBlankLines(_ text: String) -> [String] {
        lines(text)
            .filter { !$0.allSatisfy(\.isWhitespace) }
            .map(String.init)
    }

    /// Summary lines for a failed build: its warning and error lines, or if xcbeautify marked
    /// no error line (such as for an `xcodebuild: error:` it doesn't recognize), all of its
    /// output, so the summary always includes what failed the build.
    static func buildErrorLines(inFormatted text: String) -> [String] {
        let issues = warningAndErrorLines(inFormatted: text)
        let hasError = issues.contains { $0.hasPrefix("❌") || $0.hasPrefix("[x]") }
        return hasError ? issues : nonBlankLines(text)
    }

    enum Kind: Equatable {
        /// Warning and error lines, or everything if no error line is marked, for a failed build.
        case buildErrors
        /// Failing tests, for a test run where the build succeeded.
        case testFailures
        /// Warning and error lines only, for a successful build or passing test run. The rest
        /// of `xcbeautify --quiet`'s output would repeat the task and test lines just printed.
        case warningsAndErrors
    }

    /// Which summary to show after `xcodebuild test`. xcodebuild exits 65 when tests fail,
    /// but also for many build failures, such as compile errors, which then get the test
    /// failures summary (#39). Other non-zero statuses are build failures.
    static func kind(forTestStatus status: Int32) -> Kind {
        switch status {
        case 0: .warningsAndErrors
        case 65: .testFailures
        default: .buildErrors
        }
    }

    static func show(logPath: String, kind: Kind = .buildErrors) {
        let summary: [String]
        switch kind {
        case .testFailures:
            let log = (try? String(contentsOfFile: logPath, encoding: .utf8)) ?? ""
            let failures = testFailureLines(in: log)
            if failures.isEmpty { return }
            let failuresPath = NSTemporaryDirectory() + "xcb-failures-\(ProcessInfo.processInfo.processIdentifier).log"
            try? (failures.joined(separator: "\n") + "\n").write(toFile: failuresPath, atomically: true, encoding: .utf8)
            defer { try? FileManager.default.removeItem(atPath: failuresPath) }
            summary = nonBlankLines(Shell.capture(["xcbeautify", "--disable-logging"], stdinPath: failuresPath).output)
        case .warningsAndErrors:
            let formatted = Shell.capture(["xcbeautify", "--quiet", "--disable-logging"], stdinPath: logPath).output
            summary = warningAndErrorLines(inFormatted: formatted)
        case .buildErrors:
            let formatted = Shell.capture(["xcbeautify", "--quiet", "--disable-logging"], stdinPath: logPath).output
            summary = buildErrorLines(inFormatted: formatted)
        }

        guard !summary.isEmpty else { return }
        echo()
        echo(rule)
        summary.forEach { echo($0) }
        echo(rule)
    }
}
