import Foundation
import Testing
@testable import ReviewCore

private func shot(_ id: String, date: Double = 1, modified: Double? = nil,
                  width: Int = 640, height: Int = 480, favorite: Bool = false,
                  canDelete: Bool = true, burst: String? = nil) -> Suggestion {
    let photo = Photo(id: id, date: Date(timeIntervalSinceReferenceDate: date),
                      modified: modified.map { Date(timeIntervalSinceReferenceDate: $0) },
                      width: width, height: height, favorite: favorite, canDelete: canDelete, burst: burst)
    return Suggestion(photo: photo, score: 0, reason: "", keeper: false)
}

final class ProgressTests {
    private let suite = "ProgressTests.\(UUID().uuidString)"
    private let defaults: UserDefaults
    private let pair = Moment(shots: [shot("a"), shot("b")])
    private let other = Moment(shots: [shot("c"), shot("d")])

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    deinit { defaults.removePersistentDomain(forName: suite) }

    @Test func newestFirstResumesProgressSavedInChronologicalOrder() {
        let completed = Moment(shots: [shot("a", date: 2), shot("b", date: 3)])
        ReviewProgress(defaults: defaults).complete(completed)
        let ordered = [other, completed].newestFirst()
        #expect(ordered.first?.id == "b")
        let resumed = ReviewHistory(moments: ordered, resuming: ReviewProgress(defaults: defaults))
        #expect(resumed.moments == [other])
    }

    @Test func freshReviewOmitsOnlyCompletedGroupsAndNeverRestoresPendingChoices() {
        let saved = ReviewProgress(defaults: defaults)
        let skipped = Moment(shots: [shot("e"), shot("f")])
        let unfinished = Moment(shots: [shot("g"), shot("h")])
        let all = [pair, other, skipped, unfinished]
        var review = ReviewHistory(moments: all, resuming: saved)
        review.keepAll(progress: saved)
        review.toggle("c")
        review.next(progress: saved)
        review.skip()
        let resumed = ReviewHistory(moments: all, resuming: ReviewProgress(defaults: defaults))
        #expect(resumed.moments == [other, skipped, unfinished])
        #expect(resumed.selected.isEmpty)
        let expanded = Moment(shots: pair.shots + [shot("new")])
        #expect(ReviewHistory(moments: [expanded], resuming: saved).current == expanded)
    }

    @Test func returningToACompletedGroupMakesDiscardedChoicesUnfinished() {
        let saved = ReviewProgress(defaults: defaults)
        var history = ReviewHistory(moments: [pair], resuming: saved)
        history.next(progress: saved)
        #expect(saved.isCompleted(pair))
        history.back(progress: saved)
        history.toggle("a")
        history.next(progress: saved)
        let resumed = ReviewHistory(moments: [pair], resuming: ReviewProgress(defaults: defaults))
        #expect(resumed.current == pair)
        #expect(resumed.selected.isEmpty)
    }

    @Test func confirmedDeletionSuppressesOnlyUnchangedSurvivors() {
        let saved = ReviewProgress(defaults: defaults)
        let original = Moment(shots: pair.shots + [shot("remove")])
        var history = ReviewHistory(moments: [original, other], resuming: saved)
        history.toggle("remove")
        history.next(progress: saved)
        #expect(!saved.hasSaved)
        history.didRemoveSelection(progress: saved)
        let resumed = ReviewHistory(moments: [pair, other], resuming: ReviewProgress(defaults: defaults))
        #expect(resumed.moments == [other])
        #expect(!saved.isCompleted(original))
    }

    @Test func reloadMatchesOnlyExactMembersRegardlessOfOrderOrSuggestions() {
        let progress = ReviewProgress(defaults: defaults)
        #expect(!progress.hasSaved)
        progress.complete(pair)
        let reloaded = ReviewProgress(defaults: defaults)
        let revised = Suggestion(photo: shot("a").photo, score: 93, reason: "Different", keeper: true)
        #expect(reloaded.isCompleted(Moment(shots: [shot("b"), revised])))
        #expect(!reloaded.isCompleted(other))
        #expect(!reloaded.isCompleted(Moment(shots: [shot("a"), shot("c")])))
        #expect(!reloaded.isCompleted(Moment(shots: pair.shots + [shot("c")])))
    }

    @Test func editsToAnyMemberRequireFreshReview() {
        let progress = ReviewProgress(defaults: defaults)
        progress.complete(pair)
        for changed in [shot("b", date: 2), shot("b", modified: 0), shot("b", width: 641),
                        shot("b", height: 481), shot("b", favorite: true),
                        shot("b", canDelete: false), shot("b", burst: "stack")] {
            #expect(!progress.isCompleted(Moment(shots: [shot("a"), changed])))
        }
        progress.complete(Moment(shots: [shot("a"), shot("b", modified: 2)]))
        #expect(!progress.isCompleted(Moment(shots: [shot("a"), shot("b", modified: 2.000001)])))
    }

    @Test func reopenIsSelectiveAndResetClearsSavedProgress() {
        let progress = ReviewProgress(defaults: defaults)
        progress.complete(pair)
        progress.complete(other)
        let reloaded = ReviewProgress(defaults: defaults)
        reloaded.reopen(pair)
        let reopened = ReviewProgress(defaults: defaults)
        #expect(!reopened.isCompleted(pair))
        #expect(reopened.isCompleted(other))
        reopened.reset()
        #expect(!reopened.hasSaved)
        #expect(!ReviewProgress(defaults: defaults).hasSaved)
        #expect(defaults.persistentDomain(forName: suite)?.isEmpty != false)
    }

    @Test func deletionSavesOnlyOneOpaqueDigestIdenticalToKeepingSurvivors() throws {
        let progress = ReviewProgress(defaults: defaults)
        let original = Moment(shots: pair.shots + [shot("deleted-asset")])
        progress.completeSurvivors(of: original, excluding: ["deleted-asset"])
        let reloaded = ReviewProgress(defaults: defaults)
        #expect(reloaded.isCompleted(pair))
        #expect(!reloaded.isCompleted(original))
        let stored = try #require(defaults.persistentDomain(forName: suite))
        #expect(stored.count == 1)
        let digest = try #require(stored.values.first as? Data)
        #expect(digest.count == 32)
        reloaded.reset()
        reloaded.complete(pair)
        reloaded.complete(pair)
        let kept = try #require(defaults.persistentDomain(forName: suite))
        #expect(kept.values.first as? Data == digest)
    }

    @Test func noCompletionForSingleOrEmptySurvivorsOrUnaffectedGroups() {
        let progress = ReviewProgress(defaults: defaults)
        progress.completeSurvivors(of: pair, excluding: ["a"])
        progress.completeSurvivors(of: pair, excluding: ["a", "b"])
        progress.completeSurvivors(of: other, excluding: ["a", "b"])
        #expect(!ReviewProgress(defaults: defaults).hasSaved)
    }
}
