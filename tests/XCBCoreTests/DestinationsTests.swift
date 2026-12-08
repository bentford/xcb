import Testing
@testable import XCBCore

@Suite struct DestinationsTests {
    @Test func allowsOneArchitecture() {
        #expect(App.architectureConflict([("A", "arm64"), ("B", "arm64")]) == nil)
    }

    @Test func ignoresUnknownArchitectures() {
        #expect(App.architectureConflict([("A", "arm64"), ("B", "")]) == nil)
    }

    @Test func reportsMixedArchitectures() {
        let conflict = App.architectureConflict([("A", "arm64"), ("B", "x86_64"), ("C", "arm64")])
        #expect(conflict == ["arm64": ["A", "C"], "x86_64": ["B"]])
    }

    @Test func comparesTheOSWithTheAppsMinimum() {
        #expect(App.isOlder("16.4", than: "17.0"))
        #expect(!App.isOlder("17.0", than: "17.0"))
        #expect(!App.isOlder("26.5", than: "17.0"))
        #expect(!App.isOlder("", than: "17.0"))
    }
}
