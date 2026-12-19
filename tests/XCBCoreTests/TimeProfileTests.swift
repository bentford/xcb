import Foundation
import Testing
@testable import XCBCore

@Suite struct TimeProfileTests {
    /// A `time-profile` table export in xctrace's format: values written once with an `id`,
    /// then by `ref`. Frames are listed running function first.
    ///
    /// - Rows 1–2, main thread: `objc_msgSend` called from `ViewModel.load()` called from `main`
    /// - Row 3, worker thread: system code only (`mach_msg` from `start_wqthread`)
    /// - Row 4, main thread: `ViewModel.load()` running its own code
    static let export = """
    <?xml version="1.0"?>
    <trace-query-result>
    <node xpath='//trace-toc[1]/run[1]/data[1]/table[28]'><schema name="time-profile"><col><mnemonic>time</mnemonic></col></schema>
    <row><sample-time id="20" fmt="00:00.001">1000000</sample-time><thread id="1" fmt="Main Thread (0x1) (App, pid: 5)"><tid id="30" fmt="0x1">1</tid><process id="31" fmt="App (5)"><pid id="32" fmt="5">5</pid></process></thread><process ref="31"/><core id="33" fmt="CPU 1">1</core><thread-state id="34" fmt="Running">Running</thread-state><weight id="2" fmt="1.00 ms">1000000</weight><tagged-backtrace id="3"><frame id="4" name="objc_msgSend" addr="0x1"><binary id="5" name="libobjc.A.dylib" path="/usr/lib/libobjc.A.dylib"/></frame><frame id="6" name="ViewModel.load()" addr="0x2"><binary id="7" name="App" path="/Users/me/Library/Developer/CoreSimulator/Devices/X/data/Containers/Bundle/Application/Y/App.app/App"/><source line="12"><path id="40">/src/ViewModel.swift</path></source></frame><frame id="8" name="main" addr="0x3"><binary ref="7"/></frame></tagged-backtrace></row>
    <row><sample-time id="21" fmt="00:00.002">2000000</sample-time><thread ref="1"/><process ref="31"/><core ref="33"/><thread-state ref="34"/><weight ref="2"/><tagged-backtrace ref="3"/></row>
    <row><sample-time id="22" fmt="00:00.003">3000000</sample-time><thread id="9" fmt="Worker (0x2) (App, pid: 5)"><tid id="35" fmt="0x2">2</tid><process ref="31"/></thread><process ref="31"/><core ref="33"/><thread-state ref="34"/><weight ref="2"/><tagged-backtrace id="10"><frame id="11" name="mach_msg" addr="0x4"><binary id="12" name="libsystem_kernel.dylib" path="/usr/lib/system/libsystem_kernel.dylib"/></frame><frame id="13" name="start_wqthread" addr="0x5"><binary id="14" name="libsystem_pthread.dylib" path="/usr/lib/system/libsystem_pthread.dylib"/></frame></tagged-backtrace></row>
    <row><sample-time id="23" fmt="00:00.004">4000000</sample-time><thread ref="1"/><process ref="31"/><core ref="33"/><thread-state ref="34"/><weight ref="2"/><tagged-backtrace id="15"><frame ref="6"/><frame ref="8"/></tagged-backtrace></row>
    <row><sample-time id="24" fmt="00:00.005">5000000</sample-time><thread ref="1"/><process ref="31"/><core ref="33"/><thread-state ref="34"/><weight ref="2"/><sentinel/></row>
    </node></trace-query-result>
    """

    static let toc = """
    <?xml version="1.0"?>
    <trace-toc>
        <run number="1">
            <info>
                <target>
                    <device platform="iOS Simulator" model="Simulated iPhone 18 Pro" name="iPhone 18 Pro" os-version="27.2 (24B8117)" uuid="C8DC"/>
                    <host-device platform="macOS" model="MacBook Air" name="My Mac" os-version="26.6.2 (25G83)" uuid="3201"/>
                    <process type="attached" name="Sourdough" pid="58698"/>
                </target>
                <summary>
                    <duration>3.756618</duration>
                    <end-reason>Time limit reached</end-reason>
                    <template-name>Time Profiler</template-name>
                </summary>
            </info>
            <processes>
                <process name="kernel" pid="0" path="/System/Library/Kernels/kernel"/>
            </processes>
        </run>
    </trace-toc>
    """

    func profile() throws -> TimeProfile.Profile {
        try #require(TimeProfile.parse(Data(Self.export.utf8)))
    }

    func names(_ entries: [TimeProfile.Summary.Entry]) -> [String] {
        entries.map { "\($0.name) \($0.weight / 1_000_000)" }
    }

    // MARK: - Reading

    @Test func readsSamplesFollowingRefs() throws {
        let profile = try profile()
        // The row with no backtrace (<sentinel/>) is skipped
        #expect(profile.samples.count == 4)
        #expect(profile.samples.map(\.time) == [1_000_000, 2_000_000, 3_000_000, 4_000_000])
        #expect(profile.samples.map(\.thread) == ["Main Thread (0x1)", "Main Thread (0x1)", "Worker (0x2)", "Main Thread (0x1)"])
        #expect(profile.samples.allSatisfy { $0.weight == 1_000_000 })

        let stacks = profile.samples.map { $0.stack.map { profile.frames[$0].name } }
        #expect(stacks[0] == ["objc_msgSend", "ViewModel.load()", "main"])
        #expect(stacks[1] == stacks[0])
        #expect(stacks[2] == ["mach_msg", "start_wqthread"])
        #expect(stacks[3] == ["ViewModel.load()", "main"])
    }

    @Test func marksAppFramesByBinaryPath() throws {
        let profile = try profile()
        let app = Dictionary(uniqueKeysWithValues: profile.frames.map { ($0.name, $0.isApp) })
        #expect(app == ["objc_msgSend": false, "ViewModel.load()": true, "main": true, "mach_msg": false, "start_wqthread": false])
        #expect(profile.frames.first { $0.name == "main" }?.binary == "App")
    }

    @Test func readsBacktracesNestedInTaggedBacktraces() throws {
        // A stack seen before under a new tag: <tagged-backtrace> holding a <backtrace ref>,
        // and one holding a new <backtrace id> that a later row refers to
        let export = """
        <?xml version="1.0"?>
        <trace-query-result><node>
        <row><sample-time>1000000</sample-time><thread id="1" fmt="Main Thread (0x1) (App, pid: 5)"/><weight id="2">1000000</weight><tagged-backtrace id="3"><backtrace id="4"><frame id="5" name="work()" addr="0x1"><binary id="6" name="App" path="/x/App.app/App"/></frame><frame id="7" name="main" addr="0x2"><binary ref="6"/></frame></backtrace></tagged-backtrace></row>
        <row><sample-time>2000000</sample-time><thread ref="1"/><weight ref="2"/><tagged-backtrace id="8"><backtrace ref="4"/></tagged-backtrace></row>
        <row><sample-time>3000000</sample-time><thread ref="1"/><weight ref="2"/><backtrace ref="4"/></row>
        <row><sample-time>4000000</sample-time><thread ref="1"/><weight ref="2"/><tagged-backtrace ref="8"/></row>
        </node></trace-query-result>
        """
        let profile = try #require(TimeProfile.parse(Data(export.utf8)))
        #expect(profile.samples.count == 4)
        #expect(profile.samples.allSatisfy { $0.stack.map { profile.frames[$0].name } == ["work()", "main"] })
    }

    @Test func rejectsNonXML() {
        #expect(TimeProfile.parse(Data("not xml <".utf8)) == nil)
    }

    @Test func readsTableOfContents() throws {
        let info = try #require(TimeProfile.parseTOC(Data(Self.toc.utf8)))
        #expect(info == TimeProfile.TraceInfo(device: "iPhone 18 Pro", platform: "iOS Simulator", osVersion: "27.2 (24B8117)",
                                              process: "Sourdough", template: "Time Profiler", duration: 3.756618,
                                              endReason: "Time limit reached", run: 1))
    }

    @Test(arguments: [
        ("/Users/me/Library/Developer/CoreSimulator/Devices/X/data/Containers/Bundle/Application/Y/App.app/App", true),
        ("/Users/me/Library/Developer/CoreSimulator/Devices/X/data/Containers/Bundle/Application/Y/App.app/Frameworks/Kit.framework/Kit", true),
        ("/private/var/containers/Bundle/Application/Y/App.app/App.debug.dylib", true),
        ("/usr/lib/swift/libswiftCore.dylib", false),
        ("/System/Library/Frameworks/UIKit.framework/UIKit", false),
        ("/Library/Developer/CoreSimulator/Volumes/iOS/RuntimeRoot/Applications/Preferences.app/Preferences", false),
        ("", false),
    ])
    func classifiesAppBinaries(path: String, isApp: Bool) {
        #expect(TimeProfile.isAppBinary(path) == isApp)
    }

    @Test(arguments: [
        ("Main Thread (0x9671979) (Sourdough, pid: 58946)", "Main Thread (0x9671979)"),
        ("Sourdough (0x96707a3) (Sourdough, pid: 58698)", "Sourdough (0x96707a3)"),
        ("Worker (0x2)", "Worker (0x2)"),
        ("", ""),
    ])
    func shortensThreadNames(fmt: String, label: String) {
        #expect(TimeProfile.threadLabel(fmt) == label)
    }

    // MARK: - Summary

    @Test func summarizesAppFunctionsOnly() throws {
        let summary = TimeProfile.summarize(try profile(), includeSystem: false, top: 20)
        #expect(summary.sampleCount == 4)
        #expect(summary.totalWeight == 4_000_000)
        #expect(names(summary.threads) == ["Main Thread (0x1) 3", "Worker (0x2) 1"])
        // objc_msgSend's time counts toward ViewModel.load(), which called it
        #expect(names(summary.selfTime) == ["ViewModel.load() 3", "System code in libsystem_kernel.dylib 1"])
        #expect(names(summary.totalTime) == ["ViewModel.load() 3", "main 3", "System code in libsystem_kernel.dylib 1"])
    }

    @Test func summarizesWithSystemFunctions() throws {
        let summary = TimeProfile.summarize(try profile(), includeSystem: true, top: 20)
        #expect(names(summary.selfTime) == ["objc_msgSend 2", "ViewModel.load() 1", "mach_msg 1"])
        #expect(names(summary.totalTime).prefix(2) == ["ViewModel.load() 3", "main 3"])
    }

    @Test func limitsToTop() throws {
        let summary = TimeProfile.summarize(try profile(), includeSystem: true, top: 1)
        #expect(names(summary.selfTime) == ["objc_msgSend 2"])
        #expect(summary.totalTime.count == 1)
        #expect(summary.threads.count == 2)
    }

    @Test func buildsCallTreePerThread() throws {
        let tree = TimeProfile.summarize(try profile(), includeSystem: false, top: 20).tree
        func flatten(_ node: TimeProfile.Summary.Node, _ level: Int = 0) -> [String] {
            ["\(String(repeating: " ", count: level))\(node.name) \(node.weight / 1_000_000)"]
                + node.children.flatMap { flatten($0, level + 1) }
        }
        #expect(tree.flatMap { flatten($0) } == [
            "Main Thread (0x1) 3",
            " main 3",
            "  ViewModel.load() 3",
            "Worker (0x2) 1",
            " System code in libsystem_kernel.dylib 1",
        ])
    }

    @Test func prunesSmallBranches() {
        // 200 samples in `hot`, 1 in `cold`: cold is under 1% and left out
        let frames = [TimeProfile.Frame(name: "hot", binary: "App", isApp: true),
                      TimeProfile.Frame(name: "cold", binary: "App", isApp: true)]
        let samples = (0..<201).map { TimeProfile.Sample(time: Int64($0) * 1_000_000, thread: "T", weight: 1_000_000, stack: [$0 == 0 ? 1 : 0]) }
        let summary = TimeProfile.summarize(.init(frames: frames, samples: samples), includeSystem: false, top: 20)
        #expect(summary.tree.first?.children.map(\.name) == ["hot"])
        // ...but still counted in the lists
        #expect(summary.selfTime.map(\.name) == ["hot", "cold"])
    }

    @Test func findsMainThreadBusyPeriods() {
        func run(from start: Int, count: Int) -> [TimeProfile.Sample] {
            (start..<start + count).map { TimeProfile.Sample(time: Int64($0) * 1_000_000, thread: "Main Thread", weight: 1_000_000, stack: [0]) }
        }
        // 300 ms busy, then a 50 ms gap, then 100 ms (too short), then 20 ms apart pieces
        let samples = run(from: 0, count: 300) + run(from: 350, count: 100)
        #expect(TimeProfile.busyPeriods(samples) == [.init(start: 0, duration: 300_000_000)])

        // Gaps up to 10 ms don't split a period
        let gappy = run(from: 0, count: 150) + run(from: 158, count: 150)
        #expect(TimeProfile.busyPeriods(gappy) == [.init(start: 0, duration: 308_000_000)])
        #expect(TimeProfile.busyPeriods([]) == [])
    }

    // MARK: - Formatting

    @Test func formatsTextReport() throws {
        let info = try #require(TimeProfile.parseTOC(Data(Self.toc.utf8)))
        let summary = TimeProfile.summarize(try profile(), includeSystem: false, top: 20)
        let text = TimeProfile.format(summary, info: info, tracePath: "/tmp/x.trace", includeSystem: false)
        #expect(text.hasPrefix("Time Profile: Sourdough on iPhone 18 Pro\n  Trace: /tmp/x.trace\n  Device: iOS Simulator 27.2 (24B8117)"))
        #expect(text.contains("  Recorded: 3.8 s, 4 samples, 4 ms of CPU time"))
        #expect(text.contains("Note: simulator timings"))
        #expect(text.contains("   75.0%       3 ms  ViewModel.load()  (App)"))
        #expect(text.contains("   25.0%       1 ms    System code in libsystem_kernel.dylib\n"))
        #expect(text.hasSuffix("Main thread busy for 250 ms or more\n  None"))
    }

    @Test func formatsEmptyRecording() {
        let text = TimeProfile.format(.init(), info: .init(), tracePath: "/tmp/x.trace", includeSystem: false)
        #expect(text.contains("No samples were recorded"))
        #expect(!text.contains("Threads"))
    }

    @Test func formatsJSON() throws {
        let info = try #require(TimeProfile.parseTOC(Data(Self.toc.utf8)))
        let summary = TimeProfile.summarize(try profile(), includeSystem: false, top: 20)
        let json = try TimeProfile.json(summary, info: info, tracePath: "/tmp/x.trace", includeSystem: false)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        #expect(object["trace"] as? String == "/tmp/x.trace")
        #expect(object["process"] as? String == "Sourdough")
        #expect(object["samples"] as? Int == 4)
        #expect(object["cpuMs"] as? Double == 4)
        #expect(object["includesSystem"] as? Bool == false)

        let first = try #require((object["selfTime"] as? [[String: Any]])?.first)
        #expect(first["name"] as? String == "ViewModel.load()")
        #expect(first["binary"] as? String == "App")
        #expect(first["percent"] as? Double == 75)

        // Leaves have no "children"; thread roots have no "binary"
        let root = try #require((object["callTree"] as? [[String: Any]])?.first)
        #expect(root["binary"] == nil)
        let leaf = (root["children"] as? [[String: Any]])?.first.flatMap { ($0["children"] as? [[String: Any]])?.first }
        #expect(leaf?["name"] as? String == "ViewModel.load()")
        #expect(leaf?["children"] == nil)
    }
}
