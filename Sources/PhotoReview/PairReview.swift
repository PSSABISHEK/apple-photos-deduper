import ReviewCore
import SwiftUI

struct PairReview: View {
    let moment: Moment
    let library: any PhotoLibrary
    let mode: ReviewMode
    @Binding var history: ReviewHistory

    private var shots: [Suggestion] { moment.shots }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text(shots[0].photo.date.formatted(date: .abbreviated, time: .standard)).font(.headline)
                Spacer()
                Text("Delete score: 0–100  ·  Higher means stronger reason to delete")
                    .foregroundStyle(.secondary)
            }
            if shots.count > 2 { navigation }
            HStack(spacing: 16) {
                card(history.left)
                card(history.right)
            }
            if shots.allSatisfy({ history.selected.contains($0.id) }) {
                Label("All shots selected. Deleting this group will leave no keeper.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        }
        .padding(18)
    }

    private var navigation: some View {
        HStack {
            Button("Swap sides", systemImage: "arrow.left.arrow.right") {
                history.swapSides()
            }
            Text("Compare with #\(history.left + 1):").foregroundStyle(.secondary)
            ScrollView(.horizontal) {
                HStack {
                    ForEach(shots.indices, id: \.self) { i in
                        Button {
                            history.compare(i)
                        } label: {
                            HStack {
                                Text("#\(i + 1)")
                                if history.selected.contains(shots[i].id) {
                                    Image(systemName: "trash.fill").foregroundStyle(.red)
                                } else if shots[i].keeper {
                                    Image(systemName: "star.fill").foregroundStyle(.teal)
                                }
                            }
                        }
                        .disabled(i == history.left)
                        .background(i == history.right ? Color.teal.opacity(0.35) : .clear, in: Capsule())
                    }
                }
                .padding(2)
            }
        }
    }

    private func card(_ i: Int) -> some View {
        let shot = shots[i]
        return ShotCard(shot: shot, number: i + 1, library: library, mode: mode, marked: history.selected.contains(shot.id)) {
            history.toggle(shot.id)
        }
        .id(shot.id)
    }
}
