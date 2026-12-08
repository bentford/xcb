import Testing
@testable import XCBCore

@Suite struct PickerMatchTests {
    let labels = [
        "iPhone 17 Pro (iOS 26.2)",
        "iPhone 17 (iOS 26.2)",
        "iPad Air (iOS 26.2)",
        "iPhone 16 (iOS 18.0)",
    ]

    @Test func emptyQueryMatchesAll() {
        #expect(PickerMatch.matches("", in: labels) == [0, 1, 2, 3])
        #expect(PickerMatch.matches("   ", in: labels) == [0, 1, 2, 3])
    }

    @Test func matchesTextIgnoringCase() {
        #expect(PickerMatch.matches("ipad", in: labels) == [2])
        #expect(PickerMatch.matches("PRO", in: labels) == [0])
    }

    @Test func everyWordMustMatch() {
        #expect(PickerMatch.matches("17 pro", in: labels) == [0])
        #expect(PickerMatch.matches("iphone 18", in: labels) == [3])
        #expect(PickerMatch.matches("ipad pro", in: labels).isEmpty)
    }

    @Test func ranksWholePhraseThenWordStartsThenAnywhere() {
        let labels = [
            "iPad Pro 13-inch (M5) (iOS 27.2)",   // "3" only inside "13"
            "iPhone 3 Pro (iOS 27.2)",            // both words start words, but apart
            "iPhone 18 Pro 3 (iOS 27.2)",         // "pro 3" as typed
            "iPad Pro 13-inch (M5) (iOS 26.5)",
        ]
        #expect(PickerMatch.matches("Pro 3", in: labels) == [2, 1, 0, 3])
        #expect(PickerMatch.matches("pro   3", in: labels) == [2, 1, 0, 3])
    }

    @Test func wordStart() {
        #expect(PickerMatch.startsWord("iPhone 18 Pro 3", "3"))
        #expect(PickerMatch.startsWord("iPad Pro 13-inch", "inch"))
        #expect(PickerMatch.startsWord("iPad Pro 13-inch", "IPAD"))
        #expect(!PickerMatch.startsWord("iPad Pro 13-inch", "3"))
        #expect(PickerMatch.startsWord("iPad 13 Pro 3", "3"))  // a later occurrence counts
    }

    @Test func matchesOSVersion() {
        #expect(PickerMatch.matches("26.2", in: labels) == [0, 1, 2])
    }

    @Test func listNumberComesFirstThenLabelsWithTheDigits() {
        // "4" is item 4; no label contains "4"
        #expect(PickerMatch.matches("4", in: labels) == [3])
        // "1" is item 1, which also contains "1"; it isn't repeated
        #expect(PickerMatch.matches("1", in: labels) == [0, 1, 3])
        // "2" is item 2, then the other labels containing "2"
        #expect(PickerMatch.matches("2", in: labels) == [1, 0, 2])
    }

    @Test func outOfRangeNumberMatchesOnlyText() {
        #expect(PickerMatch.matches("16", in: labels) == [3])
        #expect(PickerMatch.matches("99", in: labels).isEmpty)
    }

    @Test func numberParsing() {
        #expect(PickerMatch.number("1", count: 4) == 0)
        #expect(PickerMatch.number("4", count: 4) == 3)
        #expect(PickerMatch.number("0", count: 4) == nil)
        #expect(PickerMatch.number("5", count: 4) == nil)
        #expect(PickerMatch.number("1a", count: 4) == nil)
        #expect(PickerMatch.number("", count: 4) == nil)
        #expect(PickerMatch.number("٣", count: 4) == nil)  // non-ASCII digit
    }

    @Test func resolvePicksNumberOrSingleMatch() {
        #expect(PickerMatch.resolve("3", in: labels) == .picked(2))
        #expect(PickerMatch.resolve(" 3 ", in: labels) == .picked(2))
        #expect(PickerMatch.resolve("ipad", in: labels) == .picked(2))
        #expect(PickerMatch.resolve("17 pro", in: labels) == .picked(0))
    }

    @Test func numberThatIsAlsoInANameIsAmbiguous() {
        // 17 items; row 17 isn't an iPhone 17, but rows 1 and 2 are
        let labels = ["iPhone 17 (iOS 26.2)", "iPhone 17 Pro (iOS 26.2)"]
            + (3...17).map { "iPad mini \($0)th gen (iOS 18.0)" }
        #expect(PickerMatch.resolve("17", in: labels) == .ambiguous([16, 0, 1]))
        #expect(PickerMatch.resolve("#17", in: labels) == .picked(16))
        #expect(PickerMatch.resolve("#1", in: labels) == .picked(0))
    }

    @Test func numberOnlyInItsOwnRowOrInsideOtherNumbersPicksTheRow() {
        let labels = ["iPhone 17 (iOS 18.0)", "iPad (iOS 26.2)", "iPad Pro 13-inch (iOS 26.2)"]
        #expect(PickerMatch.resolve("1", in: labels) == .picked(0))   // "1" only inside 17, 18.0, 13
        #expect(PickerMatch.resolve("2", in: labels) == .picked(1))   // "2" only inside 26.2
        #expect(PickerMatch.resolve("3", in: labels) == .picked(2))
    }

    @Test func wholeNumbers() {
        #expect(PickerMatch.containsNumber("iPhone 17 Pro (iOS 26.2)", "17"))
        #expect(PickerMatch.containsNumber("iPad Pro 13-inch (M5)", "13"))
        #expect(PickerMatch.containsNumber("iPad Pro 13-inch (M5)", "5"))
        #expect(!PickerMatch.containsNumber("iPhone 170", "17"))
        #expect(!PickerMatch.containsNumber("iPhone 16 (iOS 17.4)", "17"))
        #expect(!PickerMatch.containsNumber("iPhone 16 (iOS 26.2)", "2"))
    }

    @Test func hashNumber() {
        #expect(PickerMatch.number("#3", count: 4) == 2)
        #expect(PickerMatch.number("#", count: 4) == nil)
        #expect(PickerMatch.number("#9", count: 4) == nil)
        #expect(PickerMatch.matches("#2", in: labels) == [1])
    }

    @Test func resolveReportsAmbiguousAndNoMatch() {
        #expect(PickerMatch.resolve("iphone 17", in: labels) == .ambiguous([0, 1]))
        #expect(PickerMatch.resolve("", in: labels) == .ambiguous([0, 1, 2, 3]))
        #expect(PickerMatch.resolve("watch", in: labels) == .noMatch)
    }
}

@Suite struct DistinctLabelsTests {
    @Test func leavesUniqueLabelsAlone() {
        #expect(PickerMatch.distinct(["A", "B"], ids: ["1111", "2222"]) == ["A", "B"])
    }

    @Test func addsTheLastFourCharactersOfTheIDToDuplicates() {
        let labels = PickerMatch.distinct(["QA", "Other", "QA"], ids: ["0000-AAAA", "0000-BBBB", "0000-CCCC"])
        #expect(labels == ["QA [AAAA]", "Other", "QA [CCCC]"])
    }

    @Test func lengthensTheSuffixUntilUnique() {
        let labels = PickerMatch.distinct(["QA", "QA"], ids: ["1-ABCD", "2-ABCD"])
        #expect(labels == ["QA [1-ABCD]", "QA [2-ABCD]"])
    }

    @Test func handlesShortIDs() {
        #expect(PickerMatch.distinct(["QA", "QA"], ids: ["1", "2"]) == ["QA [1]", "QA [2]"])
    }
}

@Suite struct InteractivePickerStateTests {
    let labels = ["iPhone 17 Pro", "iPhone 17", "iPad Air", "iPhone 16"]

    @Test func startsOnCurrentItem() {
        let state = InteractivePicker.State(labels: labels, current: 2)
        #expect(state.highlighted == 2)
    }

    @Test func startsOnFirstItemWithoutCurrent() {
        let state = InteractivePicker.State(labels: labels, current: nil)
        #expect(state.highlighted == 0)
    }

    @Test func typingFiltersAndHighlightsFirstMatch() {
        var state = InteractivePicker.State(labels: labels, current: 0)
        state.query = "16"
        #expect(state.matches == [3])
        #expect(state.highlighted == 3)
    }

    @Test func movingStaysWithinMatches() {
        var state = InteractivePicker.State(labels: labels, current: nil)
        state.query = "iphone"
        #expect(state.matches == [0, 1, 3])
        state.move(by: -1)
        #expect(state.highlighted == 0)
        state.move(by: 1)
        state.move(by: 1)
        state.move(by: 1)
        #expect(state.highlighted == 3)
    }

    @Test func clearingTheQueryHighlightsCurrentAgain() {
        var state = InteractivePicker.State(labels: labels, current: 2)
        state.query = "x"
        state.query = ""
        #expect(state.highlighted == 2)
        state.query = "iphone"
        #expect(state.highlighted == 0)
    }

    @Test func noMatchesHighlightsNothing() {
        var state = InteractivePicker.State(labels: labels, current: nil)
        state.query = "watch"
        #expect(state.highlighted == nil)
        state.move(by: 1)
        #expect(state.highlighted == nil)
    }
    @Test func pickedIsTheHighlightedItemWhenNoneAreMarked() {
        let state = InteractivePicker.State(labels: labels, current: 2)
        #expect(state.picked == [2])
    }

    @Test func togglingMarksAndMovesDown() {
        var state = InteractivePicker.State(labels: labels, current: nil)
        state.toggleHighlighted()
        #expect(state.marked == [0])
        #expect(state.highlighted == 1)
        state.query = "16"
        state.toggleHighlighted()
        #expect(state.picked == [0, 3])
    }

    @Test func togglingAMarkedItemUnmarksIt() {
        var state = InteractivePicker.State(labels: labels, current: nil, marked: [1, 3])
        state.move(by: 1)
        state.toggleHighlighted()
        #expect(state.picked == [3])
    }
}
