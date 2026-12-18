import Foundation

/// The command `Shell.runPassingInterrupt` sends SIGINT to. A global, since the signal
/// handler is a C function and can't capture anything.
nonisolated(unsafe) private var interruptTarget: pid_t = 0

/// Runs external commands. Commands are resolved on PATH via /usr/bin/env.
enum Shell {
    /// Locate an executable on PATH (equivalent of `command -v`).
    static func which(_ name: String) -> String? {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        for dir in path.split(separator: ":") {
            let candidate = "\(dir)/\(name)"
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    private static func process(_ args: [String]) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = args
        return process
    }

    /// Run with stdout/stderr passed through to the terminal.
    @discardableResult
    static func run(_ args: [String], discardStderr: Bool = false) -> Int32 {
        let p = process(args)
        if discardStderr {
            p.standardError = FileHandle.nullDevice
        }
        do {
            try p.run()
        } catch {
            return 127
        }
        p.waitUntilExit()
        return p.terminationStatus
    }

    /// Like `run`, but Ctrl+C is passed to the command instead of stopping xcb, so a command
    /// that stops cleanly on SIGINT (like `xctrace record`) can finish and xcb carries on.
    /// `Process` starts the command in its own process group, so the terminal's SIGINT
    /// only reaches xcb, which sends it on. SIGTERM and SIGHUP (the terminal closing) are
    /// sent on as SIGINT too, so the command isn't left running without xcb.
    @discardableResult
    static func runPassingInterrupt(_ args: [String]) -> Int32 {
        let p = process(args)
        let signals = [SIGINT, SIGTERM, SIGHUP]
        for number in signals {
            signal(number) { _ in
                if interruptTarget > 0 { kill(interruptTarget, SIGINT) }
            }
        }
        defer {
            signals.forEach { signal($0, SIG_DFL) }
            interruptTarget = 0
        }
        do {
            try p.run()
        } catch {
            return 127
        }
        interruptTarget = p.processIdentifier
        p.waitUntilExit()
        return p.terminationStatus
    }

    /// Run and capture stdout (plus stderr when `mergeStderr`; otherwise stderr is discarded).
    /// `stdinPath` feeds a file to stdin; otherwise stdin is empty.
    @discardableResult
    static func capture(_ args: [String], stdinPath: String? = nil, mergeStderr: Bool = false) -> (status: Int32, output: String) {
        let p = process(args)
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = mergeStderr ? pipe : FileHandle.nullDevice
        if let stdinPath, let input = FileHandle(forReadingAtPath: stdinPath) {
            p.standardInput = input
        } else {
            p.standardInput = FileHandle.nullDevice
        }
        do {
            try p.run()
        } catch {
            return (127, "")
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    /// Replace this process with `args` (like bash `exec`), so Ctrl+C and the exit
    /// status go straight to the command. Only returns, by throwing, if exec fails.
    static func exec(_ args: [String]) throws -> Never {
        let argv = (["/usr/bin/env"] + args).map { strdup($0) } + [nil]
        execv("/usr/bin/env", argv)
        echoError("\(red)Error: could not run \(args.first ?? "")\(reset)")
        throw ExitCode(127)
    }

    /// Start a process in the background with output discarded; don't wait for it.
    static func spawnDetached(_ args: [String]) {
        let p = process(args)
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
    }

    /// Equivalent of `<args> 2>&1 | tee <logPath> | <filter>`.
    /// Returns the exit status of `args` (not the filter).
    static func runTee(_ args: [String], logPath: String, filter: [String]) throws -> Int32 {
        guard FileManager.default.createFile(atPath: logPath, contents: nil),
              let log = FileHandle(forWritingAtPath: logPath) else {
            echoError("\(red)Error: could not create build log at \(logPath)\(reset)")
            throw ExitCode(1)
        }

        let source = process(args)
        let sourcePipe = Pipe()
        source.standardOutput = sourcePipe
        source.standardError = sourcePipe

        let sink = process(filter)
        let sinkPipe = Pipe()
        sink.standardInput = sinkPipe

        try sink.run()
        try source.run()
        // Drop our copies of the child-side ends so EOF arrives when the children exit
        try? sourcePipe.fileHandleForWriting.close()
        try? sinkPipe.fileHandleForReading.close()

        let reader = sourcePipe.fileHandleForReading
        let writer = sinkPipe.fileHandleForWriting
        var sinkOpen = true
        while true {
            let chunk = reader.availableData
            if chunk.isEmpty { break }
            try? log.write(contentsOf: chunk)
            if sinkOpen {
                do {
                    try writer.write(contentsOf: chunk)
                } catch {
                    sinkOpen = false
                }
            }
        }
        try? writer.close()
        try? log.close()
        source.waitUntilExit()
        sink.waitUntilExit()
        return source.terminationStatus
    }
}
