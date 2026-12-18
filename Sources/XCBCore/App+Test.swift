import Foundation

/// `test`, `test coverage`, and `purge`.
extension App {
    func test(xcresultPath existingXcresult: String) throws {
        if options.dryRun && reusesResults {
            echo("\(yellow)xcrun xccov view --report --json <most-recent>.xcresult\(reset)")
            return
        }

        let coverage = options.action == .coverage
        echo("🔨 Building and testing scheme: \(options.scheme)")
        echo("   Workspace: \(options.workspace)")
        showDestination()
        showPackageUpdates()
        echo("   Action: \(options.action.rawValue)")
        if !options.onlyTesting.isEmpty {
            echo("   Only: \(options.onlyTesting.joined(separator: ", "))")
        }
        if !options.skipTesting.isEmpty {
            echo("   Skip: \(options.skipTesting.joined(separator: ", "))")
        }
        if options.withoutBuilding {
            echo("   Build: skipped, using the last build for testing (builds once if there isn't one)")
        }

        let selection = options.onlyTesting.map { "-only-testing:\($0)" }
            + options.skipTesting.map { "-skip-testing:\($0)" }

        if options.dryRun {
            var preview = options.quiet ? ["-quiet"] : []
            preview += targetArguments
            if coverage {
                preview += [
                    "-enableCodeCoverage YES",
                    "-resultBundlePath \"/tmp/\(options.scheme)-Coverage-<timestamp>.xcresult\"",
                ]
            }
            preview += selection
            preview.append("2>&1 | xcbeautify")
            if options.withoutBuilding {
                // -xctestrun replaces -workspace/-scheme (so no package resolution either);
                // coverage was decided when it was built.
                let dropped = ["-workspace", "-scheme", "-enableCodeCoverage", "-skipPackageUpdates"]
                preview = preview.filter { argument in !dropped.contains { argument.hasPrefix($0) } }
                showCommand("xcodebuild test-without-building", ["-xctestrun <DerivedData>/Build/Products/\(options.scheme)[_<TestPlan>]_<platform><version>.xctestrun"] + preview)
            } else {
                showCommand("xcodebuild test", preview)
            }
            return
        }

        if !reusesResults {
            try requireXcbeautify()
            try requireConnectedDevice()
        }

        guard coverage else {
            let logPath = buildLogPath()
            echo("")
            let status = try runBeautified(try testArguments(coverage: false, selection), logPath: logPath)
            reportTestStatus(status, logPath: logPath)
            playSound(status)
            if status != 0 { throw ExitCode(status) }
            return
        }

        var xcresultPath = existingXcresult
        var status: Int32 = 0
        if !reusesResults {
            // Write the result bundle to /tmp — DerivedData eventually cleans its own copies,
            // and /tmp avoids cluttering the project directory
            let stamp = timestamp()
            xcresultPath = "/tmp/\(options.scheme)-Coverage-\(stamp).xcresult"
            let logPath = buildLogPath(stamp)
            echo("   xcresult: \(xcresultPath)")
            echo("")

            let args = try testArguments(coverage: true, ["-resultBundlePath", xcresultPath] + selection)
            status = try runBeautified(args, logPath: logPath)
            if reportTestStatus(status, logPath: logPath) == .buildErrors && status == 65 {
                // The build failed, so no tests ran and there's no coverage to report. Other
                // failures, such as an interrupted run, may still have partial coverage.
                playSound(status)
                throw ExitCode(status)
            }
        }

        // Extract and display coverage report
        echo("")
        if let report = loadCoverage(xcresultPath) {
            let filter = options.filterScheme ? options.scheme : options.filter
            CoverageFormatter.summary(report, xcresultPath: xcresultPath, modified: modificationDate(xcresultPath), filter: filter)
                .forEach { echo($0) }
            if options.detailed {
                CoverageFormatter.detailed(report, filter: filter).forEach { echo($0) }
            }
        } else {
            echo("\(yellow)⚠ No coverage data found in .xcresult\(reset)")
            echo("\(yellow)Make sure tests were run with code coverage enabled.\(reset)")
            if reusesResults { throw ExitCode(1) }
        }

        echo("")
        echo("\(cyan)📁 Full results:\(reset) \(xcresultPath)")
        echo("\(cyan)   View in Xcode:\(reset) open \(xcresultPath)")
        if reusesResults { return }

        playSound(status)
        if status != 0 { throw ExitCode(status) }
    }

    /// `xcodebuild test`, or with --without-building, `test-without-building` from the scheme's
    /// `.xctestrun` (building for testing once when there isn't one yet).
    private func testArguments(coverage: Bool, _ extra: [String]) throws -> [String] {
        let coverageFlag = coverage ? ["-enableCodeCoverage", "YES"] : []
        guard options.withoutBuilding else {
            return xcodebuild("test", quiet: options.quiet, coverageFlag + extra)
        }
        let workspace = URL(fileURLWithPath: options.workspace).standardizedFileURL.path
        let platform = options.destinationType == "device" ? "iphoneos" : "iphonesimulator"
        let locator = AppLocator(workspace: workspace, scheme: options.scheme, platform: platform)

        var lookup = locator.testRun(coverage: coverage)
        if lookup == .notBuilt {
            echo("\(blue)🔨 No build for testing yet. Building once so later runs can skip the build...\(reset)")
            let logPath = buildLogPath()
            let status = try runBeautified(xcodebuild("build-for-testing", quiet: options.quiet, coverageFlag), logPath: logPath)
            if status != 0 {
                reportTestStatus(status, logPath: logPath, buildOnly: true)
                playSound(status)
                throw ExitCode(status)
            }
            try? FileManager.default.removeItem(atPath: logPath)
            // We just built it with the right coverage setting, so take the newest one as is,
            // rather than building again if the coverage check doesn't recognize it.
            lookup = locator.testRun(coverage: false)
        }
        guard case .found(let testRun) = lookup else {
            // Custom build locations or an unreadable scheme: xcodebuild finds the right
            // products and test plan itself through the scheme, just more slowly.
            echo("\(yellow)⚠ Couldn't tell which .xctestrun to use; running from the scheme instead\(reset)")
            return xcodebuild("test-without-building", quiet: options.quiet, coverageFlag + extra)
        }
        echo("   Test run: \(basename(testRun))")
        echo("")
        return ["xcodebuild", "test-without-building"] + (options.quiet ? ["-quiet"] : [])
            + ["-xctestrun", testRun, "-destination", destination] + extra
    }

    /// Shows the summary and result line for an xcodebuild run, and returns which kind of run
    /// it was. `buildOnly` is for a `build-for-testing` run (see `ErrorSummary.kind`).
    @discardableResult
    private func reportTestStatus(_ status: Int32, logPath: String, buildOnly: Bool = false) -> ErrorSummary.Kind {
        // Read the raw log at most once: `kind` needs it only for a 65, and `show` only for
        // test failures, which are always a 65.
        lazy var log = ErrorSummary.readLog(logPath)
        let kind = ErrorSummary.kind(forTestStatus: status, buildOnly: buildOnly, log: log)
        ErrorSummary.show(logPath: logPath, kind: kind, log: kind == .testFailures ? log : nil)
        try? FileManager.default.removeItem(atPath: logPath)
        switch kind {
        case .warningsAndErrors:
            if options.quiet {
                echo("\(green)Tests passed\(reset)")
            }
        case .testFailures:
            echo("")
            echo("\(red)❌ Tests failed\(reset)")
        case .buildErrors:
            echo("")
            echo("\(red)❌ Build failed (exit code: \(status))\(reset)")
        }
        return kind
    }

    private func loadCoverage(_ xcresultPath: String) -> CoverageReport? {
        guard Shell.capture(["xcrun", "--find", "xccov"]).status == 0 else {
            echoError("\(red)✗ xccov command not found\(reset)")
            echoError("\(yellow)Make sure Xcode is installed (xccov requires full Xcode, not just Command Line Tools).\(reset)")
            return nil
        }
        let json = Shell.capture(["xcrun", "xccov", "view", "--report", "--json", xcresultPath]).output
        return try? JSONDecoder().decode(CoverageReport.self, from: Data(json.utf8))
    }

    /// Most recent .xcresult in /tmp, the current directory, or (as a fallback) DerivedData,
    /// optionally limited to bundles whose name contains `name`.
    func findMostRecentXcresult(matching name: String) -> String? {
        var best: (path: String, date: Date)?
        func consider(_ path: String) {
            if !name.isEmpty && !basename(path).contains(name) { return }
            let date = modificationDate(path) ?? .distantPast
            if best == nil || date > best!.date {
                best = (path, date)
            }
        }

        // /tmp first (where test coverage writes results), then the current directory
        xcresults(in: "/tmp").forEach(consider)
        xcresults(in: ".").forEach(consider)

        let derivedData = NSHomeDirectory() + "/Library/Developer/Xcode/DerivedData"
        if best == nil, let enumerator = FileManager.default.enumerator(atPath: derivedData) {
            var checked = 0
            while checked < 50, let relative = enumerator.nextObject() as? String {
                guard relative.hasSuffix(".xcresult") else { continue }
                let path = "\(derivedData)/\(relative)"
                guard isDirectory(path) else { continue }
                enumerator.skipDescendants()
                consider(path)
                checked += 1
            }
        }
        return best?.path
    }

    /// .xcresult bundles directly inside `directory`, sorted by path.
    private func xcresults(in directory: String) -> [String] {
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
        return entries
            .filter { $0.hasSuffix(".xcresult") }
            .map { "\(directory)/\($0)" }
            .filter(isDirectory)
            .sorted()
    }

    func purge() throws {
        let results = xcresults(in: "/tmp")

        if results.isEmpty {
            echo("\(green)✓ No .xcresult bundles found in /tmp\(reset)")
            return
        }

        echo(rule)
        echo("\(bold)🗑  PURGE .xcresult bundles from /tmp\(reset)")
        echo(rule)
        echo("")

        for result in results {
            let size = Shell.capture(["du", "-sh", result]).output.split(whereSeparator: \.isWhitespace).first ?? "?"
            echo("  \(yellow)→\(reset) \(basename(result))  \(cyan)(\(size))\(reset)")
        }

        echo("")
        echo("  Found \(bold)\(results.count)\(reset) bundle(s)")
        echo("")

        if !options.force {
            echo("\(yellow)Remove all of the above? [y/N]\(reset) ", terminator: "")
            let confirm = readChoice()
            if confirm != "y" && confirm != "Y" {
                echo("\(yellow)Cancelled.\(reset)")
                return
            }
        }

        var removed = 0
        for result in results {
            do {
                try FileManager.default.removeItem(atPath: result)
                removed += 1
            } catch {
                echo("\(red)✗ Failed to remove: \(result)\(reset)")
            }
        }

        echo("\(green)✅ Removed \(removed) bundle(s) from /tmp\(reset)")
        echo(rule)
    }
}
