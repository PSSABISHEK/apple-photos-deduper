import os
import Photos
import Testing
@testable import ReviewCore

struct ResourceTests {
    @Test func selectsOnlyAnUnambiguousOriginal() {
        let others: [PHAssetResourceType] = [.alternatePhoto, .fullSizePhoto, .adjustmentBasePhoto,
                                              .adjustmentData, .photoProxy, .pairedVideo]
        #expect(OriginalResource.index(in: others) == nil)
        #expect(OriginalResource.index(in: others + [.photo]) == others.count)
        #expect(OriginalResource.index(in: [.photo] + others + [.photo]) == nil)
    }

    private func read(_ chunks: [Int], error: Error? = nil) async throws -> Int64? {
        try await OriginalResource.byteCount { options, receive, finish in
            #expect(!options.isNetworkAccessAllowed)
            for size in chunks { receive(Data(count: size)) }
            finish(error)
            return 1
        } cancel: { _ in Issue.record("Cancelled a completed request") }
    }

    @Test func countsOnlyCompleteNonemptyLocalStreams() async throws {
        #expect(try await read([13, 0, 42]) == 55)
        #expect(try await read([]) == nil)
        #expect(try await read([0]) == nil)
        #expect(try await read([13], error: CocoaError(.fileReadCorruptFile)) == nil)
        let cloud = NSError(domain: PHPhotosErrorDomain, code: PHPhotosError.networkAccessRequired.rawValue)
        #expect(try await read([13], error: cloud) == nil)
    }

    @Test func propagatesLostAccess() async {
        let denied = NSError(domain: PHPhotosErrorDomain, code: PHPhotosError.accessUserDenied.rawValue)
        let restricted = NSError(domain: PHPhotosErrorDomain, code: PHPhotosError.accessRestricted.rawValue)
        await #expect(throws: LibraryError.permission) { try await read([13], error: denied) }
        await #expect(throws: LibraryError.restricted) { try await read([], error: restricted) }
    }

    @Test func cancellationStopsThePendingRequestWithoutWaitingForCompletion() async {
        let started = AsyncStream<Void>.makeStream()
        let cancelled = OSAllocatedUnfairLock(initialState: [PHAssetResourceDataRequestID]())
        let task = Task {
            try await OriginalResource.byteCount { _, receive, _ in
                receive(Data(count: 13))
                started.continuation.finish()
                return 42
            } cancel: { id in cancelled.withLock { $0.append(id) } }
        }
        for await _ in started.stream {}
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(cancelled.withLock { $0 } == [42])
    }
}
