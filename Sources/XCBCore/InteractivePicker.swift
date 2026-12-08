import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// Terminal settings to put back if a signal ends the process mid-prompt.
/// Set before the handlers are installed and only read by them.
nonisolated(unsafe) private var terminalToRestore = termios()

/// A type-to-filter list picker that redraws as you type.
///
/// Puts the terminal in raw mode and draws a prompt line with the matching items
/// below it. Only basic cursor movement is used (up N lines, clear to end of screen),
/// and rows are cut to the terminal width and limited in number, so the redraw stays
/// in place on any VT100-style terminal. Use `isAvailable` to fall back to line input
/// when stdin or stdout isn't a terminal.
struct InteractivePicker {
    let prompt: String
    /// Plain text for each item; matched against the query and shown after its number.
    let labels: [String]
    /// Item marked "(current)" and highlighted at the start.
    let current: Int?
    /// Multi-select: Tab marks items and Enter picks the marked ones.
    var multiple = false
    /// Items marked at the start (multi-select).
    var marked: Set<Int> = []

    /// Whether stdin and stdout are a terminal that can draw the picker.
    static var isAvailable: Bool {
        let term = ProcessInfo.processInfo.environment["TERM"] ?? ""
        return isatty(STDIN_FILENO) == 1 && isatty(STDOUT_FILENO) == 1 && !term.isEmpty && term != "dumb"
    }

    /// Thrown by `run()` when the terminal can't be switched to raw mode; use line input instead.
    struct TerminalUnavailable: Error {}

    /// Index of the picked item, or nil if cancelled with Esc or Ctrl+D.
    /// Ctrl+C restores the terminal and throws `ExitCode(130)`.
    func run() throws -> Int? {
        try pick()?.first
    }

    /// Multi-select: indices of the marked items in list order, or just the highlighted
    /// one if none are marked. Nil if cancelled.
    func runMultiple() throws -> [Int]? {
        var picker = self
        picker.multiple = true
        return try picker.pick()
    }

    private func pick() throws -> [Int]? {
        var original = termios()
        guard tcgetattr(STDIN_FILENO, &original) == 0 else { throw TerminalUnavailable() }
        terminalToRestore = original
        var raw = original
        // No line buffering, echo, or signal keys: we handle Ctrl+C ourselves so the
        // terminal is always restored. Output processing stays on, so "\n" is CR+LF.
        raw.c_lflag &= ~tcflag_t(ICANON | ECHO | ISIG | IEXTEN)
        raw.c_iflag &= ~tcflag_t(IXON | ICRNL)
        withUnsafeMutableBytes(of: &raw.c_cc) { cc in
            cc[Int(VMIN)] = 1
            cc[Int(VTIME)] = 0
        }
        let restoreOnSignal: @convention(c) (Int32) -> Void = { signal in
            tcsetattr(STDIN_FILENO, TCSANOW, &terminalToRestore)
            _exit(128 + signal)
        }
        // Typed Ctrl+C arrives as a key (ISIG is off); these cover signals sent from outside
        let signals = [SIGTERM, SIGHUP, SIGINT, SIGQUIT]
        guard tcsetattr(STDIN_FILENO, TCSAFLUSH, &raw) == 0 else { throw TerminalUnavailable() }
        let previousHandlers = signals.map { signal($0, restoreOnSignal) }
        defer {
            tcsetattr(STDIN_FILENO, TCSAFLUSH, &original)
            for (sig, handler) in zip(signals, previousHandlers) { signal(sig, handler) }
        }

        var state = State(labels: labels, current: current, marked: marked)
        while true {
            draw(&state)
            switch readKey() {
            case .text(let text):
                state.query += text
            case .backspace:
                if !state.query.isEmpty { state.query.removeLast() }
            case .deleteWord:
                state.query = String(state.query.trimmingTrailingWhitespace().dropLastWord())
            case .clear:
                state.query = ""
            case .up:
                state.move(by: -1)
            case .down:
                state.move(by: 1)
            case .toggle:
                guard multiple else { continue }
                state.toggleHighlighted()
            case .enter:
                let picked = multiple ? state.picked : state.highlighted.map { [$0] } ?? []
                guard !picked.isEmpty else { continue }
                write("\r\u{1B}[J\(cyan)\(prompt):\(reset) \(picked.map { labels[$0] }.joined(separator: ", "))\n")
                return picked
            case .cancel, .endOfInput:
                write("\r\u{1B}[J\n")
                return nil
            case .interrupt:
                write("\r\u{1B}[J\n")
                throw ExitCode(130)
            case .ignored:
                continue
            }
        }
    }

    // MARK: - State

    struct State {
        let labels: [String]
        let current: Int?
        /// Items marked for a multi-select.
        private(set) var marked: Set<Int>
        var query = "" {
            didSet {
                matches = PickerMatch.matches(query, in: labels)
                // Back to the full list: highlight the current item again, as at the start
                position = query.isEmpty ? startPosition : 0
                top = 0
            }
        }
        private(set) var matches: [Int]
        /// Position of the highlighted item within `matches`.
        private(set) var position = 0
        /// Position of the first shown item when the matches don't all fit.
        var top = 0

        init(labels: [String], current: Int?, marked: Set<Int> = []) {
            self.labels = labels
            self.current = current
            self.marked = marked
            matches = Array(labels.indices)
            position = current.flatMap { matches.firstIndex(of: $0) } ?? 0
        }

        private var startPosition: Int {
            current.flatMap { matches.firstIndex(of: $0) } ?? 0
        }

        var highlighted: Int? { matches.isEmpty ? nil : matches[position] }

        mutating func move(by delta: Int) {
            guard !matches.isEmpty else { return }
            position = min(max(position + delta, 0), matches.count - 1)
        }

        /// Marks or unmarks the highlighted item, then moves down, so Tab can mark a run of items.
        mutating func toggleHighlighted() {
            guard let index = highlighted else { return }
            if marked.contains(index) {
                marked.remove(index)
            } else {
                marked.insert(index)
            }
            move(by: 1)
        }

        /// What Enter picks in a multi-select: the marked items in list order, or the
        /// highlighted one when none are marked.
        var picked: [Int] {
            marked.isEmpty ? highlighted.map { [$0] } ?? [] : marked.sorted()
        }
    }

    // MARK: - Drawing

    /// Redraws the prompt line and the rows below it, leaving the cursor after the query.
    /// The cursor is always on the prompt line between frames, so clearing to the end of
    /// the screen from there erases the previous frame even if it scrolled the screen.
    private func draw(_ state: inout State) {
        let (columns, lines) = terminalSize()
        let width = max(columns - 1, 10)  // stay off the last column so nothing wraps

        // Prompt line, showing the end of the query if it's too long
        let label = "\(prompt): "
        let room = max(width - label.count, 1)
        let shownQuery = state.query.count > room ? "…" + state.query.suffix(room - 1) : state.query
        var out = "\r\u{1B}[J\(cyan)\(label)\(reset)\(shownQuery)"

        var rows: [String] = []
        let maxItems = max(1, min(10, lines - 2))
        if state.matches.isEmpty {
            rows.append("  \(yellow)No matches\(reset)")
        } else {
            let showsAll = state.matches.count <= maxItems
            let visible = showsAll ? state.matches.count : max(maxItems - 1, 1)
            // Scroll only as far as needed to keep the highlighted item in view
            if state.position < state.top { state.top = state.position }
            if state.position >= state.top + visible { state.top = state.position - visible + 1 }
            state.top = min(max(state.top, 0), state.matches.count - visible)
            for position in state.top..<(state.top + visible) {
                let index = state.matches[position]
                let note = index == current ? " (current)" : ""
                let box = multiple ? (state.marked.contains(index) ? "[x] " : "[ ] ") : ""
                let text = truncate("\(box)\(index + 1)) \(labels[index])\(note)", to: width - 2)
                if position == state.position {
                    rows.append("\(cyan)\(bold)❯ \(text)\(reset)")
                } else if index == current {
                    rows.append("  \(green)\(text)\(reset)")
                } else {
                    rows.append("  \(text)")
                }
            }
            if !showsAll {
                let hidden = state.matches.count - visible
                rows.append("\(dim)\(truncate("  … \(hidden) more, type to narrow", to: width))\(reset)")
            }
        }
        let keys = multiple
            ? "  ↑/↓ move · Tab mark · Enter pick marked · Esc cancel"
            : "  ↑/↓ move · Enter select · Esc cancel"
        rows.append("\(dim)\(truncate(keys, to: width))\(reset)")

        for row in rows { out += "\n" + row }
        out += "\u{1B}[\(rows.count)A\r\u{1B}[\(label.count + shownQuery.count)C"
        write(out)
    }

    private func truncate(_ text: String, to width: Int) -> String {
        guard text.count > width, width > 1 else { return text }
        return text.prefix(width - 1) + "…"
    }

    private func terminalSize() -> (columns: Int, lines: Int) {
        var size = winsize()
        guard ioctl(STDOUT_FILENO, TIOCGWINSZ, &size) == 0, size.ws_col > 0 else { return (80, 24) }
        return (Int(size.ws_col), Int(size.ws_row))
    }

    private func write(_ text: String) {
        FileHandle.standardOutput.write(Data(text.utf8))
    }

    // MARK: - Input

    enum Key: Equatable {
        case text(String)
        case backspace, deleteWord, clear
        case up, down, enter, toggle
        case cancel, interrupt, endOfInput
        case ignored
    }

    private func readKey() -> Key {
        guard let byte = readByte() else { return .endOfInput }
        switch byte {
        case 0x03: return .interrupt                  // Ctrl+C
        case 0x04: return .endOfInput                 // Ctrl+D
        case 0x0D, 0x0A: return .enter
        case 0x09: return .toggle                     // Tab
        case 0x7F, 0x08: return .backspace
        case 0x15: return .clear                      // Ctrl+U
        case 0x17: return .deleteWord                 // Ctrl+W
        case 0x10: return .up                         // Ctrl+P
        case 0x0E: return .down                       // Ctrl+N
        case 0x1B: return readEscapeSequence()
        case 0x20...0x7E: return .text(String(UnicodeScalar(byte)))
        case 0xC0...0xFF: return readUTF8(lead: byte)
        default: return .ignored
        }
    }

    /// How long to wait for the rest of a key sequence. Long enough for SSH and tmux,
    /// short enough that a lone Esc still feels immediate.
    private let escapeTimeout: Int32 = 150

    /// A lone Esc cancels; arrow keys arrive as Esc [ A (or Esc O A) in quick succession.
    private func readEscapeSequence() -> Key {
        guard let next = readByte(timeoutMilliseconds: escapeTimeout) else { return .cancel }
        guard next == UInt8(ascii: "[") || next == UInt8(ascii: "O") else { return .ignored }
        var final = readByte(timeoutMilliseconds: escapeTimeout)
        // Skip parameters of longer sequences like Esc [ 3 ~ (Delete) or Esc [ 1 ; 5 A
        while let byte = final, (0x30...0x3F).contains(byte) {
            final = readByte(timeoutMilliseconds: escapeTimeout)
        }
        switch final {
        case UInt8(ascii: "A"): return .up
        case UInt8(ascii: "B"): return .down
        default: return .ignored
        }
    }

    private func readUTF8(lead: UInt8) -> Key {
        let length = lead >= 0xF0 ? 4 : lead >= 0xE0 ? 3 : 2
        var bytes = [lead]
        for _ in 1..<length {
            guard let byte = readByte(timeoutMilliseconds: escapeTimeout) else { break }
            bytes.append(byte)
        }
        return .text(String(decoding: bytes, as: UTF8.self))
    }

    private func readByte(timeoutMilliseconds: Int32? = nil) -> UInt8? {
        if let timeoutMilliseconds {
            var descriptor = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
            guard poll(&descriptor, 1, timeoutMilliseconds) > 0 else { return nil }
        }
        var byte: UInt8 = 0
        while true {
            let count = read(STDIN_FILENO, &byte, 1)
            if count == 1 { return byte }
            if count < 0 && errno == EINTR { continue }
            return nil
        }
    }
}

private extension String {
    func trimmingTrailingWhitespace() -> Substring {
        self[..<(lastIndex(where: { !$0.isWhitespace }).map(index(after:)) ?? startIndex)]
    }
}

private extension Substring {
    func dropLastWord() -> Substring {
        self[..<(lastIndex(where: \.isWhitespace).map(index(after:)) ?? startIndex)]
    }
}
