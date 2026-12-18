import Foundation

/// Post-build summary of warnings, errors, and (optionally) test failures, formatted by xcbeautify.
enum ErrorSummary {
    /// Failure lines from a raw build log, capped at 50: Swift Testing's `✘ Test` and
    /// `✘ Suite` lines, and XCTest's assertion failures, which have `: error: -[` after the
    /// file and line (`<unknown>:0` when XCTest doesn't know where). Never the source lines
    /// the compiler echoes under a diagnostic (`12 | ...`), whatever code they hold, or other
    /// `✘` lines, such as from a lint script phase.
    static func testFailureLines(in log: String) -> [String] {
        lines(log)
            .filter { line in
                !isEchoedSource(line)
                    && ["✘ Test ", "✘ Suite ", ": error: -["].contains { line.contains($0) }
            }
            .prefix(50)
            .map(String.init)
    }

    /// Whether `line` is a source line the compiler echoes under a diagnostic, such as
    /// `12 |     let x = 1` or the `   |` marker line under it.
    static func isEchoedSource(_ line: Substring) -> Bool {
        let rest = line.drop { $0.isWhitespace || $0.isNumber }
        return rest.hasPrefix("|")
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

    /// Which summary to show after `xcodebuild test`, or with `buildOnly`, after the
    /// `build-for-testing` run that `--without-building` does first, where any failure is a
    /// build failure. xcodebuild exits 65 when tests fail, but also when the build fails, such
    /// as from a compile error (#39), so a 65 is told apart by the raw log (see `buildFailed`).
    /// Other non-zero statuses are build failures. `log` is only read for a 65.
    static func kind(forTestStatus status: Int32, buildOnly: Bool = false, log: @autoclosure () -> String) -> Kind {
        switch status {
        case 0: .warningsAndErrors
        case 65 where !buildOnly && !buildFailed(log: log()): .testFailures
        default: .buildErrors
        }
    }

    /// Whether a raw `xcodebuild test` log shows that the build failed. Under `Testing failed:`,
    /// xcodebuild lists the errors and then `Testing cancelled because the build failed.`,
    /// which settles it, whatever else the log holds. Failing tests mean the build succeeded.
    /// Otherwise, without `-quiet`, the commands listed under `The following build commands
    /// failed:` show it, as long as there's one besides `Testing workspace ...`.
    static func buildFailed(log: String) -> Bool {
        let all = lines(log)
        if indentedLines(after: "Testing failed:", in: all)
            .contains(where: { $0.hasPrefix("Testing cancelled because the build failed") }) {
            return true
        }
        guard testFailureLines(in: log).isEmpty else { return false }
        return indentedLines(after: "The following build commands failed:", in: all)
            .contains { !$0.hasPrefix("Testing ") }
    }

    /// The indented lines under each line that is exactly `header`, without their indentation,
    /// skipping blank lines. Each block ends at the next line that isn't indented, such as
    /// `(2 failures)` or `** TEST FAILED **`.
    static func indentedLines(after header: String, in lines: [Substring]) -> [Substring] {
        var result: [Substring] = []
        var inBlock = false
        for line in lines {
            if line == header {
                inBlock = true
            } else if inBlock {
                let text = line.drop(while: \.isWhitespace)
                if text.isEmpty { continue }
                if text.count == line.count { inBlock = false; continue }
                result.append(text)
            }
        }
        return result
    }

    /// The raw log at `path`, with any invalid UTF-8 replaced rather than dropping the whole
    /// log, or "" if it can't be read.
    static func readLog(_ path: String) -> String {
        guard let data = FileManager.default.contents(atPath: path) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    /// Shows the summary for the run logged at `logPath`. `log` is that raw log if the caller
    /// has already read it, so test failures don't read it again.
    static func show(logPath: String, kind: Kind = .buildErrors, log: String? = nil) {
        let summary: [String]
        switch kind {
        case .testFailures:
            let failures = testFailureLines(in: log ?? readLog(logPath))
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
        echo("")
        echo(rule)
        summary.forEach { echo($0) }
        echo(rule)
    }
}
