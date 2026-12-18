import Foundation
import Testing
@testable import XCBCore

@Suite struct PurgeTests {
    /// A temporary folder with coverage results and traces in it (and some files that aren't).
    func makeFolders() throws -> (coverage: String, traces: String) {
        let root = NSTemporaryDirectory() + "xcb-purge-tests-\(UUID().uuidString)"
        let coverage = root + "/tmp", traces = root + "/traces"
        let manager = FileManager.default
        for directory in ["\(coverage)/B.xcresult", "\(coverage)/A.xcresult", "\(coverage)/other",
                          "\(traces)/App-1.trace", "\(traces)/App-2.trace"] {
            try manager.createDirectory(atPath: directory, withIntermediateDirectories: true)
        }
        // A file with the right name is not a bundle
        manager.createFile(atPath: "\(coverage)/C.xcresult", contents: Data())
        manager.createFile(atPath: "\(traces)/notes.txt", contents: Data())
        return (coverage, traces)
    }

    func names(_ groups: [Purge.Group]) -> [[String]] {
        groups.map { $0.paths.map(basename) }
    }

    @Test func findsBothWithoutATarget() throws {
        let (coverage, traces) = try makeFolders()
        let groups = Purge.groups(for: nil, coverageDirectory: coverage, traceDirectory: traces)
        #expect(groups.map(\.name) == ["coverage results", "traces"])
        #expect(names(groups) == [["A.xcresult", "B.xcresult"], ["App-1.trace", "App-2.trace"]])
        #expect(groups.map(\.count) == ["2 coverage results", "2 traces"])
    }

    @Test func findsOnlyTheTarget() throws {
        let (coverage, traces) = try makeFolders()
        #expect(names(Purge.groups(for: .coverage, coverageDirectory: coverage, traceDirectory: traces)) == [["A.xcresult", "B.xcresult"]])
        #expect(names(Purge.groups(for: .traces, coverageDirectory: coverage, traceDirectory: traces)) == [["App-1.trace", "App-2.trace"]])
    }

    @Test func handlesMissingFolders() {
        let groups = Purge.groups(for: nil, coverageDirectory: "/nonexistent/tmp", traceDirectory: "/nonexistent/traces")
        #expect(groups.allSatisfy { $0.paths.isEmpty })
        #expect(groups.map(\.emptyMessage) == ["no coverage results in /nonexistent/tmp", "no traces in /nonexistent/traces"])
    }

    @Test func countsSingularAndPlural() {
        #expect(Purge.counted(1, ("trace", "traces")) == "1 trace")
        #expect(Purge.counted(0, ("trace", "traces")) == "0 traces")
        #expect(Purge.counted(3, ("coverage result", "coverage results")) == "3 coverage results")
    }
}
