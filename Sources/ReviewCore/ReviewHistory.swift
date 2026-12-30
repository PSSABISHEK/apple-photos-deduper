package struct ReviewHistory: Sendable {
    package let moments: [Moment]
    package private(set) var selected: Set<String> = []

    // Both stacks store original group numbers; the current group is pending.last.
    private var previous: [Int] = []
    private var pending: [Int]
    private var skipped: Set<Int> = []
    private var comparisons: [Int: (left: Int, right: Int)] = [:]

    package init(moments: [Moment], resuming progress: ReviewProgress? = nil) {
        self.moments = progress.map { saved in moments.filter { !saved.isCompleted($0) } } ?? moments
        pending = self.moments.indices.reversed()
    }

    package var index: Int { pending.last ?? moments.count }
    package var current: Moment? { pending.last.map { moments[$0] } }
    package var canGoBack: Bool { !previous.isEmpty }
    package var skippedCount: Int { skipped.count }
    package var left: Int { comparisons[index]?.left ?? 0 }
    package var right: Int { comparisons[index]?.right ?? 1 }
    package var affected: [Moment] { moments.filter(hasSelection) }

    private func hasSelection(_ moment: Moment) -> Bool {
        moment.shots.contains { selected.contains($0.id) }
    }

    package mutating func back(progress: ReviewProgress? = nil) {
        guard let last = previous.popLast() else { return }
        progress?.reopen(moments[last])
        skipped.remove(last)
        pending.append(last)
    }

    package mutating func next(progress: ReviewProgress? = nil) {
        guard let group = pending.popLast() else { return }
        if !hasSelection(moments[group]) { progress?.complete(moments[group]) }
        previous.append(group)
        if let upcoming = pending.last { skipped.remove(upcoming) }
    }

    package mutating func skip() {
        guard let current, !hasSelection(current) else { return }
        skipped.insert(index)
        next()
    }

    package mutating func keepAll(progress: ReviewProgress? = nil) {
        guard let current else { return }
        selected.subtract(current.shots.map(\.id))
        next(progress: progress)
    }

    package mutating func revisitSkipped() {
        guard pending.isEmpty, !skipped.isEmpty else { return }
        pending = skipped.sorted(by: >)
        skipped.removeAll()
        // Preserve earlier visits, but don't make Back land on the same group.
        if previous.last == pending.last { previous.removeLast() }
    }

    package mutating func swapSides() {
        guard let current, current.shots.count > 1 else { return }
        comparisons[index] = (right, left)
    }

    package mutating func compare(_ shotIndex: Int) {
        guard let current, current.shots.indices.contains(shotIndex), shotIndex != left else { return }
        comparisons[index] = (left, shotIndex)
    }

    package mutating func toggle(_ id: String) {
        guard let photo = current?.shots.first(where: { $0.id == id })?.photo,
              photo.canDelete, photo.burst == nil else { return }
        if !selected.insert(id).inserted { selected.remove(id) }
    }

    package mutating func didRemoveSelection(progress: ReviewProgress? = nil) {
        guard !selected.isEmpty else { return }
        let retired = Set(moments.indices.filter { hasSelection(moments[$0]) })
        // Removing the groups between two visits may make them consecutive.
        func remaining(_ visits: [Int]) -> [Int] {
            visits.reduce(into: []) { result, group in
                if !retired.contains(group), result.last != group { result.append(group) }
            }
        }
        pending = remaining(pending)
        previous = remaining(previous)
        if let upcoming = pending.last {
            skipped.remove(upcoming)
            if previous.last == upcoming { previous.removeLast() }
        }
        skipped.subtract(retired)
        for group in retired {
            progress?.completeSurvivors(of: moments[group], excluding: selected)
            comparisons[group] = nil
        }
        selected.removeAll()
    }
}
