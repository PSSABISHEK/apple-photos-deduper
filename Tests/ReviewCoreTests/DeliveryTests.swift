import Photos
import Testing
@testable import ReviewCore

@Test func degradedPreviewsNeverBecomeAnalysisInput() {
    let interim = [PHImageResultIsDegradedKey: true]
    #expect(ImageDelivery.classify(hasImage: true, info: interim, network: false) == .wait)
    #expect(ImageDelivery.classify(hasImage: true, info: nil, network: false) == .ready)
    #expect(ImageDelivery.classify(hasImage: false, info: nil, network: false) == .failed)
    let cancelled = [PHImageCancelledKey: true, PHImageResultIsDegradedKey: true]
    #expect(ImageDelivery.classify(hasImage: true, info: cancelled, network: false) == .cancelled)
}

@Test func distinguishesCloudOnlyFromDownloadFailure() {
    let offline = [PHImageResultIsInCloudKey: true, PHImageResultIsDegradedKey: true]
    #expect(ImageDelivery.classify(hasImage: true, info: offline, network: false) == .cloud)
    let required = NSError(domain: PHPhotosErrorDomain, code: PHPhotosError.networkAccessRequired.rawValue)
    #expect(ImageDelivery.classify(hasImage: false, info: [PHImageErrorKey: required], network: false) == .cloud)
    #expect(ImageDelivery.classify(hasImage: false, info: [PHImageErrorKey: required], network: true) == .failed)
}
