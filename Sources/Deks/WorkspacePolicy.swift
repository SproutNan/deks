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
