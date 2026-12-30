import CoreGraphics
import Foundation

package enum Access: Sendable {
    case full, limited
}

package enum ReviewMode: Sendable {
    case localFirst, offlineOnly

    func allowsNetwork(requested: Bool) -> Bool {
        self == .localFirst && requested
    }

    package func preview(for photo: Photo, in library: any PhotoLibrary, download: Bool) async throws -> CGImage {
        try await library.image(for: photo, size: 1600, network: allowsNetwork(requested: download))
    }
}

package enum LibraryError: LocalizedError, Equatable {
    case permission, restricted, unavailable, cloud, unreadable, changed, selection, unverified

    package var errorDescription: String? {
        switch self {
        case .permission:
            "Allow Photos access in System Settings > Privacy & Security > Photos, then scan again."
        case .restricted:
            "Photos access is restricted on this Mac. Check Screen Time or device management settings."
        case .unavailable:
            "Open your System Photo Library in Photos, check that its drive is connected, and scan again."
        case .cloud:
            "This image needs an iCloud download."
        case .unreadable:
            "Photos could not provide a full-quality image."
        case .changed:
            "Photos or your access changed. Scan again to review the current images."
        case .selection:
            "Selection changed or is unsafe. Review your choices and confirm any groups with no photos left."
        case .unverified:
            "Could not verify the change. Check Photos before scanning again."
        }
    }
}

package struct Inventory: Sendable {
    package var photos: [Photo] = []
    package var undated = 0
}

package protocol PhotoLibrary: Sendable {
    func access(request: Bool) async throws -> Access
    func inventory() async throws -> Inventory
    func image(for photo: Photo, size: Int, network: Bool) async throws -> CGImage
    func originalByteCount(for photo: Photo) async throws -> Int64?
    func current(ids: Set<String>) async throws -> [Photo]
    func delete(_ removal: Removal) async throws
}

package struct ScanResult: Sendable {
    package let access: Access
    package let dated: Int
    package let undated: Int
    package let mode: ReviewMode
    package var cloud: Set<String> = []
    package var failed = 0
    package var moments: [Moment] = []
}

package struct Removal: Identifiable, Sendable {
    package let id = UUID()
    package let moments: [Moment]
    package let selection: Set<String>
    package let access: Access
    private let photos: [String: Photo]

    package init(moments: [Moment], selection: Set<String>, access: Access,
                 approvedFullGroups: Set<String> = []) throws {
        var photos: [String: Photo] = [:]
        var fullGroups: Set<String> = []
        for moment in moments {
            guard moment.shots.count >= 2 else { throw LibraryError.selection }
            var selected = 0
            for shot in moment.shots {
                guard photos.updateValue(shot.photo, forKey: shot.id) == nil else {
                    throw LibraryError.selection
                }
                if selection.contains(shot.id) {
                    guard shot.photo.canDelete, shot.photo.burst == nil else { throw LibraryError.selection }
                    selected += 1
                }
            }
            guard selected > 0 else { throw LibraryError.selection }
            if selected == moment.shots.count { fullGroups.insert(moment.id) }
        }
        guard !selection.isEmpty, selection.allSatisfy({ photos[$0] != nil }),
              fullGroups == approvedFullGroups else {
            throw LibraryError.selection
        }
        self.photos = photos
        self.moments = moments
        self.selection = selection
        self.access = access
    }

    var ids: Set<String> { Set(photos.keys) }

    func validate(_ fresh: [Photo], access: Access, excluding removed: Set<String> = []) throws {
        guard self.access == access, fresh.count == photos.count - removed.count else {
            throw LibraryError.changed
        }
        var seen: Set<String> = []
        for photo in fresh {
            guard !removed.contains(photo.id), seen.insert(photo.id).inserted,
                  photos[photo.id] == photo else { throw LibraryError.changed }
        }
    }

    package func confirm(in library: any PhotoLibrary, reviewing: [Moment],
                         selected: Set<String>) async throws -> Int {
        guard reviewing == moments, selected == selection else { throw LibraryError.selection }
        try Task.checkCancellation()
        let ids = self.ids
        let fresh = try await library.current(ids: ids)
        try await validate(fresh, access: library.access(request: false))
        try Task.checkCancellation()
        try await library.delete(self)
        do {
            let remaining = try await library.current(ids: ids)
            try await validate(remaining, access: library.access(request: false), excluding: selection)
        } catch {
            throw LibraryError.unverified
        }
        return selection.count
    }
}
