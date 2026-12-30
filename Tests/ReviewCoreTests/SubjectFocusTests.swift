import CoreImage
import Testing
@testable import ReviewCore

struct SubjectFocusTests {
    private let subject = CGRect(x: 0.5, y: 0.125, width: 0.25, height: 0.25)

    private func scene(subjectInFocus: Bool) throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: 512, height: 384, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                             bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 512, height: 384))
        context.setFillColor(gray: 0, alpha: 1)
        for x in stride(from: 0, to: 512, by: 12) {
            context.fill(CGRect(x: x, y: 0, width: 6, height: 384))
        }
        let sharp = CIImage(cgImage: try #require(context.makeImage()))
        let soft = sharp.clampedToExtent().applyingGaussianBlur(sigma: 4)
        let region = CGRect(x: 256, y: 48, width: 128, height: 96)
        let foreground = (subjectInFocus ? sharp : soft).cropped(to: region)
        let scene = foreground.composited(over: subjectInFocus ? soft : sharp)
        return try #require(CIContext().createCGImage(scene, from: sharp.extent))
    }

    @Test func subjectFocusReversesBusyBackgroundPreference() throws {
        let focused = try scene(subjectInFocus: true)
        let blurred = try scene(subjectInFocus: false)
        #expect(try Analyzer.sharpness(focused) < Analyzer.sharpness(blurred))
        let focusedScore = try #require(try SubjectFocus.sharpness(in: focused, bounds: subject))
        let blurredScore = try #require(try SubjectFocus.sharpness(in: blurred, bounds: subject))
        #expect(focusedScore > blurredScore)
    }

    @Test func visionBoundsMeasureFromLowerLeft() throws {
        let image = try scene(subjectInFocus: true)
        let above = CGRect(x: 0.5, y: 0.625, width: 0.25, height: 0.25)
        let lower = try #require(try SubjectFocus.sharpness(in: image, bounds: subject))
        let upper = try #require(try SubjectFocus.sharpness(in: image, bounds: above))
        #expect(lower > upper)
    }

    @Test func boundsAreClippedBeforeCheckingSubjectSize() throws {
        let image = try scene(subjectInFocus: true)
        let clipped = CGRect(x: 0.5, y: 0, width: 0.25, height: 0.375)
        let outside = CGRect(x: 0.5, y: -0.125, width: 0.25, height: 0.5)
        let expected = try #require(try SubjectFocus.sharpness(in: image, bounds: clipped))
        #expect(try SubjectFocus.sharpness(in: image, bounds: outside) == expected)
        for invalid in [CGRect.zero, .infinite, subject.offsetBy(dx: 1, dy: 0),
                        CGRect(x: 0.99, y: 0, width: 0.25, height: 0.25),
                        CGRect(x: 0, y: 0, width: 0.25, height: 0.01)] {
            #expect(try SubjectFocus.sharpness(in: image, bounds: invalid) == nil)
        }
    }
}
