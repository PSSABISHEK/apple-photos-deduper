import CoreGraphics
import Vision

enum AnalysisError: Error {
    case missingPrint, invalidImage
}

enum Analyzer {
    static func sample(_ photo: Photo, image: CGImage) throws -> Sample<VNFeaturePrintObservation> {
        let humans = VNDetectHumanRectanglesRequest()
        humans.revision = VNDetectHumanRectanglesRequestRevision2
        humans.upperBodyOnly = false
        let faces = VNDetectFaceCaptureQualityRequest()
        faces.revision = VNDetectFaceCaptureQualityRequestRevision3
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up)
        try handler.perform([humans])
        let subjects = (humans.results ?? [])
            .filter { $0.confidence >= 0.5 && $0.boundingBox.height >= 0.30 && $0.boundingBox.width >= 0.10 }
            .map(\.boundingBox)
            .sorted { $0.midX < $1.midX }
        let sharpness = try sharpness(image)
        var face: Face?
        do {
            try handler.perform([faces])
            if let results = faces.results, results.count == 1, let single = results.first,
               single.confidence >= 0.8, single.boundingBox.width >= 0.12,
               single.boundingBox.height >= 0.12, let quality = single.faceCaptureQuality,
               (0...1).contains(quality) {
                face = Face(bounds: single.boundingBox, quality: Double(quality))
            }
        } catch {
            // A failed optional face request must not lower a shot's rating.
            face = nil
        }
        var detail = Detail(sharpness: sharpness, face: face)
        let single = subjects.count == 1 ? subjects.first : nil
        if let bounds = face?.bounds ?? single,
           let value = try SubjectFocus.sharpness(in: image, bounds: bounds) {
            detail.focus = Focus(bounds: bounds, sharpness: value, isFace: face != nil)
        }
        return try sample(photo, handler: handler, detail: detail, subjects: subjects)
    }

    static func sample(_ photo: Photo, handler: VNImageRequestHandler, detail: Detail,
                       subjects: [CGRect]) throws -> Sample<VNFeaturePrintObservation> {
        func feature(in bounds: CGRect) throws -> VNFeaturePrintObservation {
            let request = VNGenerateImageFeaturePrintRequest()
            request.revision = VNGenerateImageFeaturePrintRequestRevision2
            request.regionOfInterest = bounds
            try handler.perform([request])
            guard let result = request.results?.first else { throw AnalysisError.missingPrint }
            return result
        }
        let frame = try feature(in: CGRect(x: 0, y: 0, width: 1, height: 1))
        // Inset the body boxes to reduce background at their edges. No face recognition.
        let foreground = try subjects.map { box in
            try Task.checkCancellation()
            return try feature(in: box.insetBy(dx: box.width * 0.12, dy: box.height * 0.05))
        }
        return Sample(photo: photo, detail: detail, print: frame, subjects: foreground)
    }

    static func distance(_ lhs: VNFeaturePrintObservation, _ rhs: VNFeaturePrintObservation) throws -> Float {
        var distance: Float = 0
        try lhs.computeDistance(&distance, to: rhs)
        guard distance.isFinite, distance >= 0 else { throw AnalysisError.missingPrint }
        return distance
    }

    // RMS Laplacian on a fixed long edge. Give the likely subject area extra weight.
    static func sharpness(_ image: CGImage) throws -> Double {
        let scale = 384.0 / Double(max(image.width, image.height))
        let width = max(3, Int((Double(image.width) * scale).rounded()))
        let height = max(3, Int((Double(image.height) * scale).rounded()))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let data = context.data else { throw AnalysisError.invalidImage }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        return withExtendedLifetime(context) {
            var energy = 0.0
            var total = 0.0
            for y in 1..<(height - 1) {
                for x in 1..<(width - 1) {
                    let i = y * width + x
                    let horizontal = Int(pixels[i - 1]) + Int(pixels[i + 1])
                    let vertical = Int(pixels[i - width]) + Int(pixels[i + width])
                    let value = horizontal + vertical - 4 * Int(pixels[i])
                    let central = abs(2 * x - width) < width / 2 && abs(2 * y - height) < height / 2
                    let weight = central ? 3.0 : 1.0
                    energy += weight * Double(value * value)
                    total += weight
                }
            }
            return (energy / total).squareRoot()
        }
    }
}
