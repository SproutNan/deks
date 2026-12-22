import Foundation

@main
struct WorkspaceSmoke {
    static func main() {
        func window(_ pinned: Bool = false) -> WindowRef {
            WindowRef(id: UUID(), bundleID: "test.browser", windowTitle: "same title",
                      matchRule: .exactTitle("same title"), isPinned: pinned)
        }
        func group(_ refs: [WindowRef]) -> Workspace {
            Workspace(id: UUID(), name: "测试", color: .green, assignedWindows: refs,
                      idleOptimization: false, lastActiveAt: Date())
        }
        let first = window(), second = window(), shared = window(true)
        let a = group([first]), b = group([second, shared]), empty = group([])
        let groups = [a, b, empty]
        precondition(WorkspacePolicy.visibleIDs(groups, active: a.id) == [first.id, shared.id])
        precondition(WorkspacePolicy.backgroundIDs(groups, active: a.id) == [second.id])
        precondition(WorkspacePolicy.visibleIDs(groups, active: empty.id) == [shared.id])
        precondition(WorkspacePolicy.backgroundIDs(groups, active: empty.id) == [first.id, second.id])
        var temporary = TemporaryWindows()
        let background = WorkspacePolicy.backgroundIDs(groups, active: a.id)
        for id in [first.id, shared.id, second.id, second.id] {
            temporary.borrow(id, from: background)
        }
        precondition(temporary.ids == [second.id])
        precondition(temporary.visible(groups, active: a.id) == [first.id, shared.id, second.id])
        precondition(WorkspaceMutations.owningWorkspaceIndex(of: second.id, in: groups) == 1)
        let generation = temporary.generation
        temporary.leave()
        precondition(generation != temporary.generation && temporary.ids.isEmpty)
        precondition(temporary.visible(groups, active: b.id) == [second.id, shared.id])
        temporary.borrow(second.id, from: background)
        temporary.retain([first.id])
        precondition(temporary.ids.isEmpty)
        let moved = WorkspaceMutations.moveWindowToFront(of: groups, windowID: shared.id,
            targetIndex: 0, fallbackRef: window())
        precondition(moved[0].assignedWindows.first?.isPinned == true)
        precondition(WorkspacePolicy.visibleIDs(moved, active: b.id) == [second.id, shared.id])
        let removed = WorkspaceMutations.removeWindow(second.id, from: moved)
        precondition(WorkspacePolicy.backgroundIDs(removed, active: a.id).isEmpty)
        precondition(WorkspacePolicy.step(nil, count: 0, reverse: false) == nil)
        precondition(WorkspacePolicy.step(nil, count: 2, reverse: true) == 1)
        precondition(WorkspacePolicy.step(0, count: 3, reverse: true) == 2)
        precondition(WorkspacePolicy.step(2, count: 3, reverse: false) == 0)
        precondition(WorkspacePolicy.step(0, count: 1, reverse: true) == 0)
        print("Workspace policy checks passed")
    }
}
