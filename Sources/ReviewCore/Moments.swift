import Foundation

package struct Photo: Identifiable, Equatable, Sendable {
    package let id: String
    package let date: Date
    package let modified: Date?
    package let width: Int
    package let height: Int
    package let favorite: Bool
    package let canDelete: Bool
    package let burst: String?
}

struct Face: Sendable {
    let bounds: CGRect
    let quality: Double

    func comparable(to other: Face) -> Bool {
        bounds.intersection(other.bounds).area >= 0.5 * max(bounds.area, other.bounds.area)
    }
}

private extension CGRect {
    var area: CGFloat { isNull ? 0 : width * height }
}

struct Detail {
    let sharpness: Double
    let face: Face?
    var focus: Focus?
}

struct Focus {
    let bounds: CGRect
    let sharpness: Double
    let isFace: Bool

    func comparable(to other: Focus) -> Bool {
        isFace == other.isFace &&
            bounds.intersection(other.bounds).area >= 0.4 * max(bounds.area, other.bounds.area)
    }
}

package struct Suggestion: Identifiable, Equatable, Sendable {
    package let photo: Photo
    package let score: Int
    package let reason: String
    package let keeper: Bool
    package var id: String { photo.id }
}

package struct Moment: Identifiable, Equatable, Sendable {
    package let shots: [Suggestion]
    package var id: String { shots[0].id }
}

extension Array where Element == Moment {
    func newestFirst() -> [Moment] {
        func precedes(_ lhs: Suggestion, _ rhs: Suggestion) -> Bool {
            if lhs.photo.date == rhs.photo.date { return lhs.id < rhs.id }
            return lhs.photo.date > rhs.photo.date
        }

        return map { Moment(shots: $0.shots.sorted(by: precedes)) }
            .sorted { precedes($0.shots[0], $1.shots[0]) }
    }
}

struct Sample<Print> {
    let photo: Photo
    let detail: Detail
    let print: Print
    var subjects: [Print] = []
}

struct MomentBuilder<Print> {
    static var span: TimeInterval { 60 }
    // Vision revision 2 distances are not interchangeable with revision 1.
    static var limit: Float { 0.6 }
    static var subjectLimit: Float { 0.56 }

    private struct Candidate {
        var samples: [Sample<Print>]
        var widest: Float = 0
    }

    private var active: [Candidate] = []
    private var finished: [Moment] = []
    let distance: (Print, Print) throws -> Float

    init(distance: @escaping (Print, Print) throws -> Float) {
        self.distance = distance
    }

    // Input is chronological. Retire old prints; only recommendations survive the window.
    mutating func append(_ sample: Sample<Print>) throws {
        while let first = active.first,
              sample.photo.date.timeIntervalSince(first.samples[0].photo.date) > Self.span {
            finish(active.removeFirst())
        }
        candidates: for index in active.indices {
            var widest = active[index].widest
            for member in active[index].samples {
                try Task.checkCancellation()
                guard member.subjects.count == sample.subjects.count else { continue candidates }
                widest = max(widest, try distance(member.print, sample.print))
                if widest > Self.limit { continue candidates }
                for (left, right) in zip(member.subjects, sample.subjects) {
                    let foreground = try distance(left, right)
                    guard foreground <= Self.subjectLimit else { continue candidates }
                    widest = max(widest, foreground)
                }
            }
            active[index].samples.append(sample)
            active[index].widest = widest
            return
        }
        active.append(Candidate(samples: [sample]))
    }

    mutating func result() -> [Moment] {
        for candidate in active { finish(candidate) }
        active.removeAll()
        return finished
    }

    private mutating func finish(_ group: Candidate) {
        guard group.samples.count > 1 else { return }
        let samples = group.samples
        let faces = samples.compactMap(\.detail.face)
        let useFaces = faces.count == samples.count && faces.allSatisfy { face in
            faces.allSatisfy { face.comparable(to: $0) }
        }
        let regions = samples.compactMap(\.detail.focus)
        let useRegion = regions.count == samples.count && regions.allSatisfy { region in
            regions.allSatisfy { region.comparable(to: $0) }
        }
        let sharpness = useRegion ? regions.map(\.sharpness) : samples.map(\.detail.sharpness)
        let peak = sharpness.max() ?? 0
        let faceWeight = useFaces ? 0.3 : 0
        let quality = samples.indices.map { index in
            (1 - faceWeight) * sharpness[index] / max(peak, 1)
                + faceWeight * (samples[index].detail.face?.quality ?? 0)
        }
        guard let best = quality.indices.max(by: { quality[$0] < quality[$1] }) else { return }
        let confidence = 1 - 0.3 * Double(group.widest / Self.limit)
        let scores = quality.map { min(100, Int((100 * confidence * (quality[best] - $0)).rounded())) }
        let clearWinner = scores.filter { $0 < 8 }.count == 1
        let strongest = samples[best].detail
        let shots = samples.indices.map { index in
            let detail = samples[index].detail
            let keeper = clearWinner && index == best
            var reasons: [String] = []
            if scores[index] < 8 {
                reasons.append(keeper ? "Strongest capture in this group." : "Too close to call.")
            } else {
                if sharpness[index] < sharpness[best] {
                    reasons.append(useRegion ? "Less detail on the subject." : "Less sharp than the strongest shot.")
                }
                if useFaces, let face = detail.face, let other = strongest.face,
                   face.quality < other.quality {
                    reasons.append("Lower face capture quality (pose, expression or focus).")
                }
            }
            return Suggestion(photo: samples[index].photo, score: scores[index],
                              reason: reasons.joined(separator: " "), keeper: keeper)
        }
        finished.append(Moment(shots: shots))
    }
}
