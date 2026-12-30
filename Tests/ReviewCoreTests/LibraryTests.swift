import CoreGraphics
import Foundation
import Testing
@testable import ReviewCore

private func photo(_ id: String, at seconds: TimeInterval = 0,
                   edited: Bool = false, canDelete: Bool = true, burst: String? = nil) -> Photo {
    let date = Date(timeIntervalSince1970: seconds)
    return Photo(id: id, date: date, modified: edited ? date.addingTimeInterval(1) : nil,
                 width: 640, height: 480, favorite: false, canDelete: canDelete, burst: burst)
}

private func moment(_ photos: [Photo]) -> Moment {
    Moment(shots: photos.map {
        Suggestion(photo: $0, score: 0, reason: "", keeper: $0.id == "keep")
    })
}

private let group = [photo("keep"), photo("a"), photo("b")]
private let pair = [photo("c"), photo("d")]
private let batch = [moment(group), moment(pair)]
private let targets: Set<String> = ["a", "c"]

private actor FakeLibrary: PhotoLibrary {
    enum Write { case commit, fail, cancel, unchanged, wrongID, loseKeeper, editKeeper, unavailable, loseAccess }

    private var photos: [Photo]
    private let undated: Int
    private let initial: Result<Access, LibraryError>
    private let recheck: Result<Access, LibraryError>
    private let write: Write
    private(set) var accessRequests: [Bool] = []
    private(set) var imageRequests: [String] = []
    private(set) var imageSizes: [Int] = []
    private(set) var networkRequests: [String] = []
    private(set) var sizeRequests: [String] = []
    private(set) var reads: [Set<String>] = []
    private(set) var writes: [Set<String>] = []

    init(_ photos: [Photo] = group, undated: Int = 0,
         initial: Result<Access, LibraryError> = .success(.full),
         recheck: Result<Access, LibraryError> = .success(.full), write: Write = .commit) {
        self.photos = photos
        self.undated = undated
        self.initial = initial
        self.recheck = recheck
        self.write = write
    }

    func access(request: Bool) throws -> Access {
        accessRequests.append(request)
        if !writes.isEmpty && write == .loseAccess { return .limited }
        return try (request ? initial : recheck).get()
    }

    func inventory() -> Inventory {
        Inventory(photos: photos, undated: undated)
    }

    func image(for photo: Photo, size: Int, network: Bool) throws -> CGImage {
        imageRequests.append(photo.id)
        imageSizes.append(size)
        if network { networkRequests.append(photo.id) }
        switch photo.id {
        case "cloud" where !network: throw LibraryError.cloud
        case "preview-cloud" where size == 1600 && !network: throw LibraryError.cloud
        case "preview-missing" where size == 1600: throw LibraryError.unreadable
        case "preview-cancel" where size == 1600: throw CancellationError()
        case "missing": throw LibraryError.unreadable
        case "failed": throw CocoaError(.fileReadCorruptFile)
        default: break
        }
        let context = try #require(CGContext(data: nil, width: 640, height: 480, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(gray: 1, alpha: 1)
        context.fillEllipse(in: CGRect(x: 80, y: 100, width: 240, height: 290))
        return try #require(context.makeImage())
    }

    func originalByteCount(for photo: Photo) throws -> Int64? {
        sizeRequests.append(photo.id)
        guard photos.contains(photo) else { throw LibraryError.changed }
        switch photo.id {
        case "a": return 2_500_000
        default: return nil
        }
    }

    func current(ids: Set<String>) throws -> [Photo] {
        reads.append(ids)
        if !writes.isEmpty && write == .unavailable { throw LibraryError.unavailable }
        return photos.filter { ids.contains($0.id) }
    }

    func delete(_ removal: Removal) throws {
        writes.append(removal.selection)
        switch write {
        case .fail: throw LibraryError.unavailable
        case .cancel: throw CancellationError()
        case .unchanged, .unavailable: break
        case .wrongID: photos.removeAll { $0.id == "b" || $0.id == "c" }
        case .loseKeeper: photos.removeAll()
        case .editKeeper:
            photos.removeAll { removal.selection.contains($0.id) || $0.id == "keep" }
            photos.append(photo("keep", edited: true))
        case .commit, .loseAccess: photos.removeAll { removal.selection.contains($0.id) }
        }
    }
}

struct LibraryTests {
    @Test func freshScanReevaluatesCompletedGroupsWithNewAndEditedNeighbors() async throws {
        let suite = "ScanProgress.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let saved = ReviewProgress(defaults: defaults)
        let first = try await ReviewCore.Scanner.scan(FakeLibrary(pair)) { _, _ in }
        saved.complete(try #require(first.moments.first))
        let second = FakeLibrary(pair + [photo("neighbor", at: 35)])
        let revised = try await ReviewCore.Scanner.scan(second) { _, _ in }
        #expect(await second.imageRequests.count == 3)
        let review = ReviewHistory(moments: revised.moments, resuming: saved)
        #expect(review.current?.shots.count == 3)
        let edited = FakeLibrary([photo("c", edited: true), photo("d")])
        let fresh = try await ReviewCore.Scanner.scan(edited) { _, _ in }
        #expect(ReviewHistory(moments: fresh.moments, resuming: saved).current != nil)
        #expect(await second.writes.isEmpty)
        #expect(await edited.writes.isEmpty)
    }

    @Test func localScanAndExplicitCloudRetry() async throws {
        let library = FakeLibrary([photo("local", at: 1), photo("isolated", at: 600), photo("cloud"),
                                   photo("missing"), photo("failed")], undated: 3)
        let local = try await ReviewCore.Scanner.scan(library) { _, _ in }
        #expect(local.mode == .localFirst)
        #expect(local.dated == 5)
        #expect(local.undated == 3)
        #expect(local.failed == 2)
        #expect(local.cloud == ["cloud"])
        #expect(local.moments.isEmpty)
        #expect(await library.networkRequests.isEmpty)
        #expect(await library.sizeRequests.isEmpty)
        #expect(await library.imageRequests == ["cloud", "failed", "missing", "local"])

        let retry = try await ReviewCore.Scanner.scan(library, retryCloud: local.cloud) { _, _ in }
        #expect(await library.networkRequests == ["cloud"])
        #expect(await library.imageSizes == Array(repeating: 640, count: 8))
        #expect(retry.cloud.isEmpty)
        #expect(retry.failed == 2)
        #expect(retry.moments.map { $0.shots.map(\.id) } == [["local", "cloud"]])
        #expect(await library.writes.isEmpty)
    }

    @Test func offlineScanRequiresBothLocalImagesEvenWithRetryIDs() async throws {
        let photos = [photo("b", at: 4), photo("preview-cloud", at: 1), photo("a"),
                      photo("cloud", at: 2), photo("preview-missing", at: 3)]
        let library = FakeLibrary(photos)
        let result = try await ReviewCore.Scanner.scan(library, mode: .offlineOnly,
                                                       retryCloud: Set(photos.map(\.id))) { _, _ in }
        #expect(result.mode == .offlineOnly)
        #expect(result.cloud == ["cloud", "preview-cloud"])
        #expect(result.failed == 1)
        #expect(result.moments.map { $0.shots.map(\.id) } == [["b", "a"]])
        #expect(await library.imageRequests == ["a", "a", "preview-cloud", "preview-cloud", "cloud",
                                                "preview-missing", "preview-missing", "b", "b"])
        #expect(await library.imageSizes == [640, 1600, 640, 1600, 640, 640, 1600, 640, 1600])
        #expect(await library.networkRequests.isEmpty)
        #expect(await library.sizeRequests.isEmpty)
    }

    @Test func onlyExplicitLocalFirstPreviewCanDownload() async throws {
        let cloud = photo("cloud")
        let library = FakeLibrary([cloud])
        await #expect(throws: LibraryError.cloud) {
            try await ReviewMode.offlineOnly.preview(for: cloud, in: library, download: true)
        }
        await #expect(throws: LibraryError.cloud) {
            try await ReviewMode.localFirst.preview(for: cloud, in: library, download: false)
        }
        #expect(await library.networkRequests.isEmpty)
        _ = try await ReviewMode.localFirst.preview(for: cloud, in: library, download: true)
        #expect(await library.networkRequests == ["cloud"])
        #expect(await library.imageSizes == [1600, 1600, 1600])
    }

    @Test func scanAnalyzesChronologicallyButReturnsNewestMomentsAndShotsFirst() async throws {
        let library = FakeLibrary([photo("c", at: 600), photo("b", at: 1), photo("a"), photo("d", at: 601)])
        let result = try await ReviewCore.Scanner.scan(library) { _, _ in }
        #expect(await library.imageRequests == ["a", "b", "c", "d"])
        #expect(result.moments.map { $0.shots.map(\.id) } == [["d", "c"], ["b", "a"]])
    }

    @Test func cancellationDuringOfflinePreviewStopsScan() async {
        let library = FakeLibrary([photo("preview-cancel"), photo("local", at: 1)])
        await #expect(throws: CancellationError.self) {
            try await ReviewCore.Scanner.scan(library, mode: .offlineOnly) { _, _ in }
        }
        #expect(await library.imageRequests == ["preview-cancel", "preview-cancel"])
    }

    @Test func cancellationStopsScanBetweenImages() async {
        let library = FakeLibrary([photo("missing", at: 1), photo("local", at: 2)])
        let scan = Task {
            try await ReviewCore.Scanner.scan(library) { done, _ in
                if done == 1 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        await #expect(throws: CancellationError.self) { try await scan.value }
        #expect(await library.imageRequests == ["missing"])
    }

    @Test func restrictedAccessPreventsScan() async {
        let library = FakeLibrary(initial: .failure(.restricted))
        await #expect(throws: LibraryError.restricted) {
            try await ReviewCore.Scanner.scan(library) { _, _ in }
        }
        #expect(await library.imageRequests.isEmpty)
    }

    @Test func scanDiscardsResultsWhenAccessChanges() async {
        let library = FakeLibrary([photo("failed"), photo("missing")], recheck: .success(.limited))
        await #expect(throws: LibraryError.changed) {
            try await ReviewCore.Scanner.scan(library) { _, _ in }
        }
        #expect(await library.accessRequests == [true, false])
    }

    @Test(arguments: [Set<String>(), ["a"], ["a", "c", "unknown"], ["a", "c", "d"]])
    func invalidSelectionCannotBePrepared(selection: Set<String>) {
        #expect(throws: LibraryError.selection) {
            try Removal(moments: batch, selection: selection, access: .full)
        }
    }

    @Test(arguments: [[], [photo("c")], [photo("c"), photo("c")], [photo("c"), photo("a")]])
    func invalidOrOverlappingGroupsCannotBePrepared(second: [Photo]) {
        #expect(throws: LibraryError.selection) {
            try Removal(moments: [moment(group), moment(second)], selection: targets,
                        access: .full, approvedFullGroups: second.isEmpty ? [] : ["c"])
        }
    }

    @Test(arguments: [Set<String>(), ["keep"], ["c", "keep"], ["c", "unknown"]])
    func fullGroupApprovalsMustMatchExactly(approvals: Set<String>) {
        #expect(throws: LibraryError.selection) {
            try Removal(moments: batch, selection: ["a", "c", "d"], access: .full,
                        approvedFullGroups: approvals)
        }
    }

    @Test(arguments: [photo("a", canDelete: false), photo("a", burst: "burst")])
    func protectedTargetsCannotBeSelected(target: Photo) {
        #expect(throws: LibraryError.selection) {
            try Removal(moments: [moment(pair), moment([photo("keep"), target])],
                        selection: targets, access: .full)
        }
    }

    @Test func confirmationRequiresOriginalSelectionAndOrderedMoments() async throws {
        let library = FakeLibrary(group + pair)
        let removal = try Removal(moments: batch, selection: targets, access: .full)
        await #expect(throws: LibraryError.selection) {
            try await removal.confirm(in: library, reviewing: batch, selected: ["b", "c"])
        }
        await #expect(throws: LibraryError.selection) {
            try await removal.confirm(in: library, reviewing: batch.reversed(), selected: targets)
        }
        await #expect(throws: LibraryError.selection) {
            let changed = [moment(group), moment([photo("c"), photo("d", edited: true)])]
            return try await removal.confirm(in: library, reviewing: changed, selected: targets)
        }
        #expect(await library.reads.isEmpty)
        #expect(await library.writes.isEmpty)
    }

    @Test(arguments: [
        [photo("a"), photo("b")],
        [photo("keep"), photo("b")],
        [photo("keep"), photo("a"), photo("a")],
        [photo("keep", edited: true), photo("a"), photo("b")],
        [photo("keep"), photo("a", edited: true), photo("b")],
        [photo("keep"), photo("a", canDelete: false), photo("b")]
    ])
    func staleKeeperOrTargetPreventsWrite(fresh: [Photo]) async throws {
        let library = FakeLibrary(fresh + pair)
        let removal = try Removal(moments: batch, selection: targets, access: .full)
        await #expect(throws: LibraryError.changed) {
            try await removal.confirm(in: library, reviewing: batch, selected: targets)
        }
        #expect(await library.writes.isEmpty)
    }

    @Test func permissionLossPreventsWriteWithoutPrompting() async throws {
        let library = FakeLibrary(group + pair, recheck: .failure(.permission))
        let removal = try Removal(moments: batch, selection: targets, access: .full)
        await #expect(throws: LibraryError.permission) {
            try await removal.confirm(in: library, reviewing: batch, selected: targets)
        }
        #expect(await library.accessRequests == [false])
        #expect(await library.writes.isEmpty)
    }

    @Test func failedAndCancelledWritesPropagate() async throws {
        let removal = try Removal(moments: batch, selection: targets, access: .full)
        let failed = FakeLibrary(group + pair, write: .fail)
        let cancelled = FakeLibrary(group + pair, write: .cancel)
        await #expect(throws: LibraryError.unavailable) {
            try await removal.confirm(in: failed, reviewing: batch, selected: targets)
        }
        await #expect(throws: CancellationError.self) {
            try await removal.confirm(in: cancelled, reviewing: batch, selected: targets)
        }
        #expect(await failed.writes == [targets])
        #expect(await cancelled.writes == [targets])
    }

    @Test(arguments: [FakeLibrary.Write.unchanged, .wrongID, .loseKeeper, .editKeeper, .unavailable, .loseAccess])
    fileprivate func successfulWriteStillRequiresVerification(write: FakeLibrary.Write) async throws {
        let library = FakeLibrary(group + pair, write: write)
        let removal = try Removal(moments: batch, selection: targets, access: .full)
        await #expect(throws: LibraryError.unverified) {
            try await removal.confirm(in: library, reviewing: batch, selected: targets)
        }
        #expect(await library.writes == [targets])
    }

    @Test func sizeReviewReadsOnlySelectedOriginalsAndReturnsVerifiedBytes() async throws {
        var history = ReviewHistory(moments: batch)
        history.toggle("a")
        history.next()
        history.toggle("c")
        let library = FakeLibrary(group + pair)
        let preview = BatchPreview(history: history, access: .full)
        let measured = try await preview.measure(in: library) { _ in }
        #expect(await library.sizeRequests == ["a", "c"])
        #expect(await library.imageRequests.isEmpty)
        #expect(await library.writes.isEmpty)
        #expect(measured.sizes["a"]?.knownBytes == 2_500_000)
        #expect(measured.sizes["c"]?.unknownCount == 1)
        #expect(measured.total.count == 2)
        #expect(measured.total.knownBytes == 2_500_000)
        #expect(measured.total.unknownCount == 1)
        let verified = try await measured.confirm(in: library, history: history, approvedFullGroups: [])
        #expect(verified == measured.total)
        #expect(await library.writes == [targets])
        #expect(await library.sizeRequests == ["a", "c"])
    }

    @Test func cancelledSizeReviewStopsReadingAndNeverWrites() async {
        var history = ReviewHistory(moments: batch)
        history.toggle("a")
        history.toggle("b")
        let library = FakeLibrary(group)
        let preview = BatchPreview(history: history, access: .full)
        let task = Task {
            try await preview.measure(in: library) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await library.sizeRequests == ["a"])
        #expect(await library.writes.isEmpty)
    }

    @Test func unknownOriginalDoesNotBlockVerifiedDeletionOrInventBytes() async throws {
        var history = ReviewHistory(moments: [moment(pair)])
        history.toggle("c")
        let library = FakeLibrary(pair)
        let preview = BatchPreview(history: history, access: .full)
        let measured = try await preview.measure(in: library) { _ in }
        let verified = try await measured.confirm(in: library, history: history, approvedFullGroups: [])
        #expect(verified.count == 1)
        #expect(verified.unknownCount == 1)
        #expect(verified.label == "Size unknown")
        #expect(await library.writes == [["c"]])
    }

    @Test func measuredBatchRejectsChangedChoicesAndRequiresFreshFullGroupConsent() async throws {
        var history = ReviewHistory(moments: [moment(pair)])
        history.toggle("c")
        history.toggle("d")
        let library = FakeLibrary(pair)
        let preview = BatchPreview(history: history, access: .full)
        let measured = try await preview.measure(in: library) { _ in }
        await #expect(throws: LibraryError.selection) {
            try await measured.confirm(in: library, history: history, approvedFullGroups: [])
        }
        history.toggle("c")
        await #expect(throws: LibraryError.selection) {
            try await measured.confirm(in: library, history: history, approvedFullGroups: ["c"])
        }
        #expect(await library.writes.isEmpty)
    }

    @Test func sizeReviewAbortsOnStaleOriginalWithoutWriting() async {
        var history = ReviewHistory(moments: [moment(group)])
        history.toggle("a")
        let library = FakeLibrary([photo("a", edited: true)])
        let preview = BatchPreview(history: history, access: .full)
        await #expect(throws: LibraryError.changed) {
            try await preview.measure(in: library) { _ in }
        }
        #expect(await library.writes.isEmpty)
    }

    @Test func noDeletedBytesReturnedForFailedOrUnverifiedWrites() async throws {
        var history = ReviewHistory(moments: [moment(group)])
        history.toggle("a")
        let preview = BatchPreview(history: history, access: .full)
        let measured = try await preview.measure(in: FakeLibrary(group)) { _ in }
        let failed = FakeLibrary(group, write: .fail)
        let cancelled = FakeLibrary(group, write: .cancel)
        let unchanged = FakeLibrary(group, write: .unchanged)
        await #expect(throws: LibraryError.unavailable) {
            try await measured.confirm(in: failed, history: history, approvedFullGroups: [])
        }
        await #expect(throws: CancellationError.self) {
            try await measured.confirm(in: cancelled, history: history, approvedFullGroups: [])
        }
        await #expect(throws: LibraryError.unverified) {
            try await measured.confirm(in: unchanged, history: history, approvedFullGroups: [])
        }
    }

    @Test func reviewBatchStaysBoundToChoicesAcrossBackAndCancellation() async throws {
        let skipped = moment([photo("x"), photo("y")])
        var history = ReviewHistory(moments: [moment(group), skipped, moment(pair)])
        history.toggle("a")
        history.next()
        history.keepAll()
        history.toggle("c")
        history.toggle("d")
        history.next()
        let preview = BatchPreview(history: history, access: .full)
        #expect(preview.groups.map(\.number) == [1, 3])
        #expect(preview.fullGroups == ["c"])
        #expect(throws: LibraryError.selection) { try preview.removal(approvedFullGroups: []) }
        let approved = try preview.removal(approvedFullGroups: ["c"])
        let cancelled = FakeLibrary(group + pair, write: .cancel)
        await #expect(throws: CancellationError.self) {
            try await approved.confirm(in: cancelled, reviewing: history.affected, selected: history.selected)
        }
        history.back()
        #expect(history.selected == ["a", "c", "d"])
        history.toggle("d")
        let library = FakeLibrary(group + pair)
        await #expect(throws: LibraryError.selection) {
            try await approved.confirm(in: library, reviewing: history.affected, selected: history.selected)
        }
        #expect(await library.writes.isEmpty)
        let revised = BatchPreview(history: history, access: .full)
        #expect(revised.fullGroups.isEmpty)
        let removal = try revised.removal(approvedFullGroups: [])
        let count = try await removal.confirm(in: library, reviewing: history.affected, selected: history.selected)
        #expect(count == 2)
        #expect(await library.writes == [["a", "c"]])
        history.didRemoveSelection()
        history.back()
        #expect(history.current == skipped)
        #expect(!history.canGoBack)
    }

    @Test func removesMixedSelectionOnceAndChecksAllGroupsTwice() async throws {
        let library = FakeLibrary(pair + group + [photo("unrelated")])
        let selection: Set<String> = ["a", "c", "d"]
        let ids: Set<String> = ["keep", "a", "b", "c", "d"]
        let removal = try Removal(moments: batch, selection: selection, access: .full,
                                  approvedFullGroups: ["c"])
        let count = try await removal.confirm(in: library, reviewing: batch, selected: selection)
        #expect(count == 3)
        #expect(await library.writes == [selection])
        #expect(await library.reads == [ids, ids])
        #expect(await library.accessRequests == [false, false])
    }

    @Test func fullyApprovedBatchRequiresAllIDsGone() async throws {
        let all = Set((group + pair).map(\.id))
        let removal = try Removal(moments: batch, selection: all, access: .full,
                                  approvedFullGroups: ["keep", "c"])
        let library = FakeLibrary(group + pair)
        let count = try await removal.confirm(in: library, reviewing: batch, selected: all)
        #expect(count == 5)
        #expect(await library.writes == [all])
        #expect(await library.reads == [all, all])
        let partial = FakeLibrary(group + pair, write: .wrongID)
        await #expect(throws: LibraryError.unverified) {
            try await removal.confirm(in: partial, reviewing: batch, selected: all)
        }
    }
}
