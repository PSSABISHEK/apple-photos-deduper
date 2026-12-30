import CoreGraphics

enum SubjectFocus {
    static func sharpness(in image: CGImage, bounds: CGRect) throws -> Double? {
        guard !bounds.isInfinite, bounds.size.width > 0, bounds.size.height > 0,
              bounds.minX.isFinite, bounds.minY.isFinite,
              bounds.maxX.isFinite, bounds.maxY.isFinite else { return nil }
        let box = bounds.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !box.isEmpty else { return nil }

        // Vision starts at the lower left; CGImage crops start at the upper left.
        // Round inward so a thin strip of background can't supply a sharp edge.
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        let left = (box.minX * width).rounded(.up)
        let top = ((1 - box.maxY) * height).rounded(.up)
        let crop = CGRect(x: left, y: top,
                          width: (box.maxX * width).rounded(.down) - left,
                          height: ((1 - box.minY) * height).rounded(.down) - top)

        // Avoid magnifying a handful of pixels in the center-weighted measurement.
        guard crop.width >= 24, crop.height >= 24,
              let subject = image.cropping(to: crop) else { return nil }
        return try Analyzer.sharpness(subject)
    }
}
