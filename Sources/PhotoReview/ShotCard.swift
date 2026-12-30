import ReviewCore
import SwiftUI

struct ShotCard: View {
    let shot: Suggestion
    let number: Int
    let library: any PhotoLibrary
    let mode: ReviewMode
    let marked: Bool
    let toggle: () -> Void

    @State private var preview: CGImage?
    @State private var enlarged = false
    @State private var download = false
    @State private var failure: String?
    @State private var needsCloud = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Shot #\(number)").font(.headline)
                Text(shot.photo.date.formatted(date: .omitted, time: .standard))
                if shot.photo.favorite {
                    Image(systemName: "heart.fill").foregroundStyle(.pink).accessibilityLabel("Favorite")
                }
                Spacer()
                if shot.keeper {
                    Label("Suggested keeper", systemImage: "star.fill").foregroundStyle(.teal)
                }
            }
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(.black.opacity(0.85))
                if let preview {
                    Button { enlarged = true } label: {
                        image(preview).overlay(alignment: .bottomTrailing) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .padding(8).background(.thinMaterial, in: Circle()).padding()
                        }
                    }
                    .buttonStyle(.plain).help("Enlarge shot #\(number)")
                } else if let failure {
                    VStack {
                        Text(failure).foregroundStyle(.white)
                        if mode == .localFirst && needsCloud {
                            Button("Download preview from iCloud") { download = true }
                        }
                    }.padding()
                } else {
                    ProgressView().colorScheme(.dark)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            HStack(alignment: .firstTextBaseline) {
                Text("\(shot.score)").font(.largeTitle.bold()).monospacedDigit()
                Text("/ 100").foregroundStyle(.secondary)
                Spacer()
                Text("\(shot.photo.width) × \(shot.photo.height)").foregroundStyle(.secondary)
            }
            Text(shot.reason).frame(maxWidth: .infinity, minHeight: 38, alignment: .topLeading)
            Button(action: toggle) {
                Label(selectionLabel, systemImage: marked ? "checkmark.square.fill" : "square")
                    .frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .disabled(!marked && (preview == nil || !shot.photo.canDelete || shot.photo.burst != nil))
            .accessibilityValue(marked ? "Selected" : "Not selected")
        }
        .padding(14)
        .background(marked ? Color.red.opacity(0.1) : Color(nsColor: .controlBackgroundColor),
                    in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(marked ? Color.red : .clear, lineWidth: 2))
        .task(id: download) {
            failure = nil
            do {
                let image = try await mode.preview(for: shot.photo, in: library, download: download)
                try Task.checkCancellation()
                preview = image
            } catch {
                if !Task.isCancelled {
                    preview = nil
                    needsCloud = !download && (error as? LibraryError) == .cloud
                    failure = mode == .offlineOnly && needsCloud
                        ? "Preview no longer available offline. Deselect any pending shots in this group to skip it, or scan again."
                        : error.localizedDescription
                }
            }
        }
        .sheet(isPresented: $enlarged) {
            if let preview {
                VStack {
                    image(preview)
                    Button("Close") { enlarged = false }.keyboardShortcut(.cancelAction)
                }
                .padding()
                .frame(width: min(1200, (NSScreen.main?.visibleFrame.width ?? 1000) * 0.85),
                       height: min(920, (NSScreen.main?.visibleFrame.height ?? 800) * 0.85))
            }
        }
    }

    private var selectionLabel: String {
        if shot.photo.burst != nil { return "Burst frame · Review only" }
        if !shot.photo.canDelete { return "Read-only photo" }
        return marked ? "Deselect shot #\(number)" : "Select shot #\(number) for deletion"
    }

    private func image(_ cg: CGImage) -> some View {
        Image(decorative: cg, scale: 1).resizable().scaledToFit()
            .accessibilityLabel("Shot #\(number)")
    }
}
