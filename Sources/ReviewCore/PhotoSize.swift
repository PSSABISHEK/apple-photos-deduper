import Foundation

package struct PhotoSize: Equatable, Sendable {
    package private(set) var count = 0
    package private(set) var unknownCount = 0
    package private(set) var knownBytes: Int64 = 0

    package init() {}

    package mutating func add(_ bytes: Int64?) {
        count = cappedSum(count, 1)
        guard let bytes, bytes > 0 else {
            unknownCount = cappedSum(unknownCount, 1)
            return
        }
        knownBytes = cappedSum(knownBytes, bytes)
    }

    package mutating func merge(_ other: PhotoSize) {
        count = cappedSum(count, other.count)
        unknownCount = cappedSum(unknownCount, other.unknownCount)
        knownBytes = cappedSum(knownBytes, other.knownBytes)
    }

    package var label: String {
        guard knownBytes > 0 else { return "Size unknown" }
        let size = knownBytes.formatted(.byteCount(style: .file))
        return unknownCount == 0 ? size : "\(size) known · \(unknownCount) unknown"
    }
}

private func cappedSum<T: FixedWidthInteger>(_ lhs: T, _ rhs: T) -> T {
    let (sum, overflow) = lhs.addingReportingOverflow(rhs)
    return overflow ? .max : sum
}
