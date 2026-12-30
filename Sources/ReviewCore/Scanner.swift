import Foundation
import Vision

package enum Scanner {
    package static func scan(_ library: any PhotoLibrary, mode: ReviewMode = .localFirst,
                             retryCloud: Set<String> = [],
                             progress: @Sendable (Int, Int) async -> Void) async throws -> ScanResult {
        let access = try await library.access(request: true)
        try Task.checkCancellation()
        let inventory = try await library.inventory()
        let photos = inventory.photos.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
        var result = ScanResult(access: access, dated: photos.count, undated: inventory.undated, mode: mode)
        var builder = MomentBuilder(distance: Analyzer.distance)
        let span = MomentBuilder<VNFeaturePrintObservation>.span
        let candidates = photos.indices.filter { i in
            (i > 0 && photos[i].date.timeIntervalSince(photos[i - 1].date) <= span)
                || (i + 1 < photos.count && photos[i + 1].date.timeIntervalSince(photos[i].date) <= span)
        }
        await progress(0, candidates.count)
        for (offset, index) in candidates.enumerated() {
            try Task.checkCancellation()
            let photo = photos[index]
            do {
                let network = mode.allowsNetwork(requested: retryCloud.contains(photo.id))
                let image = try await library.image(for: photo, size: 640, network: network)
                try Task.checkCancellation()
                if mode == .offlineOnly {
                    _ = try await mode.preview(for: photo, in: library, download: false)
                    try Task.checkCancellation()
                }
                try autoreleasepool {
                    try builder.append(Analyzer.sample(photo, image: image))
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch LibraryError.cloud {
                result.cloud.insert(photo.id)
            } catch LibraryError.unreadable {
                result.failed += 1
            } catch let error as LibraryError {
                throw error
            } catch {
                result.failed += 1
            }
            await progress(offset + 1, candidates.count)
        }
        try Task.checkCancellation()
        guard try await library.access(request: false) == access else { throw LibraryError.changed }
        result.moments = builder.result().newestFirst()
        return result
    }
}
