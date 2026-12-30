import Foundation
import Testing
@testable import ReviewCore

struct PhotoSizeTests {
    @Test func usesDecimalFileUnits() {
        var size = PhotoSize()
        size.add(1_000)
        #expect(size.label == Int64(1_000).formatted(.byteCount(style: .file, allowedUnits: .kb)))
        size.add(2_399_000)
        #expect(size.label == Int64(2_400_000).formatted(.byteCount(style: .file, allowedUnits: .mb)))
        size.add(2_397_600_000)
        #expect(size.label == Int64(2_400_000_000).formatted(.byteCount(style: .file, allowedUnits: .gb)))
    }

    @Test func missingAndNonpositiveSizesAreNotZeroBytes() {
        var size = PhotoSize()
        #expect(size.label == "Size unknown")
        size.add(nil)
        size.add(0)
        size.add(-1)
        #expect(size.count == 3)
        #expect(size.unknownCount == 3)
        #expect(size.knownBytes == 0)
        #expect(size.label == "Size unknown")
    }

    @Test func mergesRunningTotalsWithoutLosingUnknownSizes() {
        var total = PhotoSize()
        total.add(400_000)
        var batch = PhotoSize()
        batch.add(2_000_000)
        batch.add(nil)
        total.merge(batch)
        #expect(total.count == 3)
        #expect(total.knownBytes == 2_400_000)
        #expect(total.unknownCount == 1)
        let known = Int64(2_400_000).formatted(.byteCount(style: .file))
        #expect(total.label == "\(known) known · 1 unknown")
        total.merge(batch)
        #expect(total.count == 5)
        #expect(total.knownBytes == 4_400_000)
        #expect(total.unknownCount == 2)
    }

    @Test func byteTotalsSaturateRatherThanWrap() {
        var size = PhotoSize()
        size.add(.max)
        size.add(1)
        #expect(size.knownBytes == .max)
        size.merge(size)
        #expect(size.knownBytes == .max)
        #expect(size.count == 4)
    }
}
