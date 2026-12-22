import AppKit

/// Read-only SkyLight snapshot. Never change the WindowServer's active space
/// directly: Dock owns the transition and the corresponding visibility changes.
@MainActor
enum SpaceSnapshot {
    private static let framework = dlopen(
        "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    private typealias Main = @convention(c) () -> Int32
    private typealias Copy = @convention(c) (Int32) -> Unmanaged<CFArray>?
    struct Display {
        let current: UInt64
        let spaces: [NativeSpace]
    }

    static func contains(_ space: UInt64, window: UInt32) -> Bool {
        typealias Membership = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
        guard let framework, let main = dlsym(framework, "SLSMainConnectionID"),
              let symbol = dlsym(framework, "SLSCopySpacesForWindows") else { return false }
        let connection = unsafeBitCast(main, to: Main.self)()
        let values = unsafeBitCast(symbol, to: Membership.self)(connection, 7,
            [NSNumber(value: window)] as CFArray)?.takeRetainedValue() as? [UInt64]
        return values == [space]
    }

    static func read() -> [String: Display] {
        guard let framework, let main = dlsym(framework, "SLSMainConnectionID"),
              let copy = dlsym(framework, "SLSCopyManagedDisplaySpaces") else { return [:] }
        let connection = unsafeBitCast(main, to: Main.self)()
        guard let rows = unsafeBitCast(copy, to: Copy.self)(connection)?.takeRetainedValue()
            as? [[String: Any]] else { return [:] }
        var result = [String: Display]()
        for row in rows {
            guard let key = row["Display Identifier"] as? String,
                  let active = row["Current Space"] as? [String: Any],
                  let current = active["id64"] as? UInt64,
                  let entries = row["Spaces"] as? [[String: Any]] else { continue }
            let list = entries.compactMap { item -> NativeSpace? in
                guard let id = item["id64"] as? UInt64, let type = item["type"] as? Int else { return nil }
                return NativeSpace(id: id, type: type, window: item["fs_wid"] as? UInt32,
                                   pid: item["pid"] as? Int32)
            }
            guard list.count == entries.count, list.contains(where: { $0.id == current }) else { continue }
            result[key] = Display(current: current, spaces: list)
        }
        return result
    }
}

@MainActor
final class SpaceNavigation {
    static let shared = SpaceNavigation()
    private var desktops = [String: UInt64]()
    private var navigating = false

    private func route(_ display: SpaceSnapshot.Display, key: String, group: Workspace) -> [UInt64] {
        let tracker = WindowTracker.shared
        var windows = Set<UInt32>(), apps = Set<Int32>()
        for ref in group.assignedWindows {
            if ref.managesApplication {
                apps.formUnion(tracker.instances(ref.bundleID).map(\.processIdentifier))
            } else if let session = tracker.sessionWindows[ref.id],
                      let number = session.cgWindowID ?? cgWindowIDForAXElement(session.axElement) {
                windows.insert(number)
            }
        }
        let owned = Set(group.assignedWindows.map(\.id))
        for item in display.spaces {
            if let id = tracker.rememberedRef(item), owned.contains(id), let wid = item.window {
                windows.insert(wid)
            }
        }
        // A browser title can change while Deks is stopped. Only infer a
        // missing pairing if there is no competing workspace or live owner.
        let groups = WorkspaceManager.shared.workspaces
        let known = Set(groups.flatMap(\.assignedWindows).compactMap { tracker.sessionWindows[$0.id]?.cgWindowID })
        let unclaimed = display.spaces.filter {
            $0.type == 4 && tracker.rememberedRef($0) == nil && $0.window.map(known.contains) == false
        }
        for item in unclaimed {
            guard let wid = item.window, let pid = item.pid,
                  let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier else { continue }
            let owners = Set(groups.filter { ws in
                ws.assignedWindows.contains {
                    $0.bundleID == bundle && tracker.sessionWindows[$0.id] == nil &&
                        DisplayBindings.shared.preferred($0.id) == key
                }
            }.map(\.id))
            let missing = group.assignedWindows.filter {
                $0.bundleID == bundle && tracker.sessionWindows[$0.id] == nil &&
                    DisplayBindings.shared.preferred($0.id) == key
            }
            if NativeSpace.canRecover(owners: owners, group: group.id, missing: missing.count,
                                      unmatched: unclaimed.filter { $0.pid == pid }.count) {
                windows.insert(wid)
            }
        }
        if display.spaces.contains(where: { $0.id == display.current && $0.type == 0 }) {
            desktops[key] = display.current
        }
        return NativeSpace.route(display.spaces, current: display.current, remembered: desktops[key],
                                 windows: windows, applications: apps)
    }

    func badgeTitle(key: String, group: Workspace, display: SpaceSnapshot.Display?) -> String {
        guard let display, display.spaces.contains(where: { $0.id == display.current && $0.type == 4 }),
              !route(display, key: key, group: group).contains(display.current) else { return group.displayName }
        let owner = WorkspaceManager.shared.workspaces.first {
            $0.id != group.id && route(display, key: key, group: $0).contains(display.current)
        }
        return group.displayName + " · 全屏归属 " + (owner?.displayName ?? "未匹配")
    }

    func count(key: String, group: Workspace) -> Int? {
        guard let display = SpaceSnapshot.read()[key] else { return nil }
        let allowed = route(display, key: key, group: group)
        return display.spaces.filter { $0.type == 4 && allowed.contains($0.id) }.count
    }

    func step(screen: NSScreen, key: String, group: Workspace, reverse: Bool) {
        guard !navigating, screen.frame.contains(NSEvent.mouseLocation),
              NSScreen.screens.count == 1 || NSScreen.screensHaveSeparateSpaces else { return }
        let before = SpaceSnapshot.read()
        guard let display = before[key], before.count == NSScreen.screens.count else { return }
        let allowed = route(display, key: key, group: group)
        guard allowed.count > 1 else { return }
        guard let target = NativeSpace.destination(allowed, current: display.current, reverse: reverse),
              let space = display.spaces.first(where: { $0.id == target }) else {
            report("no_destination", count: allowed.count)
            return
        }

        let method: String
        if let offset = NativeSpace.adjacentOffset(display.spaces, current: display.current, target: target) {
            // macOS routes Move Left/Right a Space to the screen under the pointer.
            guard moveOne(offset, screen: screen) else {
                report("shortcut_unavailable", count: allowed.count)
                return
            }
            method = "adjacent"
        } else {
            // Never walk through excluded Spaces or open the all-screen overview.
            guard raiseExactWindow(space, screen: screen, group: group) else {
                report("no_direct_window", count: allowed.count)
                return
            }
            method = "direct"
        }
        navigating = true
        Task { @MainActor in
            defer { self.navigating = false }
            try? await Task.sleep(for: .milliseconds(560))
            let after = SpaceSnapshot.read()
            let otherChanged = before.contains { id, value in
                id != key && after[id]?.current != value.current
            }
            let status = after[key]?.current == target ? method : "not_switched"
            report(otherChanged ? "other_screen_changed" : status, count: allowed.count)
        }
    }

    private func moveOne(_ offset: Int, screen: NSScreen) -> Bool {
        let left = offset < 0
        let code: CGKeyCode = left ? 123 : 124
        let shortcuts = UserDefaults.standard.persistentDomain(forName: "com.apple.symbolichotkeys")?[
            "AppleSymbolicHotKeys"] as? [String: [String: Any]]
        if let entry = shortcuts?[left ? "79" : "81"] {
            if entry["enabled"] as? Bool == false { return false }
            if let value = entry["value"] as? [String: Any], let params = value["parameters"] as? [Int] {
                guard params.count == 3, params[1] == Int(code),
                      params[2] == Int(CGEventFlags.maskControl.rawValue) else { return false }
            }
        }
        guard NSEvent.modifierFlags.intersection([.command,.option,.shift,.control]).isEmpty,
              let source = CGEventSource(stateID: .combinedSessionState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false),
              screen.frame.contains(NSEvent.mouseLocation) else { return false }
        for event in [down, up] {
            event.flags = [.maskControl, .maskSecondaryFn, .maskNumericPad]
            event.post(tap: .cghidEventTap)
        }
        return true
    }

    private func raiseExactWindow(_ space: NativeSpace, screen: NSScreen, group: Workspace) -> Bool {
        let tracker = WindowTracker.shared
        for ref in group.assignedWindows {
            guard let session = tracker.sessionWindows[ref.id] else { continue }
            let elements = session.wholeApp ? tracker.applicationWindows(ref.bundleID) : [session.axElement]
            for element in elements {
                guard let id = cgWindowIDForAXElement(element) else { continue }
                if space.type == 4 {
                    guard id == space.window else { continue }
                } else {
                    guard space.type == 0, SpaceSnapshot.contains(space.id, window: id) else { continue }
                }
                guard screen.frame.contains(NSEvent.mouseLocation) else { return false }
                return AXUIElementPerformAction(element, kAXRaiseAction as CFString) == .success
            }
        }
        return false
    }

    private func report(_ status: String, count: Int) {
        TelemetryManager.shared.record(event: "space_swipe", level: "debug",
            metadata: ["result": status, "spaces": String(count)])
    }
}
