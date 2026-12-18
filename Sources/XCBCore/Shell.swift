import Foundation

// State for `Shell.runPassingInterrupt`'s signal handler. Globals, since the handler is
// a C function and can't capture anything.

/// The command to pass signals to, once it has started.
nonisolated(unsafe) private var interruptTarget: pid_t = 0
/// How many signals have arrived while the command runs.
nonisolated(unsafe) private var interruptCount: Int32 = 0
/// A signal arrived before the command had started, so it still needs sending.
nonisolated(unsafe) private var interruptPending = false

/// Sends the command SIGINT for the first signal and SIGKILL for any after it, so a
/// command that doesn't stop on SIGINT can still be stopped. Only async-signal-safe calls.
private func passInterrupt(_ target: pid_t) {
    if interruptCount > 1 {
        kill(target, SIGKILL)
    } else {
        kill(target, SIGINT)
        let message: StaticString = "\nStopping... press Ctrl+C again to force it to stop\n"
        write(STDERR_FILENO, message.utf8Start, message.utf8CodeUnitCount)
    }
}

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
    /// passed on too, so the command isn't left running without xcb. A second signal kills
    /// the command, in case it doesn't stop on the first. Returns the command's exit status,
    /// or 128 + the signal if a signal ended it, as shells do.
    @discardableResult
    static func runPassingInterrupt(_ args: [String]) -> Int32 {
        let p = process(args)
        (interruptTarget, interruptCount, interruptPending) = (0, 0, false)
        let signals = [SIGINT, SIGTERM, SIGHUP]
        for number in signals {
            signal(number) { _ in
                interruptCount += 1
                let target = interruptTarget
                if target > 0 {
                    passInterrupt(target)
                } else {
                    interruptPending = true
                }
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
        // From here the handler passes signals on itself; send any that came while starting
        interruptTarget = p.processIdentifier
        if interruptPending {
            passInterrupt(p.processIdentifier)
        }
        p.waitUntilExit()
        return p.terminationReason == .uncaughtSignal ? 128 + p.terminationStatus : p.terminationStatus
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
