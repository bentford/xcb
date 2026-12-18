import Foundation

/// `trace` and `trace report`: profile the app on the simulator with Time Profiler, then
/// summarize the recording into a short report that a person or an agent can read.
extension App {
    /// Where `trace` saves recordings, so `trace report` can find the latest.
    static let traceDirectory = "/tmp/xcb-traces"
    static let traceTemplate = "Time Profiler"

    func trace() throws {
        if options.destinationType.isEmpty {
            options.destinationType = "simulator"
        }
        switch options.destinationType {
        case "simulator":
            break
        case "device":
            echo("\(red)Error: trace only supports simulators for now\(reset)")
            echo("\(yellow)Tip: Run 'xcb select simulator' or pass -d simulator --simulator-id <uuid>\(reset)")
            throw ExitCode(1)
        default:
            echo("\(red)Error: Unknown destination type '\(options.destinationType)'\(reset)")
            echo("\(yellow)Tip: Use 'simulator' or 'device'\(reset)")
            throw ExitCode(1)
        }
        if options.scheme.isEmpty {
            echo("\(red)Error: Scheme is required\(reset)")
            echo("\(yellow)Tip: Run 'xcb select scheme' or pass -s <scheme>\(reset)")
            throw ExitCode(1)
        }
        try validateDestination()

        let simulatorID = options.simulatorID
        let tracePath = "\(Self.traceDirectory)/\(Self.traceFileStem(options.scheme))-\(timestamp()).trace"
        func record(_ target: [String]) -> [String] {
            var args = ["xcrun", "xctrace", "record", "--template", Self.traceTemplate, "--device", simulatorID]
            if !options.traceDuration.isEmpty {
                args += ["--time-limit", options.traceDuration]
            }
            return args + ["--no-prompt", "--output", tracePath] + target
        }

        if options.dryRun {
            var lines = ["--template '\(Self.traceTemplate)'", "--device \"\(simulatorID)\""]
            if !options.traceDuration.isEmpty {
                lines.append("--time-limit \(options.traceDuration)")
            }
            lines += ["--no-prompt", "--output \"\(tracePath)\"", options.fromLaunch ? "--launch -- <app-path>" : "--attach <app-name>"]
            showCommand("xcrun xctrace record", lines)
            return
        }

        try withStdoutOnStderr(options.json) {
            guard let app = resolveBuiltApp(), isDirectory(app.path) else {
                echo("\(red)Error: Could not find the built app. Have you built it yet?\(reset)")
                echo("\(yellow)Tip: Run 'xcb build run' first\(reset)")
                throw ExitCode(1)
            }
            let executable = executableName(ofApp: app.path)

            let booted = Parsers.simulatorIsBooted(simulatorID, inSimctl: Shell.capture(["xcrun", "simctl", "list", "devices"]).output)
            if !booted && !options.fromLaunch {
                echo("\(red)Error: Simulator is not booted\(reset)")
                echo("\(yellow)Tip: Run 'xcb run' to boot it and launch the app, or pass --from-launch\(reset)")
                throw ExitCode(1)
            }

            echo("⏱️  Profiling \(executable) with \(Self.traceTemplate)")
            showDestination()
            echo("   Mode: \(options.fromLaunch ? "launching the app" : "attaching to the running app")")
            echo("   Duration: \(options.traceDuration.or("until you press Ctrl+C"))")
            echo("   Trace: \(tracePath)")
            echo("")

            if !booted {
                echo("📱 Booting simulator...")
                Shell.run(["xcrun", "simctl", "boot", simulatorID], discardStderr: true)
                Shell.run(SimulatorApp.openArguments())
                Shell.run(["xcrun", "simctl", "bootstatus", simulatorID, "-b"], discardStderr: true)
            }

            try FileManager.default.createDirectory(atPath: Self.traceDirectory, withIntermediateDirectories: true)

            // On Ctrl+C, xctrace stops and saves the trace, and xcb goes on to the report
            let status = Shell.runPassingInterrupt(record(options.fromLaunch ? ["--launch", "--", app.path] : ["--attach", executable]))
            echo("")

            // xctrace exits 0 when it records, even after warnings. When the recording fails
            // (status 2), such as when another recording holds the profiler, it still saves a
            // trace, but not when it can't find the app. A failed or killed recording's trace
            // can't be read, so remove it, or `trace report` would pick it as the latest.
            let saved = FileManager.default.fileExists(atPath: tracePath)
            if status != 0 {
                try? FileManager.default.removeItem(atPath: tracePath)
            }
            if status == 128 + SIGKILL {
                echo("\(red)Error: Stopped the recording without saving it\(reset)")
                playSound(1)
                throw ExitCode(status)
            }
            guard status == 0, saved else {
                echo("\(red)Error: The recording failed (xctrace exit status \(status))\(reset)")
                if !options.fromLaunch && !saved {
                    echo("\(yellow)Tip: Is \(executable) running? Run 'xcb run' first, or pass --from-launch\(reset)")
                } else {
                    echo("\(yellow)Tip: Only one recording can run at a time. Close Instruments, or stop other xctrace recordings ('pgrep -l xctrace' lists them)\(reset)")
                }
                playSound(1)
                throw ExitCode(status == 0 ? 1 : status)
            }
        }
        try report(tracePath)
        playSound(0)
    }

    func traceReport() throws {
        var path = options.tracePath
        if path.isEmpty {
            guard let latest = latestTrace() else {
                echoError("\(red)Error: No traces found in \(Self.traceDirectory)\(options.scheme.isEmpty ? "" : " for \(options.scheme)")\(reset)")
                echoError("\(yellow)Tip: Run 'xcb trace' first, or pass the path to a .trace\(reset)")
                throw ExitCode(1)
            }
            path = latest
        }
        guard isDirectory(path) else {
            echoError("\(red)Error: No trace at \(path)\(reset)")
            throw ExitCode(1)
        }
        if options.dryRun {
            showCommand("xcrun xctrace export", ["--input \"\(path)\"", "--toc"])
            showCommand("xcrun xctrace export", ["--input \"\(path)\"", "--xpath '\(Self.timeProfileXPath(run: 1))'"])
            return
        }
        try report(path)
    }

    /// Exports the trace's Time Profiler samples and prints the summary: JSON on stdout
    /// with `--json`, else text.
    private func report(_ path: String) throws {
        let summary: TimeProfile.Summary
        let info: TimeProfile.TraceInfo
        (summary, info) = try withStdoutOnStderr(options.json) {
            echo("\(blue)📊 Reading the trace...\(reset)")
            guard let toc = exportTrace(path, ["--toc"]), let info = TimeProfile.parseTOC(toc) else {
                echo("\(red)Error: Could not read \(path)\(reset)")
                throw ExitCode(1)
            }
            guard info.template == Self.traceTemplate else {
                echo("\(red)Error: \(basename(path)) was recorded with \(info.template.or("an unknown template")), not \(Self.traceTemplate)\(reset)")
                throw ExitCode(1)
            }
            guard let data = exportTrace(path, ["--xpath", Self.timeProfileXPath(run: info.run)]),
                  let profile = TimeProfile.parse(data) else {
                echo("\(red)Error: Could not read the Time Profiler samples from \(path)\(reset)")
                throw ExitCode(1)
            }
            echo("")
            return (TimeProfile.summarize(profile, includeSystem: options.includeSystem, top: options.top ?? 20), info)
        }

        if options.json {
            echo(try TimeProfile.json(summary, info: info, tracePath: path, includeSystem: options.includeSystem))
        } else {
            let terminal = isatty(STDOUT_FILENO) == 1
            echo(TimeProfile.format(summary, info: info, tracePath: path, includeSystem: options.includeSystem,
                                    heading: { terminal ? "\(bold)\($0)\(reset)" : $0 }))
        }
    }

    static func timeProfileXPath(run: Int) -> String {
        "/trace-toc/run[@number=\"\(run)\"]/data/table[@schema=\"time-profile\"]"
    }

    /// `xctrace export` output, or nil if it fails. Written to a file first, since a
    /// recording's samples can run to many megabytes.
    private func exportTrace(_ path: String, _ arguments: [String]) -> Data? {
        let output = NSTemporaryDirectory() + "xcb-trace-export-\(ProcessInfo.processInfo.processIdentifier).xml"
        defer { try? FileManager.default.removeItem(atPath: output) }
        let result = Shell.capture(["xcrun", "xctrace", "export", "--quiet", "--input", path, "--output", output] + arguments,
                                   mergeStderr: true)
        guard result.status == 0, let data = FileManager.default.contents(atPath: output) else {
            if !result.output.isEmpty { echo("\(dim)\(result.output.trimmingCharacters(in: .whitespacesAndNewlines))\(reset)") }
            return nil
        }
        return data
    }

    /// The most recent trace in `traceDirectory`, for the scheme when one is set.
    func latestTrace() -> String? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: Self.traceDirectory)) ?? []
        return names
            .filter { Self.isTrace($0, forScheme: options.scheme) }
            .map { "\(Self.traceDirectory)/\($0)" }
            .max { (modificationDate($0) ?? .distantPast) < (modificationDate($1) ?? .distantPast) }
    }

    /// The scheme as it appears in trace file names, since `/` can't be in a file name.
    static func traceFileStem(_ scheme: String) -> String {
        scheme.replacingOccurrences(of: "/", with: "-")
    }

    /// Whether `name` is a trace `trace` saved for `scheme`: `<scheme>-YYYYMMDD_HHMMSS.trace`,
    /// so scheme `App` doesn't match `App-Widgets-….trace`. Any trace when `scheme` is empty.
    static func isTrace(_ name: String, forScheme scheme: String) -> Bool {
        guard name.hasSuffix(".trace") else { return false }
        if scheme.isEmpty { return true }
        let prefix = "\(traceFileStem(scheme))-"
        guard name.hasPrefix(prefix) else { return false }
        let stamp = name.dropFirst(prefix.count).dropLast(".trace".count)
        return stamp.count == 15 && stamp.enumerated().allSatisfy { $0 == 8 ? $1 == "_" : $1.isASCIIDigit }
    }

    /// The process name xctrace attaches to: the app's CFBundleExecutable.
    private func executableName(ofApp path: String) -> String {
        if let data = FileManager.default.contents(atPath: "\(path)/Info.plist"),
           let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
           let name = plist["CFBundleExecutable"] as? String {
            return name
        }
        return basename(path).replacingOccurrences(of: ".app", with: "")
    }

    /// Runs `body` with stdout pointed at stderr when `active`, so `--json` leaves stdout
    /// holding only the JSON, even with progress lines and xctrace's own output.
    private func withStdoutOnStderr<T>(_ active: Bool, _ body: () throws -> T) throws -> T {
        guard active else { return try body() }
        let saved = dup(STDOUT_FILENO)
        dup2(STDERR_FILENO, STDOUT_FILENO)
        defer {
            dup2(saved, STDOUT_FILENO)
            close(saved)
        }
        return try body()
    }
}
