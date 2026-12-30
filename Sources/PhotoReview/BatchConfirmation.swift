import ReviewCore
import SwiftUI

struct BatchConfirmation: View {
    let batch: BatchPreview
    let library: any PhotoLibrary
    let submit: (MeasuredBatch, Set<String>) -> Void
    let invalidated: (Error) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var approved: Set<String> = []
    @State private var measured: MeasuredBatch?
    @State private var checked = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Delete \(batch.selection.count) from Photos?").font(.title2.bold())
            if let measured {
                Text("Selected photo data: \(measured.total.label)")
                    .font(.headline).monospacedDigit()
            } else {
                ProgressView("Checking original sizes locally: \(checked) of \(batch.selection.count)",
                             value: Double(checked), total: Double(batch.selection.count))
            }
            Text("Original file sizes only. Unknown sizes are excluded. Actual space freed on this Mac or in iCloud may differ.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text("Only the shots listed below will be deleted. Cancel to change your selection.")
            if !batch.fullGroups.isEmpty {
                Label("Groups with no keeper need separate approval below.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(batch.groups, id: \.number) { group in
                        let moment = group.moment
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Group \(group.number)  ·  \(moment.shots[0].photo.date.formatted(date: .abbreviated, time: .omitted))")
                                .font(.headline)
                            ForEach(moment.shots.indices, id: \.self) { i in
                                let shot = moment.shots[i]
                                if batch.selection.contains(shot.id) {
                                    HStack {
                                        Label("Shot #\(i + 1)", systemImage: "trash")
                                        Text(shot.photo.date.formatted(date: .omitted, time: .standard))
                                        if shot.photo.favorite { Label("Favorite", systemImage: "heart.fill") }
                                        Spacer()
                                        if let size = measured?.sizes[shot.id] {
                                            Text(size.label).monospacedDigit()
                                        }
                                        Text("\(shot.score) / 100").foregroundStyle(.secondary)
                                    }
                                }
                            }
                            if batch.fullGroups.contains(moment.id) {
                                Toggle("Delete every shot in group \(group.number). None will remain.",
                                       isOn: approval(for: moment.id))
                                    .toggleStyle(.checkbox).foregroundStyle(.red)
                            }
                        }
                        .padding(12)
                        .background(.background, in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
            .frame(minHeight: 120, maxHeight: 240)
            Text("With iCloud Photos, deletions sync across your devices and affect other Shared Library participants. Recovery in Recently Deleted is normally limited to 30 days.")
                .fixedSize(horizontal: false, vertical: true)
            Text("Photo Review sends one request for this batch. macOS may ask you to confirm it.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Delete \(batch.selection.count)", role: .destructive) {
                    if let measured { submit(measured, approved) }
                }
                .disabled(measured == nil || approved != batch.fullGroups || batch.selection.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 600)
        .task(id: batch.id) {
            do {
                let measurement = try await batch.measure(in: library) { completed in
                    await MainActor.run { checked = completed }
                }
                try Task.checkCancellation()
                measured = measurement
            } catch {
                if !Task.isCancelled { invalidated(error) }
            }
        }
    }

    private func approval(for id: String) -> Binding<Bool> {
        Binding {
            approved.contains(id)
        } set: { value in
            if value { approved.insert(id) } else { approved.remove(id) }
        }
    }
}
