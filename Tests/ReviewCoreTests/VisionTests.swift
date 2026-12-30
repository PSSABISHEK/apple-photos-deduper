import CoreImage
import Foundation
import Testing
import Vision
@testable import ReviewCore

struct VisionTests {
    private func photo(_ id: String, _ seconds: TimeInterval) -> Photo {
        Photo(id: id, date: Date(timeIntervalSinceReferenceDate: seconds), modified: nil,
              width: 640, height: 480, favorite: false, canDelete: true, burst: nil)
    }

    private func scene(shift: CGFloat = 0, flower: Bool = false) throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: 640, height: 480, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) {
            context.setFillColor(red: r, green: g, blue: b, alpha: 1)
        }
        let frame = CGRect(x: 0, y: 0, width: 640, height: 480)
        if flower {
            color(0.1, 0.4, 0.2)
            context.fill(frame)
            context.translateBy(x: 320, y: 240)
            color(1, 0.4, 0.6)
            for _ in 0..<12 {
                context.fillEllipse(in: CGRect(x: -48, y: 20, width: 96, height: 190))
                context.rotate(by: .pi / 6)
            }
            color(1, 0.8, 0.1)
            context.fillEllipse(in: CGRect(x: -75, y: -75, width: 150, height: 150))
        } else {
            color(0.5, 0.8, 1)
            context.fill(frame)
            context.translateBy(x: shift, y: 0)
            color(1, 0.8, 0.2)
            context.fillEllipse(in: CGRect(x: 420, y: 330, width: 100, height: 100))
            for (i, height) in [180, 260, 140, 360, 230, 120, 210, 290].enumerated() {
                let x = i * 80
                color(0.1, 0.2, 0.3)
                context.fill(CGRect(x: x, y: 0, width: 70, height: height))
                color(1, 0.9, 0.6)
                for y in stride(from: 10, to: height - 15, by: 30) {
                    for dx in [10, 30, 50] {
                        context.fill(CGRect(x: x + dx, y: y, width: 10, height: 15))
                    }
                }
            }
        }
        return try #require(context.makeImage())
    }

    private func blur(_ image: CGImage) throws -> CGImage {
        let input = CIImage(cgImage: image)
        let blurred = input.clampedToExtent().applyingGaussianBlur(sigma: 3)
        return try #require(CIContext().createCGImage(blurred, from: input.extent))
    }

    @Test func visionGroupsSimilarScenesAndFavorsSharpness() throws {
        let image = try scene()
        let sharp = try Analyzer.sample(photo("sharp", 0), image: image)
        let unrelated = try Analyzer.sample(photo("flower", 1), image: scene(flower: true))
        let blurred = try Analyzer.sample(photo("blur", 2), image: blur(image))
        let shifted = try Analyzer.sample(photo("shift", 3), image: scene(shift: 12))
        #expect(sharp.detail.sharpness > blurred.detail.sharpness)
        var builder = MomentBuilder(distance: Analyzer.distance)
        for sample in [sharp, unrelated, blurred, shifted] {
            try builder.append(sample)
        }
        let moments = builder.result()
        try #require(moments.map { $0.shots.map(\.id) } == [["sharp", "blur", "shift"]])
        let shots = moments[0].shots
        #expect(shots[1].score > shots[0].score)
        #expect(shots.allSatisfy { (0...100).contains($0.score) })
    }

    @Test func foregroundAppearanceCanVetoAnOtherwiseSimilarScene() throws {
        let background = try scene()
        let box = CGRect(x: 0.4, y: 0.08, width: 0.16, height: 0.45)
        func subject(_ patterned: Bool) throws -> Sample<VNFeaturePrintObservation> {
            let canvas = try #require(CGContext(data: nil, width: 640, height: 480, bitsPerComponent: 8,
                                                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            canvas.draw(background, in: CGRect(x: 0, y: 0, width: 640, height: 480))
            let rect = VNImageRectForNormalizedRect(box, 640, 480)
            canvas.setFillColor(red: 1, green: 0.9, blue: 0.8, alpha: 1)
            canvas.fill(rect)
            if patterned {
                canvas.setFillColor(red: 0.2, green: 0.1, blue: 0.5, alpha: 1)
                for y in stride(from: rect.minY, to: rect.maxY, by: 12) {
                    canvas.fill(CGRect(x: rect.minX, y: y, width: rect.width, height: 6))
                }
            }
            let image = try #require(canvas.makeImage())
            return try Analyzer.sample(photo(patterned ? "pattern" : "plain", 0),
                                       handler: VNImageRequestHandler(cgImage: image),
                                       detail: Detail(sharpness: 10, face: nil), subjects: [box])
        }
        let first = try subject(false)
        let second = try subject(true)
        #expect(try Analyzer.distance(first.print, second.print) <= MomentBuilder<VNFeaturePrintObservation>.limit)
        var builder = MomentBuilder(distance: Analyzer.distance)
        try builder.append(first)
        try builder.append(second)
        #expect(builder.result().isEmpty)
    }

    @Test func everyForegroundMustMatchAndMissingDetectionsAreNotWildcards() throws {
        var builder = MomentBuilder<Float> { abs($0 - $1) }
        for (id, subjects) in [("a", [Float(0.3)]), ("b", [0]), ("c", [0.6]), ("none", []),
                               ("two", [0.3, 0.5])] {
            var frame = sample(id)
            frame.subjects = subjects
            try builder.append(frame)
        }
        #expect(builder.result().map { $0.shots.map(\.id) } == [["a", "b"]])
    }

    @Test func comparableSubjectDetailOutweighsBackground() throws {
        let region = CGRect(x: 0.4, y: 0.1, width: 0.2, height: 0.6)
        func capture(_ id: String, background: Double, subject: Double, face: Bool) -> Sample<Float> {
            let focus = Focus(bounds: region, sharpness: subject, isFace: face)
            return Sample(photo: photo(id, 1), detail: Detail(sharpness: background, face: nil, focus: focus), print: 0)
        }
        let sharp = capture("sharp", background: 10, subject: 18, face: false)
        let blurry = capture("blurry", background: 20, subject: 2, face: false)
        let differentRegion = capture("face", background: 20, subject: 2, face: true)
        let result = try groups(sharp, blurry)
        #expect(result.first?.filter(\.keeper).map(\.id) == ["sharp"])
        #expect(result.first?.last?.reason.contains("subject") == true)
        let fallback = try groups(sharp, differentRegion)
        #expect(fallback.first?.filter(\.keeper).map(\.id) == ["face"])
    }

    private func sample(_ id: String, at seconds: TimeInterval = 0, feature: Float = 0,
                        sharpness: Double = 10, face: Face? = nil) -> Sample<Float> {
        Sample(photo: photo(id, seconds), detail: Detail(sharpness: sharpness, face: face), print: feature)
    }

    private func groups(_ samples: Sample<Float>...) throws -> [[Suggestion]] {
        var builder = MomentBuilder<Float> { abs($0 - $1) }
        for sample in samples { try builder.append(sample) }
        return builder.result().map(\.shots)
    }

    @Test func sixtySecondWindowIncludesBoundaryButDoesNotSlide() throws {
        let result = try groups(sample("a"), sample("b", at: 60), sample("c", at: 60.001),
                                sample("d", at: 61), sample("e", at: 121.02))
        #expect(result.map { $0.map(\.id) } == [["a", "b"], ["c", "d"]])
    }

    @Test func interleavedGroupsStayDisjointAndRequireEveryPairToMatch() throws {
        let chain = try groups(sample("a"), sample("b", feature: 0.4), sample("c", feature: 0.8))
        #expect(chain.map { $0.map(\.id) } == [["a", "b"]])

        // Both sides match the center, but not each other.
        let result = try groups(sample("center", feature: 0.4), sample("other", feature: 2),
                                sample("left", feature: 0), sample("right", feature: 0.8),
                                sample("other2", feature: 2), sample("right2", feature: 0.8))
        #expect(result.map { $0.map(\.id) } == [["center", "left"], ["other", "other2"], ["right", "right2"]])
    }

    @Test func sharpnessExtremesAndTies() throws {
        let result = try groups(sample("sharp"), sample("flat", sharpness: 0),
                                sample("tie1", feature: 2), sample("tie2", feature: 2))
        try #require(result.count == 2)
        #expect(result[0].map(\.score) == [0, 100])
        #expect(result[0].filter(\.keeper).map(\.id) == ["sharp"])
        #expect(result[1].allSatisfy { !$0.keeper && $0.score == 0 })
        let near = try groups(sample("first"), sample("second", sharpness: 9.7))
        let closeShots = try #require(near.first)
        #expect(closeShots.allSatisfy { !$0.keeper && $0.score < 8 })
    }

    @Test func faceQualityRequiresComparableEvidenceForEveryShot() throws {
        func face(_ x: CGFloat, quality: Double) -> Face {
            Face(bounds: CGRect(x: x, y: 0.3, width: 0.3, height: 0.3), quality: quality)
        }
        let high = sample("high", face: face(0.3, quality: 1))
        let low = sample("low", face: face(0.2, quality: 0))
        let pair = try groups(high, low)
        let shots = try #require(pair.first)
        #expect(shots.filter(\.keeper).map(\.id) == ["high"])
        #expect((shots.last?.score ?? 0) > 0)
        #expect(shots.last?.reason.contains("face") == true)

        // The third face overlaps the first sufficiently, but not the second.
        for third in [sample("missing"), sample("moved", face: face(0.4, quality: 0.5))] {
            let result = try groups(high, low, third)
            let tied = try #require(result.first)
            #expect(tied.count == 3)
            #expect(tied.allSatisfy { !$0.keeper && $0.score == 0 })
        }
    }
}
