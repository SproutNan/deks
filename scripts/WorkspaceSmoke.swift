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
        func screen(_ id: String, x: CGFloat, builtin: Bool = false) -> DisplayPlan.Screen {
            let frame = CGRect(x: x, y: builtin ? 0 : -1080, width: 1920, height: 1080)
            return .init(id: id, name: "HP", builtIn: builtin, frame: frame,
                         usable: frame.insetBy(dx: 0, dy: 15))
        }
        let laptop = screen("internal", x: 0, builtin: true)
        let left = screen("left", x: -1039), right = screen("right", x: 881)
        let full = DisplayPlan.Screen(id: laptop.id, name: laptop.name, builtIn: true,
                                      frame: laptop.frame, usable: laptop.frame)
        precondition(DisplayPlan.sameLayout([laptop,left,right], [full,right,left]))
        precondition(!DisplayPlan.sameLayout([laptop,left,right], [full,right]))
        precondition(!DisplayPlan.sameLayout([laptop,left,right], [left,laptop,right]))
        precondition(!DisplayPlan.sameLayout([laptop,left,right], [full,screen("left", x: -1700),right]))
        let pins = [left.id: a.id, right.id: b.id]
        let plan = DisplayPlan(screens: [laptop, right, left], bindings: pins, active: empty.id)
        precondition(plan.shown == [a.id, b.id, empty.id])
        precondition(plan.background(groups).isEmpty)
        precondition(plan.workspace(on: left) == a.id && plan.workspace(on: right) == b.id)
        precondition(plan.destination(for: a.id, frame: laptop.frame) == left)
        let movedFrame = plan.movedFrame(laptop.usable, to: left)
        precondition(movedFrame == left.usable && plan.screen(for: movedFrame) == left)
        let replug = DisplayPlan(screens: [left, laptop, right], bindings: pins, active: empty.id)
        precondition(replug.fixed == plan.fixed)
        let unplug = DisplayPlan(screens: [laptop, right], bindings: pins, active: empty.id)
        precondition(unplug.background(groups) == [first.id])
        let same = DisplayPlan(screens: [laptop, left, right],
            bindings: [left.id: a.id, right.id: a.id], active: a.id)
        precondition(same.shown == [a.id] && same.background(groups) == [second.id])
        precondition(same.destination(for: a.id, frame: laptop.frame, preferred: right.id) == right)
        precondition(same.destination(for: a.id, frame: left.frame, preferred: "offline") == left)
        for screen in same.screens {
            precondition(same.destination(for: a.id, frame: screen.frame) == screen)
        }
        let closed = DisplayPlan(screens: [left, right], bindings: pins, active: empty.id)
        precondition(closed.workspace(on: left) == empty.id && closed.workspace(on: right) == b.id)
        let live: Set<UUID> = [first.id, second.id]
        precondition(unplug.dockTarget(bundle: first.bundleID, focused: first.id,
            groups: groups, live: live)?.id == first.id)
        precondition(unplug.dockTarget(bundle: first.bundleID, focused: nil,
            groups: groups, live: live)?.id == second.id)
        precondition(plan.dockTarget(bundle: "missing", focused: nil, groups: groups, live: live) == nil)
        precondition(WorkspaceMutations.owningWorkspaceIndex(of: second.id, in: groups) == 1)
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
        let app = WindowRef(id: UUID(), bundleID: first.bundleID, windowTitle: "整个应用",
                            matchRule: .appOnly(first.bundleID))
        let combined = WorkspaceMutations.assignApplication(app, to: empty.id, in: groups)
        precondition(combined[0].assignedWindows.isEmpty && combined[1].assignedWindows.isEmpty)
        precondition(combined[2].assignedWindows.map(\.id) == [app.id])
        let encoded = try! JSONEncoder().encode(combined)
        let restored = try! JSONDecoder().decode([Workspace].self, from: encoded)
        precondition(restored[2].assignedWindows[0].managesApplication)
        let reassigned = WorkspaceMutations.assignApplication(app, to: b.id, in: restored)
        precondition(reassigned[1].assignedWindows.map(\.id) == [app.id])
        precondition(reassigned[2].assignedWindows.isEmpty)
        let released = WorkspaceMutations.assignApplication(app, to: nil, in: reassigned)
        precondition(released.allSatisfy { $0.assignedWindows.isEmpty })
        let preserved = WorkspaceMutations.assignApplication(app, to: nil, in: groups)
        precondition(preserved[1].assignedWindows.map(\.id) == [second.id, shared.id])
        print("Workspace policy checks passed")
    }
}
