import Foundation

/// Reads a Time Profiler recording, as exported by `xctrace export`, and summarizes it
/// into a short report: the heaviest functions, a trimmed call tree, and the stretches
/// when the main thread was busy.
///
/// The export is XML with one `<row>` per sample. A value seen before is written as
/// `<frame ref="11"/>` instead of in full, so the parser remembers each `id` it reads.
enum TimeProfile {
    struct Frame: Hashable {
        let name: String
        let binary: String
        /// From the app's own bundle (the app and its embedded frameworks),
        /// not the OS or the simulator runtime.
        let isApp: Bool
    }

    struct Sample {
        /// Nanoseconds since the recording started.
        let time: Int64
        let thread: String
        /// Nanoseconds of CPU time this sample stands for (usually 1 ms).
        let weight: Int64
        /// Indexes into `Profile.frames`, the running function first.
        let stack: [Int]
    }

    struct Profile {
        var frames: [Frame] = []
        var samples: [Sample] = []
    }

    /// What the trace's table of contents (`xctrace export --toc`) says about the recording.
    struct TraceInfo: Equatable {
        var device = ""
        var platform = ""
        var osVersion = ""
        var process = ""
        var template = ""
        var duration: Double?
        var endReason = ""
        /// The last run's number, for the `--xpath` of the export.
        var run = 1
    }

    // MARK: - Reading

    /// Parses the `time-profile` table export. Nil if it isn't XML.
    static func parse(_ data: Data) -> Profile? {
        let delegate = ProfileReader()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else { return nil }
        return delegate.profile
    }

    /// Parses `xctrace export --toc` output. Nil if it isn't XML.
    static func parseTOC(_ data: Data) -> TraceInfo? {
        let delegate = TOCReader()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else { return nil }
        return delegate.info
    }

    /// Whether a binary at `path` is part of the app: inside an `.app` bundle, but not one of
    /// the OS's own apps or the simulator runtime's.
    static func isAppBinary(_ path: String) -> Bool {
        path.contains(".app/") && !path.contains("/RuntimeRoot/") && !path.hasPrefix("/System/")
            && !path.hasPrefix("/Applications/") && !path.hasPrefix("/Developer/")
    }

    /// `Main Thread (0x9671979) (Sourdough, pid: 58946)` → `Main Thread (0x9671979)`.
    static func threadLabel(_ fmt: String) -> String {
        guard fmt.hasSuffix(")"), let open = fmt.range(of: " (", options: .backwards),
              fmt[open.upperBound...].contains("pid:") else { return fmt }
        return String(fmt[..<open.lowerBound])
    }
}

/// Builds a `Profile` from the `time-profile` table export.
private final class ProfileReader: NSObject, XMLParserDelegate {
    var profile = TimeProfile.Profile()

    // Values by id, so later `ref`s can find them
    private var threads: [String: String] = [:]
    private var weights: [String: Int64] = [:]
    private var times: [String: Int64] = [:]
    private var binaries: [String: (name: String, path: String)] = [:]
    private var frameIndexes: [String: Int] = [:]
    private var backtraces: [String: [Int]] = [:]
    private var frameLookup: [TimeProfile.Frame: Int] = [:]

    // The row being read
    private var depth = 0
    private var rowDepth: Int?
    private var time: Int64 = 0
    private var thread = ""
    private var weight: Int64 = 1_000_000
    private var stack: [Int]?
    /// Backtrace elements being read: the id to save each under, where its frames start in
    /// `stack`, and its depth. Usually one, but a backtrace can hold another.
    private var openBacktraces: [(id: String?, start: Int, depth: Int)] = []

    // A frame being read: its id, name and binary
    private var frame: (id: String, name: String, binary: (name: String, path: String)?)?

    // Text of a <sample-time> or <weight> being read, and its id
    private var text: String?
    private var textID: String?

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        depth += 1
        let id = attributes["id"], ref = attributes["ref"]

        if name == "row" {
            rowDepth = depth
            (time, thread, weight, stack, openBacktraces) = (0, "", 1_000_000, nil, [])
            return
        }
        guard let rowDepth else { return }
        let isColumn = depth == rowDepth + 1

        switch name {
        case "sample-time" where isColumn:
            if let ref { time = times[ref] ?? 0 } else { (text, textID) = ("", id) }
        case "weight" where isColumn:
            if let ref { weight = weights[ref] ?? weight } else { (text, textID) = ("", id) }
        case "thread" where isColumn:
            if let ref {
                thread = threads[ref] ?? ""
            } else {
                thread = TimeProfile.threadLabel(attributes["fmt"] ?? "")
                if let id { threads[id] = thread }
            }
        case "tagged-backtrace", "backtrace":
            // The row's backtrace, or one inside it
            if isColumn { stack = [] } else if stack == nil { break }
            if let ref {
                stack? += backtraces[ref] ?? []
            } else {
                openBacktraces.append((id, stack?.count ?? 0, depth))
            }
        case "frame":
            guard stack != nil else { break }
            if let ref {
                if let index = frameIndexes[ref] { stack?.append(index) }
            } else {
                let label = attributes["name"] ?? attributes["addr"] ?? "?"
                frame = (id ?? "", label, nil)
            }
        case "binary":
            guard frame != nil else { break }
            if let ref {
                frame?.binary = binaries[ref]
            } else {
                let binary = (name: attributes["name"] ?? "?", path: attributes["path"] ?? "")
                if let id { binaries[id] = binary }
                frame?.binary = binary
            }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text? += string
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        defer { depth -= 1 }
        switch name {
        case "sample-time", "weight":
            guard let value = text.flatMap({ Int64($0.trimmingCharacters(in: .whitespacesAndNewlines)) }) else { break }
            if name == "weight" {
                weight = value
                if let textID { weights[textID] = value }
            } else {
                time = value
                if let textID { times[textID] = value }
            }
            (text, textID) = (nil, nil)
        case "frame":
            guard let current = frame else { break }
            let binary = current.binary ?? (name: "?", path: "")
            let value = TimeProfile.Frame(name: current.name, binary: binary.name,
                                          isApp: TimeProfile.isAppBinary(binary.path))
            let index = frameLookup[value] ?? {
                profile.frames.append(value)
                frameLookup[value] = profile.frames.count - 1
                return profile.frames.count - 1
            }()
            if !current.id.isEmpty { frameIndexes[current.id] = index }
            stack?.append(index)
            frame = nil
        case "tagged-backtrace", "backtrace":
            guard let open = openBacktraces.last, open.depth == depth else { break }
            openBacktraces.removeLast()
            if let id = open.id, let stack { backtraces[id] = Array(stack[open.start...]) }
        case "row":
            if let stack, !stack.isEmpty {
                profile.samples.append(.init(time: time, thread: thread, weight: weight, stack: stack))
            }
            rowDepth = nil
        default:
            break
        }
    }
}

/// Reads the recording's details from `xctrace export --toc`.
private final class TOCReader: NSObject, XMLParserDelegate {
    var info = TimeProfile.TraceInfo()
    private var text: String?
    private var inTarget = false

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        switch name {
        case "run":
            info.run = Int(attributes["number"] ?? "") ?? info.run
        case "target":
            inTarget = true
        case "device" where inTarget:
            info.device = attributes["name"] ?? ""
            info.platform = attributes["platform"] ?? ""
            info.osVersion = attributes["os-version"] ?? ""
        case "process" where inTarget:
            info.process = attributes["name"] ?? ""
        case "template-name", "duration", "end-reason":
            text = ""
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text? += string
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch name {
        case "target": inTarget = false
        case "template-name": info.template = value
        case "duration": info.duration = Double(value)
        case "end-reason": info.endReason = value
        default: break
        }
        if ["template-name", "duration", "end-reason"].contains(name) { text = nil }
    }
}

// MARK: - Summary

extension TimeProfile {
    /// What the report shows. Weights are nanoseconds of CPU time.
    struct Summary {
        struct Entry: Equatable {
            let name: String
            let binary: String
            let weight: Int64
        }

        final class Node {
            let name: String
            let binary: String
            var weight: Int64 = 0
            var children: [Node] = []

            init(name: String, binary: String) {
                self.name = name
                self.binary = binary
            }

            func child(_ name: String, _ binary: String) -> Node {
                if let found = children.first(where: { $0.name == name && $0.binary == binary }) { return found }
                let node = Node(name: name, binary: binary)
                children.append(node)
                return node
            }
        }

        /// A stretch when the main thread was running without a break.
        struct BusyPeriod: Equatable {
            let start: Int64
            let duration: Int64
        }

        var totalWeight: Int64 = 0
        var sampleCount = 0
        var threads: [Entry] = []
        var selfTime: [Entry] = []
        var totalTime: [Entry] = []
        /// One root per thread.
        var tree: [Node] = []
        var busy: [BusyPeriod] = []
    }

    /// Branches with less than this share of all samples are left out of the call tree.
    static let treeThreshold = 0.01
    /// How deep the call tree goes.
    static let treeDepth = 40
    /// The main thread counts as busy when it runs for at least this long (Instruments'
    /// threshold for a hang)...
    static let busyThreshold: Int64 = 250_000_000
    /// ...with no gap between samples longer than this.
    static let busyGap: Int64 = 10_000_000

    /// Summarizes `profile`. Without `includeSystem`, only the app's own functions are shown:
    /// time in system code counts toward the app function that called it, and samples with
    /// no app function at all count as system code in the binary that was running.
    static func summarize(_ profile: Profile, includeSystem: Bool, top: Int) -> Summary {
        var summary = Summary()
        var threadWeights: [String: Int64] = [:]
        var selfWeights: [Frame: Int64] = [:]
        var totalWeights: [Frame: Int64] = [:]
        var roots: [String: Summary.Node] = [:]
        var threadOrder: [String] = []

        for sample in profile.samples {
            summary.totalWeight += sample.weight
            summary.sampleCount += 1
            threadWeights[sample.thread, default: 0] += sample.weight

            var stack = sample.stack.map { profile.frames[$0] }
            if !includeSystem {
                let app = stack.filter(\.isApp)
                stack = app.isEmpty ? [systemFrame(running: stack.first)] : app
            }

            selfWeights[stack[0], default: 0] += sample.weight
            for frame in Set(stack) {
                totalWeights[frame, default: 0] += sample.weight
            }

            let root = roots[sample.thread] ?? {
                threadOrder.append(sample.thread)
                let node = Summary.Node(name: sample.thread, binary: "")
                roots[sample.thread] = node
                return node
            }()
            root.weight += sample.weight
            var node = root
            for frame in stack.reversed().prefix(treeDepth) {
                node = node.child(frame.name, frame.binary)
                node.weight += sample.weight
            }
        }

        summary.threads = ranked(threadWeights.map { .init(name: $0.key, binary: "", weight: $0.value) }, top: .max)
        summary.selfTime = ranked(selfWeights.map { .init(name: $0.key.name, binary: $0.key.binary, weight: $0.value) }, top: top)
        summary.totalTime = ranked(totalWeights.map { .init(name: $0.key.name, binary: $0.key.binary, weight: $0.value) }, top: top)

        let minimum = Int64((Double(summary.totalWeight) * treeThreshold).rounded(.up))
        summary.tree = threadOrder.compactMap { roots[$0] }.filter { $0.weight >= minimum }
        summary.tree.sort { $0.weight > $1.weight }
        summary.tree.forEach { prune($0, minimum: minimum) }

        summary.busy = busyPeriods(profile.samples.filter { $0.thread.hasPrefix("Main Thread") })
        return summary
    }

    /// Stands in for a sample with no app function: system code in the binary that was running.
    static func systemFrame(running frame: Frame?) -> Frame {
        Frame(name: "System code in \(frame?.binary ?? "an unknown binary")", binary: "", isApp: false)
    }

    /// Heaviest first, ties by name so the order is stable.
    private static func ranked(_ entries: [Summary.Entry], top: Int) -> [Summary.Entry] {
        Array(entries.sorted { ($0.weight, $1.name) > ($1.weight, $0.name) }.prefix(top))
    }

    private static func prune(_ node: Summary.Node, minimum: Int64) {
        node.children = node.children.filter { $0.weight >= minimum }.sorted { $0.weight > $1.weight }
        node.children.forEach { prune($0, minimum: minimum) }
    }

    /// Stretches of main thread samples at least `busyThreshold` long, split wherever
    /// samples are more than `busyGap` apart.
    static func busyPeriods(_ samples: [Sample]) -> [Summary.BusyPeriod] {
        var periods: [Summary.BusyPeriod] = []
        var start: Int64?
        var end: Int64 = 0
        func close() {
            if let start, end - start >= busyThreshold {
                periods.append(.init(start: start, duration: end - start))
            }
        }
        for sample in samples.sorted(by: { $0.time < $1.time }) {
            if let current = start, sample.time - end <= busyGap {
                start = current
            } else {
                close()
                start = sample.time
            }
            end = sample.time + sample.weight
        }
        close()
        return periods
    }
}

// MARK: - Formatting

extension TimeProfile {
    /// The plain-text report. `heading` wraps section headings (bold on a terminal).
    static func format(_ summary: Summary, info: TraceInfo, tracePath: String, includeSystem: Bool,
                       heading: (String) -> String = { $0 }) -> String {
        var out: [String] = []
        let total = summary.totalWeight
        func percent(_ weight: Int64) -> String {
            let value = total > 0 ? Double(weight) * 100 / Double(total) : 0
            return String(format: "%5.1f%%", value)
        }
        func ms(_ weight: Int64) -> String {
            let value = wholeMilliseconds(weight)
            return String(repeating: " ", count: max(0, 7 - value.count)) + value + " ms"
        }
        func entry(_ entry: Summary.Entry) -> String {
            let binary = entry.binary.isEmpty ? "" : "  (\(entry.binary))"
            return "  \(percent(entry.weight)) \(ms(entry.weight))  \(entry.name)\(binary)"
        }

        var title = "Time Profile"
        if !info.process.isEmpty { title += ": \(info.process)" }
        if !info.device.isEmpty { title += " on \(info.device)" }
        out.append(heading(title))
        out.append("  Trace: \(tracePath)")
        if !info.platform.isEmpty {
            out.append("  Device: " + [info.platform, info.osVersion].filter { !$0.isEmpty }.joined(separator: " "))
        }
        var recorded = "  Recorded: "
        if let duration = info.duration { recorded += String(format: "%.1f s, ", duration) }
        recorded += "\(summary.sampleCount.formatted()) samples, \(wholeMilliseconds(total)) ms of CPU time"
        out.append(recorded)
        out.append(includeSystem
            ? "  Showing: every function, system ones included"
            : "  Showing: app functions; time in system code counts toward the app function that called it (--include-system shows it)")
        if info.platform.contains("Simulator") {
            out.append("  Note: simulator timings come from the Mac's CPU; use them to find hot spots, not to measure a device")
        }

        guard total > 0 else {
            out.append("")
            out.append("No samples were recorded. Was the app doing anything while it was traced?")
            return out.joined(separator: "\n")
        }

        out.append("")
        out.append(heading("Threads"))
        summary.threads.forEach { out.append(entry($0)) }

        out.append("")
        out.append(heading("Heaviest functions, self time (time running the function's own code)"))
        summary.selfTime.forEach { out.append(entry($0)) }

        out.append("")
        out.append(heading("Heaviest functions, total time (including the functions it calls)"))
        summary.totalTime.forEach { out.append(entry($0)) }

        out.append("")
        out.append(heading("Call tree (branches under \(Int(treeThreshold * 100))% left out)"))
        func walk(_ node: Summary.Node, _ level: Int) {
            let binary = node.binary.isEmpty ? "" : "  (\(node.binary))"
            out.append("  \(percent(node.weight)) \(ms(node.weight))  \(String(repeating: "  ", count: level))\(node.name)\(binary)")
            node.children.forEach { walk($0, level + 1) }
        }
        summary.tree.forEach { walk($0, 0) }

        out.append("")
        out.append(heading("Main thread busy for \(wholeMilliseconds(busyThreshold)) ms or more"))
        if summary.busy.isEmpty {
            out.append("  None")
        } else {
            for period in summary.busy {
                out.append(String(format: "  at %.2f s for ", Double(period.start) / 1e9) + "\(wholeMilliseconds(period.duration)) ms")
            }
        }
        return out.joined(separator: "\n")
    }

    static func milliseconds(_ weight: Int64) -> Double {
        Double(weight) / 1_000_000
    }

    /// `1234567890` ns → `1,235`.
    static func wholeMilliseconds(_ weight: Int64) -> String {
        Int(milliseconds(weight).rounded()).formatted()
    }

    /// The report as JSON, for scripts and agents.
    static func json(_ summary: Summary, info: TraceInfo, tracePath: String, includeSystem: Bool) throws -> String {
        struct Entry: Encodable {
            let name: String
            let binary: String?
            let ms: Double
            let percent: Double
        }
        final class Node: Encodable {
            let name: String
            let binary: String?
            let ms: Double
            let percent: Double
            /// Nil rather than empty, to keep the JSON short.
            let children: [Node]?
            init(name: String, binary: String?, ms: Double, percent: Double, children: [Node]?) {
                (self.name, self.binary, self.ms, self.percent, self.children) = (name, binary, ms, percent, children)
            }
        }
        struct Busy: Encodable {
            let startSeconds: Double
            let ms: Double
        }
        struct Report: Encodable {
            let trace: String
            let process: String
            let device: String
            let platform: String
            let osVersion: String
            let durationSeconds: Double?
            let samples: Int
            let cpuMs: Double
            let includesSystem: Bool
            let threads: [Entry]
            let selfTime: [Entry]
            let totalTime: [Entry]
            let callTree: [Node]
            let mainThreadBusy: [Busy]
        }

        let total = summary.totalWeight
        func round1(_ value: Double) -> Double { (value * 10).rounded() / 10 }
        func percent(_ weight: Int64) -> Double { total > 0 ? round1(Double(weight) * 100 / Double(total)) : 0 }
        func entry(_ entry: Summary.Entry) -> Entry {
            .init(name: entry.name, binary: entry.binary.isEmpty ? nil : entry.binary,
                  ms: round1(milliseconds(entry.weight)), percent: percent(entry.weight))
        }
        func convert(_ node: Summary.Node) -> Node {
            .init(name: node.name, binary: node.binary.isEmpty ? nil : node.binary,
                  ms: round1(milliseconds(node.weight)), percent: percent(node.weight),
                  children: node.children.isEmpty ? nil : node.children.map(convert))
        }

        let report = Report(
            trace: tracePath, process: info.process, device: info.device, platform: info.platform,
            osVersion: info.osVersion, durationSeconds: info.duration, samples: summary.sampleCount,
            cpuMs: round1(milliseconds(total)), includesSystem: includeSystem,
            threads: summary.threads.map(entry), selfTime: summary.selfTime.map(entry),
            totalTime: summary.totalTime.map(entry), callTree: summary.tree.map(convert),
            mainThreadBusy: summary.busy.map { .init(startSeconds: (Double($0.start) / 1e7).rounded() / 100, ms: round1(milliseconds($0.duration))) })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(report), as: UTF8.self)
    }
}
