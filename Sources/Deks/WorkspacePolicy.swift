import Foundation

enum WorkspacePolicy {
    static var localSwitch: Bool { UserDefaults.standard.object(forKey: "deks.localSwitch") as? Bool ?? true }
    static var isolation: Bool { UserDefaults.standard.object(forKey: "deks.isolation") as? Bool ?? true }

    static func visibleIDs(_ groups: [Workspace], active: UUID) -> [UUID] {
        let local = groups.first { $0.id == active }?.assignedWindows ?? []
        let shared = groups.filter { $0.id != active }.flatMap { $0.assignedWindows.filter(\.isPinned) }
        var seen = Set<UUID>()
        return (local + shared).map(\.id).filter { seen.insert($0).inserted }
    }

    static func backgroundIDs(_ groups: [Workspace], active: UUID) -> Set<UUID> {
        Set(groups.flatMap { $0.assignedWindows.map(\.id) }).subtracting(visibleIDs(groups, active: active))
    }

    static func step(_ current: Int?, count: Int, reverse: Bool) -> Int? {
        guard count > 0 else { return nil }
        guard let current else { return reverse ? count - 1 : 0 }
        return (current + (reverse ? count - 1 : 1)) % count
    }
}

/// Only connected, explicitly bound displays reserve a workspace.
struct DisplayPlan {
    struct Screen: Equatable {
        let id: String
        let name: String
        let builtIn: Bool
        let frame: CGRect
        let usable: CGRect
    }
    // A fullscreen transition changes visibleFrame, not the display layout.
    static func sameLayout(_ before: [Screen], _ after: [Screen]) -> Bool {
        guard before.count == after.count, before.first?.id == after.first?.id else { return false }
        return before.allSatisfy { old in
            after.contains { $0.id == old.id && $0.builtIn == old.builtIn && $0.frame == old.frame }
        }
    }

    let screens: [Screen]
    let bindings: [String: UUID]
    let active: UUID

    var fixed: [String: UUID] {
        var result = [String: UUID]()
        for screen in screens where !screen.builtIn { result[screen.id] = bindings[screen.id] }
        // With the lid closed, keep a switchable display if all are pinned.
        if result.count == screens.count, let first = screens.first { result[first.id] = nil }
        return result
    }


    var shown: Set<UUID> { Set(fixed.values).union([active]) }
    func workspace(on screen: Screen) -> UUID { fixed[screen.id] ?? active }

    func screen(for frame: CGRect) -> Screen? {
        let overlaps = screens.map { ($0, $0.frame.intersection(frame)) }
            .filter { !$0.1.isNull && !$0.1.isEmpty }
        return overlaps.max { $0.1.width * $0.1.height < $1.1.width * $1.1.height }?.0
    }

    func destination(for owner: UUID, frame: CGRect, preferred: String? = nil) -> Screen? {
        let choices = screens.filter { workspace(on: $0) == owner }
        if let preferred, let match = choices.first(where: { $0.id == preferred }) { return match }
        if let current = screen(for: frame), choices.contains(current) { return current }
        return choices.first(where: \.builtIn) ?? choices.first
    }

    func movedFrame(_ frame: CGRect, to target: Screen) -> CGRect {
        let from = screen(for: frame)?.usable ?? frame
        let to = target.usable
        let full = abs(frame.width - from.width) < 5 && abs(frame.height - from.height) < 5
        if full { return to }
        let w = min(frame.width, to.width), h = min(frame.height, to.height)
        let x = min(max(0, frame.minX - from.minX), max(0, to.width - w))
        let y = min(max(0, frame.minY - from.minY), max(0, to.height - h))
        return CGRect(x: to.minX + x, y: to.minY + y, width: w, height: h)
    }

    func background(_ groups: [Workspace]) -> Set<UUID> {
        Set(groups.filter { !shown.contains($0.id) }
            .flatMap { $0.assignedWindows.filter { !$0.isPinned }.map(\.id) })
    }

    /// A concrete focused window wins. Otherwise prefer a visible owner, then most recent.
    func dockTarget(bundle: String, focused: UUID?, groups: [Workspace], live: Set<UUID>) -> WindowRef? {
        let candidates = groups.sorted { a, b in
            let l = a.id == active ? 2 : (shown.contains(a.id) ? 1 : 0)
            let r = b.id == active ? 2 : (shown.contains(b.id) ? 1 : 0)
            return l == r ? a.lastActiveAt > b.lastActiveAt : l > r
        }.flatMap(\.assignedWindows).filter { $0.bundleID == bundle && live.contains($0.id) }
        return candidates.first { $0.id == focused } ?? candidates.first
    }
}
