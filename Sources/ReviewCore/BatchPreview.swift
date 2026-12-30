import Foundation

package struct BatchPreview: Identifiable, Sendable {
    package let id = UUID()
    package let groups: [(number: Int, moment: Moment)]
    package let selection: Set<String>
    package let fullGroups: Set<String>
    private let access: Access

    package init(history: ReviewHistory, access: Access) {
        let selected = history.selected
        selection = selected
        self.access = access
        groups = history.moments.enumerated().compactMap { index, moment in
            moment.shots.contains { selected.contains($0.id) } ? (index + 1, moment) : nil
        }
        fullGroups = Set(groups.compactMap { group in
            group.moment.shots.allSatisfy { selected.contains($0.id) } ? group.moment.id : nil
        })
    }

    package func removal(approvedFullGroups: Set<String>) throws -> Removal {
        try Removal(moments: groups.map(\.moment), selection: selection, access: access,
                    approvedFullGroups: approvedFullGroups)
    }

    package func measure(in library: any PhotoLibrary,
                         progress: @Sendable (Int) async -> Void) async throws -> MeasuredBatch {
        var sizes: [String: PhotoSize] = [:]
        var total = PhotoSize()
        for group in groups {
            for shot in group.moment.shots where selection.contains(shot.id) {
                try Task.checkCancellation()
                guard sizes[shot.id] == nil, shot.photo.canDelete, shot.photo.burst == nil else {
                    throw LibraryError.selection
                }
                var size = PhotoSize()
                size.add(try await library.originalByteCount(for: shot.photo))
                sizes[shot.id] = size
                total.merge(size)
                await progress(sizes.count)
            }
        }
        try Task.checkCancellation()
        guard sizes.count == selection.count else { throw LibraryError.selection }
        return MeasuredBatch(preview: self, sizes: sizes, total: total)
    }
}

package struct MeasuredBatch: Sendable {
    package let preview: BatchPreview
    package let sizes: [String: PhotoSize]
    package let total: PhotoSize

    package func confirm(in library: any PhotoLibrary, history: ReviewHistory,
                         approvedFullGroups: Set<String>) async throws -> PhotoSize {
        let removal = try preview.removal(approvedFullGroups: approvedFullGroups)
        _ = try await removal.confirm(in: library, reviewing: history.affected, selected: history.selected)
        return total
    }
}
