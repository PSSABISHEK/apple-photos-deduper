import ReviewCore
import SwiftUI

@main
struct PhotoReviewApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Photo Review", id: "review") {
            ReviewWindow(library: SystemLibrary(), delegate: delegate)
                .frame(minWidth: 840, minHeight: 660)
                .tint(.teal)
        }
        .defaultSize(width: 1080, height: 810)
        .windowResizability(.contentMinSize)
    }
}

private final class AppDelegate: NSObject, NSApplicationDelegate {
    var pendingCount = 0
    var writing = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !writing else { return .terminateCancel }
        guard pendingCount > 0 else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Discard \(pendingCount) pending selections and quit?"
        alert.informativeText = "These choices have not been submitted to Photos."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Discard and quit")
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

private extension View {
    @ViewBuilder
    func protectPendingReview(_ protected: Bool) -> some View {
        if #available(macOS 15, *) {
            windowDismissBehavior(protected ? .disabled : .automatic)
        } else {
            interactiveDismissDisabled(protected)
        }
    }
}

private struct ReviewWindow: View {
    let library: any PhotoLibrary
    let delegate: AppDelegate
    @Environment(\.scenePhase) private var phase
    @AppStorage("offlineOnly") private var offlineOnly = false
    @State private var scanTask: Task<Void, Never>?
    @State private var progress = (done: 0, total: 0)
    @State private var result: ScanResult?
    @State private var history = ReviewHistory(moments: [])
    @State private var saved = ReviewProgress()
    @State private var confirmReset = false
    @State private var pending: BatchPreview?
    @State private var discard = false
    @State private var removed = PhotoSize()
    @State private var lastBatch: PhotoSize?
    @State private var notice: String?
    @State private var writing = false
    @State private var confirmRetry = false

    var body: some View {
        VStack(spacing: 0) {
            if let notice {
                Label(notice, systemImage: "exclamationmark.circle")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding().background(.orange.opacity(0.12))
            }
            if let lastBatch { deletionSummary(lastBatch) }
            if scanTask != nil {
                scanning
            } else if let result {
                summary(result)
                Divider()
                if let current = history.current {
                    PairReview(moment: current, library: library, mode: result.mode, history: $history)
                        .id(current.id)
                } else {
                    finished(result)
                }
                Divider()
                controls(result)
            } else {
                welcome
            }
        }
        .disabled(writing)
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: history.selected.count) { _, count in delegate.pendingCount = count }
        .onChange(of: writing) { _, busy in delegate.writing = busy }
        .protectPendingReview(writing || !history.selected.isEmpty)
        .sheet(item: $pending) { batch in
            BatchConfirmation(batch: batch, library: library, submit: submit) { error in
                if pending?.id == batch.id { invalidate(error) }
            }
            .id(batch.id)
        }

        .onDisappear { scanTask?.cancel() }
        .onChange(of: phase) { _, phase in
            guard phase == .active, let access = result?.access, !writing else { return }
            Task {
                do {
                    guard try await library.access(request: false) == access else { throw LibraryError.changed }
                } catch {
                    if !writing && scanTask == nil { invalidate(error) }
                }
            }
        }
        .alert("Retry missing photos with iCloud?", isPresented: $confirmRetry) {
            Button("Cancel", role: .cancel) {}
            Button("Download and rescan") {
                guard let result, result.mode == .localFirst else { return }
                scan(mode: result.mode, retry: result.cloud)
            }
        } message: {
            Text("Photos may download missing images using your internet connection. Analysis stays on this Mac. This restarts review and clears unconfirmed selections.")
        }
        .alert("Discard \(history.selected.count) pending selections?", isPresented: $discard) {
            Button("Cancel", role: .cancel) {}
            Button("Discard and finish", role: .destructive) { finishReview() }
        } message: {
            Text("Pending choices will be lost. No additional photos will be deleted.")
        }
        .alert("Reset saved review progress?", isPresented: $confirmReset) {
            Button("Cancel", role: .cancel) {}
            Button("Reset progress", role: .destructive) {
                saved.reset()
                saved = ReviewProgress()
            }
        } message: {
            Text("Your next scan will include previously reviewed groups. This does not change or restore any photos.")
        }
    }

    private var welcome: some View {
        VStack(spacing: 16) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 64)).foregroundStyle(.teal)
            Text("Find similar shots").font(.largeTitle.bold())
            Text("Compare still photos taken within a minute of each other. See which shots look less sharp, then choose what to keep.")
                .multilineTextAlignment(.center).font(.title3).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 14) {
                Label("Uses your System Photo Library. No separate sign-in.", systemImage: "photo.stack")
                Label("Analysis runs on this Mac.", systemImage: "lock")
                Label("Read & write access lets you confirm deletions. Nothing is preselected.", systemImage: "checkmark.shield")
            }
            .padding(20).background(.background, in: RoundedRectangle(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Offline only", isOn: $offlineOnly).toggleStyle(.switch)
                Text(offlineOnly
                     ? "Only compare photos with a local preview. No iCloud downloads or download prompts."
                     : "Start with local photos. You can choose to download missing images from iCloud later.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Button("Scan local photos") { scan(mode: offlineOnly ? .offlineOnly : .localFirst) }
                .buttonStyle(.borderedProminent).controlSize(.large)
            if saved.hasSaved {
                Text("Your next scan skips unchanged groups you already reviewed.")
                    .foregroundStyle(.secondary)
                Button("Reset review progress…") { confirmReset = true }
            }
        }
        .frame(maxWidth: 500).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var scanning: some View {
        VStack(spacing: 16) {
            if progress.total > 0 {
                Text("Comparing nearby shots").font(.title2.bold())
                ProgressView(value: Double(progress.done), total: Double(progress.total)).frame(width: 360)
                Text("\(progress.done) of \(progress.total) candidates").monospacedDigit()
            } else {
                ProgressView()
                Text("Checking access and finding nearby shots…")
            }
            Button("Cancel") { scanTask?.cancel() }.keyboardShortcut(.cancelAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func summary(_ result: ScanResult) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text(history.current != nil
                     ? "Group \(history.index + 1) of \(history.moments.count)"
                     : "\(history.moments.count) groups in this review")
                    .font(.title2.bold())
                if result.moments.count > history.moments.count {
                    Text("\(result.moments.count - history.moments.count) already reviewed · Reset available on the start screen")
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    if result.mode == .offlineOnly {
                        Label("Offline only", systemImage: "icloud.slash")
                    }
                    Text("\(result.dated) dated stills  ·  \(result.undated) undated  ·  \(result.cloud.count) skipped (need iCloud)  ·  \(result.failed) failed")
                }
                .foregroundStyle(.secondary).font(.callout)
                if result.access == .limited {
                    Text("Limited access: only photos shared with this app are included.").foregroundStyle(.orange)
                }
            }
            Spacer()
            if result.mode == .localFirst && !result.cloud.isEmpty {
                Button("Retry with iCloud…") { confirmRetry = true }
            }
            Button("Finish review") {
                if history.selected.isEmpty { finishReview() } else { discard = true }
            }
        }
        .padding().disabled(writing)
    }

    private func deletionSummary(_ latest: PhotoSize) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Deleted photo data", systemImage: "checkmark.circle.fill").font(.headline)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 24) { deletionAmounts(latest) }
                VStack(alignment: .leading) { deletionAmounts(latest) }
            }
            .monospacedDigit()
            Text("Original file sizes, not guaranteed space freed on this Mac or in iCloud.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal).padding(.vertical, 8)
        .background(.teal.opacity(0.1))
    }

    @ViewBuilder
    private func deletionAmounts(_ latest: PhotoSize) -> some View {
        Text("Last batch: \(latest.count) deleted · \(latest.label)")
        Text("Scan total: \(removed.count) deleted · \(removed.label)").bold()
    }

    private func finished(_ result: ScanResult) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle").font(.system(size: 44)).foregroundStyle(.teal)
            Text(result.moments.isEmpty ? "No similar groups found" :
                 history.moments.isEmpty ? "All groups already reviewed" : "End of review").font(.title.bold())
            if !history.selected.isEmpty {
                Text("Your choices are pending. Review the batch or go Back to make changes.")
            } else if removed.count == 0 {
                Text("No photos were deleted.")
            }
            if history.skippedCount > 0 {
                Button("Review skipped groups (\(history.skippedCount))") {
                    history.revisitSkipped()
                }
            }
            if history.selected.isEmpty { Button("Scan local photos again") { scan(mode: result.mode) } }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func controls(_ result: ScanResult) -> some View {
        HStack(spacing: 10) {
            Button("Back", systemImage: "chevron.left") { history.back(progress: saved) }
                .disabled(!history.canGoBack)
            if let current = history.current {
                let hasSelection = current.shots.contains { history.selected.contains($0.id) }
                Button("Skip") { history.skip() }.disabled(hasSelection)
                Button("Keep all") { history.keepAll(progress: saved) }
                    .help("Clear this group’s selections and move on")
                Button("Next") { history.next(progress: saved) }
                    .help(hasSelection ? "Keep these choices pending without deleting" : "Remember this group as reviewed")
            }
            Spacer()
            if writing {
                ProgressView().controlSize(.small)
                Text("Waiting for Photos…")
            } else {
                Text("\(history.selected.count) pending").monospacedDigit()
                Button("Review deletion…") {
                    pending = BatchPreview(history: history, access: result.access)
                }
                .buttonStyle(.borderedProminent)
                .disabled(history.selected.isEmpty)
            }
        }
        .controlSize(.large).padding(16)
    }

    private func submit(_ batch: MeasuredBatch, approved: Set<String>) {
        guard !writing, pending?.id == batch.preview.id else { return }
        pending = nil
        writing = true
        notice = nil
        Task {
            defer { writing = false }
            do {
                let verified = try await batch.confirm(in: library, history: history, approvedFullGroups: approved)
                lastBatch = verified
                removed.merge(verified)
                history.didRemoveSelection(progress: saved)
            } catch is CancellationError {
                notice = "Deletion cancelled. Your selections are still pending."
            } catch let error as LibraryError where error == .changed || error == .permission
                || error == .restricted || error == .unverified {
                invalidate(error)
            } catch {
                notice = "\(error.localizedDescription) No removals confirmed. Your selections are still pending."
            }
        }
    }

    private func finishReview() {
        pending = nil
        result = nil
        history = ReviewHistory(moments: [])
        notice = nil
    }

    private func scan(mode: ReviewMode, retry: Set<String> = []) {
        guard scanTask == nil, !writing else { return }
        confirmRetry = false
        finishReview()
        removed = PhotoSize()
        lastBatch = nil
        progress = (0, 0)
        scanTask = Task {
            defer { scanTask = nil }
            do {
                let report = try await ReviewCore.Scanner.scan(library, mode: mode, retryCloud: retry) { done, total in
                    await MainActor.run { progress = (done, total) }
                }
                try Task.checkCancellation()
                history = ReviewHistory(moments: report.moments, resuming: saved)
                result = report
            } catch is CancellationError {
                notice = "Scan cancelled. No photos were changed."
            } catch {
                invalidate(error)
            }
        }
    }

    private func invalidate(_ error: Error) {
        let count = history.selected.count
        finishReview()
        notice = error.localizedDescription + (count > 0 ? " Cleared \(count) pending selections for safety." : "")
    }
}
