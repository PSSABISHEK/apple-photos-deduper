import AppKit
import os
import Photos

enum OriginalResource {
    static func index(in types: [PHAssetResourceType]) -> Int? {
        guard let first = types.firstIndex(of: .photo), first == types.lastIndex(of: .photo) else {
            return nil
        }
        return first
    }

    static func byteCount(
        isolation: isolated (any Actor)? = #isolation,
        request: (PHAssetResourceRequestOptions, @escaping @Sendable (Data) -> Void,
                  @escaping @Sendable (Error?) -> Void) -> PHAssetResourceDataRequestID,
        cancel: @escaping @Sendable (PHAssetResourceDataRequestID) -> Void
    ) async throws -> Int64? {
        try Task.checkCancellation()
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = false
        // Only the final count crosses the stream; PhotoKit owns the chunks.
        let total = OSAllocatedUnfairLock<Int64?>(initialState: 0)
        let (stream, continuation) = AsyncThrowingStream<Int64, Error>.makeStream()
        let token = request(options, { data in
            total.withLock { count in
                guard let previous = count else { return }
                let (sum, overflow) = previous.addingReportingOverflow(Int64(data.count))
                count = overflow ? nil : sum
            }
        }, { error in
            if let error = error as NSError?, error.domain == PHPhotosErrorDomain {
                switch error.code {
                case PHPhotosError.accessUserDenied.rawValue:
                    return continuation.finish(throwing: LibraryError.permission)
                case PHPhotosError.accessRestricted.rawValue:
                    return continuation.finish(throwing: LibraryError.restricted)
                default: break
                }
            }
            if error == nil, let bytes = total.withLock({ $0 }), bytes > 0 {
                continuation.yield(bytes)
            }
            continuation.finish()
        })
        guard token != PHInvalidAssetResourceDataRequestID else { return nil }
        return try await withTaskCancellationHandler {
            var iterator = stream.makeAsyncIterator()
            let result = try await iterator.next()
            try Task.checkCancellation()
            return result
        } onCancel: {
            cancel(token)
        }
    }
}

enum ImageDelivery: Equatable {
    case wait, ready, cloud, failed, cancelled

    static func classify(hasImage: Bool, info: [AnyHashable: Any]?, network: Bool) -> Self {
        let error = info?[PHImageErrorKey] as? NSError
        if info?[PHImageCancelledKey] as? Bool == true { return .cancelled }
        let degraded = info?[PHImageResultIsDegradedKey] as? Bool == true
        if hasImage && !degraded && error == nil { return .ready }
        if !network && (info?[PHImageResultIsInCloudKey] as? Bool == true
            || (error?.domain == PHPhotosErrorDomain && error?.code == PHPhotosError.networkAccessRequired.rawValue)) {
            return .cloud
        }
        return degraded && error == nil ? .wait : .failed
    }
}

package actor SystemLibrary: PhotoLibrary {
    package init() {}

    package func access(request: Bool) async throws -> Access {
        if request && PHPhotoLibrary.authorizationStatus(for: .readWrite) == .notDetermined {
            _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        return try checkAccess()
    }

    private func checkAccess() throws -> Access {
        let access: Access
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .authorized: access = .full
        case .limited: access = .limited
        case .restricted: throw LibraryError.restricted
        case .denied, .notDetermined: throw LibraryError.permission
        @unknown default: throw LibraryError.unavailable
        }
        guard PHPhotoLibrary.shared().unavailabilityReason == nil else { throw LibraryError.unavailable }
        return access
    }

    private func options() -> PHFetchOptions {
        let options = PHFetchOptions()
        options.includeHiddenAssets = false
        options.includeAllBurstAssets = true
        return options
    }

    private func eligible(_ asset: PHAsset) -> Bool {
        asset.mediaType == .image && !asset.isHidden && !asset.mediaSubtypes.contains(.photoLive)
            && asset.playbackStyle == .image
    }

    private func snapshot(_ asset: PHAsset) -> Photo? {
        guard eligible(asset), let date = asset.creationDate else { return nil }
        return Photo(id: asset.localIdentifier, date: date, modified: asset.modificationDate,
                     width: asset.pixelWidth, height: asset.pixelHeight, favorite: asset.isFavorite,
                     canDelete: !asset.representsBurst && asset.burstIdentifier == nil && asset.canPerform(.delete),
                     burst: asset.burstIdentifier)
    }

    package func inventory() throws -> Inventory {
        _ = try checkAccess()
        let assets = PHAsset.fetchAssets(with: .image, options: options())
        var inventory = Inventory()
        for index in 0..<assets.count {
            try Task.checkCancellation()
            autoreleasepool {
                let asset = assets.object(at: index)
                if let photo = snapshot(asset) {
                    inventory.photos.append(photo)
                } else if eligible(asset) {
                    inventory.undated += 1
                }
            }
        }
        return inventory
    }

    private func fetch(_ ids: Set<String>) throws -> [PHAsset] {
        _ = try checkAccess()
        let options = options()
        // A newly hidden asset must not look like a successful deletion.
        options.includeHiddenAssets = true
        let result = PHAsset.fetchAssets(withLocalIdentifiers: Array(ids), options: options)
        return result.objects(at: IndexSet(integersIn: 0..<result.count))
    }

    private func snapshots(_ assets: [PHAsset]) throws -> [Photo] {
        try assets.map { asset in
            guard let photo = snapshot(asset) else { throw LibraryError.changed }
            return photo
        }
    }

    package func current(ids: Set<String>) throws -> [Photo] {
        try snapshots(fetch(ids))
    }

    package func originalByteCount(for photo: Photo) async throws -> Int64? {
        try Task.checkCancellation()
        guard let asset = try fetch([photo.id]).first, snapshot(asset) == photo else {
            throw LibraryError.changed
        }
        let resources = PHAssetResource.assetResources(for: asset)
        guard let index = OriginalResource.index(in: resources.map(\.type)) else { return nil }
        let manager = PHAssetResourceManager.default()
        let bytes = try await OriginalResource.byteCount { options, receive, finish in
            manager.requestData(for: resources[index], options: options,
                                dataReceivedHandler: receive, completionHandler: finish)
        } cancel: { manager.cancelDataRequest($0) }
        guard try current(ids: [photo.id]) == [photo] else { throw LibraryError.changed }
        return bytes
    }

    package func image(for photo: Photo, size: Int, network: Bool) async throws -> CGImage {
        try Task.checkCancellation()
        guard let asset = try fetch([photo.id]).first, snapshot(asset) == photo else {
            throw LibraryError.unreadable
        }
        let options = PHImageRequestOptions()
        options.version = .current
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .exact
        options.isNetworkAccessAllowed = network
        let target = CGSize(width: size, height: size)
        let stream = AsyncThrowingStream<CGImage, Error> { continuation in
            let token = PHImageManager.default().requestImage(
                for: asset, targetSize: target, contentMode: .aspectFit, options: options
            ) { @Sendable image, info in
                switch ImageDelivery.classify(hasImage: image != nil, info: info, network: network) {
                case .wait:
                    return
                case .cancelled:
                    continuation.finish(throwing: CancellationError())
                case .cloud:
                    continuation.finish(throwing: LibraryError.cloud)
                case .failed:
                    continuation.finish(throwing: LibraryError.unreadable)
                case .ready:
                    // PhotoKit's current rendered NSImage already incorporates rotation and edits.
                    guard let cg = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                        continuation.finish(throwing: LibraryError.unreadable)
                        return
                    }
                    continuation.yield(cg)
                    continuation.finish()
                }
            }
            continuation.onTermination = { reason in
                if case .cancelled = reason { PHImageManager.default().cancelImageRequest(token) }
            }
        }
        for try await image in stream {
            try Task.checkCancellation()
            return image
        }
        throw CancellationError()
    }

    package func delete(_ removal: Removal) async throws {
        let assets = try fetch(removal.ids)
        let selected = assets.filter { removal.selection.contains($0.localIdentifier) }
        try removal.validate(snapshots(assets), access: checkAccess())
        try Task.checkCancellation()
        do {
            try await PHPhotoLibrary.shared().performChanges { @Sendable in
                PHAssetChangeRequest.deleteAssets(selected as NSArray)
            }
        } catch let error as NSError where error.domain == PHPhotosErrorDomain
            && error.code == PHPhotosError.userCancelled.rawValue {
            throw CancellationError()
        }
    }
}
