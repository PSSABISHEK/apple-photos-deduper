import CryptoKit
import Foundation

package final class ReviewProgress {
    private static let key = "completedMoments.v1"
    private let defaults: UserDefaults
    private var tokens: Set<Data> = []
    // Pack the fixed-width digests into one defaults value; index them once per launch.
    private var record = Data()

    package init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let size = SHA256.Digest.byteCount
        guard let data = defaults.data(forKey: Self.key), data.count.isMultiple(of: size) else { return }
        record = data
        for offset in stride(from: 0, to: data.count, by: size) {
            tokens.insert(data.subdata(in: offset..<(offset + size)))
        }
    }

    package var hasSaved: Bool { !tokens.isEmpty }

    package func isCompleted(_ moment: Moment) -> Bool {
        hasSaved && tokens.contains(token(for: moment))
    }

    package func complete(_ moment: Moment) {
        guard moment.shots.count >= 2 else { return }
        let digest = token(for: moment)
        guard tokens.insert(digest).inserted else { return }
        record.append(digest)
        defaults.set(record, forKey: Self.key)
    }

    package func completeSurvivors(of moment: Moment, excluding deleted: Set<String>) {
        let remaining = moment.shots.filter { !deleted.contains($0.id) }
        guard remaining.count < moment.shots.count else { return }
        reopen(moment)
        complete(Moment(shots: remaining))
    }

    package func reopen(_ moment: Moment) {
        guard hasSaved, tokens.remove(token(for: moment)) != nil else { return }
        guard hasSaved else { return reset() }
        record = tokens.reduce(into: Data()) { $0.append($1) }
        defaults.set(record, forKey: Self.key)
    }

    package func reset() {
        tokens.removeAll()
        record = Data()
        defaults.removeObject(forKey: Self.key)
    }

    private func token(for moment: Moment) -> Data {
        // Length-prefixed UTF-8 and exact date bits avoid delimiter and rounding collisions.
        var bytes = Data()
        func number(_ value: UInt64) {
            withUnsafeBytes(of: value.bigEndian) { bytes.append(contentsOf: $0) }
        }
        func string(_ value: String) {
            number(UInt64(value.utf8.count))
            bytes.append(contentsOf: value.utf8)
        }
        for photo in moment.shots.map(\.photo).sorted(by: { $0.id < $1.id }) {
            string(photo.id)
            number(photo.date.timeIntervalSinceReferenceDate.bitPattern)
            bytes.append(photo.modified == nil ? 0 : 1)
            if let modified = photo.modified { number(modified.timeIntervalSinceReferenceDate.bitPattern) }
            number(UInt64(photo.width))
            number(UInt64(photo.height))
            bytes.append(photo.favorite ? 1 : 0)
            bytes.append(photo.canDelete ? 1 : 0)
            bytes.append(photo.burst == nil ? 0 : 1)
            if let burst = photo.burst { string(burst) }
        }
        return Data(SHA256.hash(data: bytes))
    }
}
