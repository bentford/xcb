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

    enum Kind: Equatable {
        /// Errors and warnings, for a failed build.
        case buildErrors
        /// Failing tests, for a test run where the build succeeded.
        case testFailures
        /// Warning and error lines only, for a passing test run. The rest of
        /// `xcbeautify --quiet`'s output would repeat the test output just printed.
        case warningsAndErrors
    }

    /// Which summary to show after `xcodebuild test`. xcodebuild exits 65 when tests fail
    /// and with another non-zero status when the build fails.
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
            summary = nonBlankLines(Shell.capture(["xcbeautify", "--quiet"], stdinPath: logPath).output)
        }

        guard !summary.isEmpty else { return }
        echo()
        echo(rule)
        summary.forEach { echo($0) }
        echo(rule)
    }
}
