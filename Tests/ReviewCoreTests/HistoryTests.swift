import Foundation
import Testing
@testable import ReviewCore

private func shot(_ id: String, at seconds: TimeInterval = 0,
                  canDelete: Bool = true, burst: String? = nil) -> Suggestion {
    let photo = Photo(id: id, date: Date(timeIntervalSince1970: seconds), modified: nil,
                      width: 640, height: 480, favorite: false, canDelete: canDelete, burst: burst)
    return Suggestion(photo: photo, score: 0, reason: "", keeper: id == "a")
}

private let groups = [
    Moment(shots: [shot("a"), shot("b")]),
    Moment(shots: [shot("c"), shot("d"), shot("e")]),
    Moment(shots: [shot("f"), shot("g")]),
    Moment(shots: [shot("h"), shot("i")])
]

struct HistoryTests {
    @Test func interleavedGroupsUseLatestCaptureAndPreserveSuggestions() throws {
        var builder = MomentBuilder<Float> { abs($0 - $1) }
        let captures: [(String, TimeInterval, Float)] = [("a", 1, 0), ("b", 2, 1), ("c", 3, 1), ("d", 4, 0)]
        for (id, seconds, feature) in captures {
            let detail = Detail(sharpness: seconds, face: nil)
            try builder.append(Sample(photo: shot(id, at: seconds).photo, detail: detail, print: feature))
        }
        let chronological = builder.result()
        let ordered = chronological.newestFirst()
        #expect(ordered.map { $0.shots.map(\.id) } == [["d", "a"], ["c", "b"]])
        #expect(ordered == chronological.map { Moment(shots: $0.shots.reversed()) })
    }

    @Test func equalDatesBreakTiesByShotIDWithinAndAcrossGroups() {
        let first = Moment(shots: [shot("z"), shot("c", at: 1), shot("b", at: 1)])
        let second = Moment(shots: [shot("a"), shot("d", at: 1)])
        let ordered = [second, first].newestFirst()
        #expect(ordered.map { $0.shots.map(\.id) } == [["b", "c", "z"], ["d", "a"]])
    }

    @Test func newestFirstKeepsNumbersAndApprovalsAcrossSkipAndBack() throws {
        let oldest = Moment(shots: [shot("a"), shot("b", at: 1)])
        let middle = Moment(shots: [shot("c", at: 2), shot("d", at: 3)])
        let newest = Moment(shots: [shot("e", at: 4), shot("f", at: 5)])
        var review = ReviewHistory(moments: [oldest, middle, newest].newestFirst())
        review.toggle("e")
        review.next()
        review.skip()
        review.toggle("a")
        review.toggle("b")
        review.next()
        review.revisitSkipped()
        #expect(review.index == 1 && review.current?.id == "d")
        review.back()
        #expect(review.index == 2 && review.current?.id == "b")
        #expect(review.selected == ["e", "a", "b"])

        let preview = BatchPreview(history: review, access: .full)
        #expect(preview.groups.map(\.number) == [1, 3])
        #expect(preview.fullGroups == ["b"])
        #expect(throws: LibraryError.selection) { try preview.removal(approvedFullGroups: [oldest.id]) }
        let removal = try preview.removal(approvedFullGroups: ["b"])
        #expect(removal.moments == review.affected)
        #expect(removal.selection == review.selected)
    }

    @Test func emptyReviewIsComplete() {
        var review = ReviewHistory(moments: [])
        review.back()
        review.next()
        review.revisitSkipped()
        #expect(review.index == 0)
        #expect(review.current == nil)
        #expect(!review.canGoBack)
    }

    @Test func bothShotsCanBeSelectedAndDeselectedIncludingSuggestedKeeper() {
        var review = ReviewHistory(moments: groups)
        #expect(review.selected.isEmpty)
        review.toggle("a")
        review.toggle("b")
        review.skip()
        #expect(review.index == 0)
        #expect(review.selected == ["a", "b"])
        review.next()
        review.toggle("d")
        review.back()
        #expect(review.selected == ["a", "b", "d"])
        review.toggle("a")
        #expect(review.selected == ["b", "d"])
        review.toggle("b")
        #expect(review.affected == [groups[1]])
        review.toggle("a")
        review.keepAll()
        #expect(review.index == 1)
        #expect(review.selected == ["d"])
    }

    @Test func ineligibleAndOtherGroupsShotsAreIgnored() {
        let restricted = Moment(shots: [shot("locked", canDelete: false), shot("burst", burst: "stack")])
        var review = ReviewHistory(moments: [restricted] + groups)
        review.toggle("locked")
        review.toggle("burst")
        review.toggle("a")
        #expect(review.selected.isEmpty)
    }

    @Test func revisitAndBackPreserveOriginalNumbersComparisonsAndChoices() {
        var review = ReviewHistory(moments: Array(groups.prefix(3)))
        review.next()
        review.compare(2)
        review.swapSides()
        review.compare(2)
        review.compare(3)
        review.skip()
        #expect(review.left == 0 && review.right == 1)
        review.toggle("g")
        review.next()
        #expect(review.current == nil)
        #expect(review.index == 3 && review.skippedCount == 1)
        review.back()
        #expect(review.current == groups[2])
        review.next()
        review.revisitSkipped()
        #expect(review.index == 1 && review.skippedCount == 0)
        #expect(review.left == 2 && review.right == 0)
        review.toggle("c")
        review.back()
        #expect(review.current == groups[2])
        #expect(review.selected == ["c", "g"])
        #expect(review.affected == [groups[1], groups[2]])
        review.next()
        review.next()
        review.back()
        #expect(review.left == 2 && review.right == 0)
        #expect(review.selected == ["c", "g"])
    }

    @Test func backAcrossRevisitReturnsToLastVisitEvenWhenItWasSkipped() {
        var review = ReviewHistory(moments: groups)
        review.skip()
        review.next()
        review.next()
        review.skip()
        review.revisitSkipped()
        #expect(review.index == 0)
        review.back()
        #expect(review.index == 3)
        review.toggle("i")
        review.didRemoveSelection()
        #expect(review.index == 0)
        review.next()
        #expect(review.current == nil)
        review.back()
        review.back()
        #expect(review.index == 2)
    }

    @Test func successfulWriteRetiresPastCurrentAndFutureGroupsOnly() {
        var review = ReviewHistory(moments: groups)
        review.skip()
        review.toggle("d")
        review.next()
        review.toggle("f")
        review.next()
        review.toggle("i")
        review.back()
        review.didRemoveSelection()
        #expect(review.selected.isEmpty && review.affected.isEmpty)
        #expect(review.moments == groups)
        #expect(review.index == groups.count)
        #expect(review.skippedCount == 1)
        review.revisitSkipped()
        #expect(review.current == groups[0])
        #expect(!review.canGoBack)
        review.next()
        #expect(review.current == nil)
    }

    @Test func successfulWriteDoesNotAdvanceUnaffectedCurrentOrLoseHistory() {
        var review = ReviewHistory(moments: groups)
        review.next()
        review.toggle("e")
        review.next()
        review.swapSides()
        review.didRemoveSelection()
        #expect(review.index == 2)
        #expect(review.left == 1 && review.right == 0)
        review.back()
        #expect(review.index == 0)
        review.next()
        review.toggle("f")
        review.didRemoveSelection()
        #expect(review.index == 3)
        review.back()
        #expect(review.index == 0)
    }
}
