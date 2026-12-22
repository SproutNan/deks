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
        if display.spaces.contains(where: { $0.id == display.current && $0.type == 0 }) {
            desktops[key] = display.current
        }
        return NativeSpace.route(display.spaces, current: display.current, remembered: desktops[key],
                                 windows: windows, applications: apps)
    }

    func count(key: String, group: Workspace) -> Int? {
        guard let display = SpaceSnapshot.read()[key] else { return nil }
        let allowed = route(display, key: key, group: group)
        return display.spaces.filter { $0.type == 4 && allowed.contains($0.id) }.count
    }

    func step(screen: NSScreen, key: String, group: Workspace, reverse: Bool) {
        guard !navigating, let (_, screenID) = DisplayBindings.identity(screen),
              let display = SpaceSnapshot.read()[key] else { return }
        let allowed = route(display, key: key, group: group)
        guard let target = NativeSpace.destination(allowed, current: display.current, reverse: reverse),
              let space = display.spaces.first(where: { $0.id == target }) else {
            report("no_destination", count: allowed.count)
            return
        }
        navigating = true
        Task { @MainActor in
            defer { self.navigating = false }
            // AXRaise can switch directly to a native full screen, including
            // another window of the same application. Verify before falling back.
            if space.type == 4, let wid = space.window, let pid = space.pid,
               let app = NSRunningApplication(processIdentifier: pid),
               let bundle = app.bundleIdentifier,
               let element = WindowTracker.shared.applicationWindows(bundle).first(where: {
                   cgWindowIDForAXElement($0) == wid
               }) {
                if app.isHidden { app.unhide() }
                _ = AXUIElementPerformAction(element, kAXRaiseAction as CFString)
                try? await Task.sleep(for: .milliseconds(340))
            }
            guard let now = SpaceSnapshot.read()[key] else { return }
            if now.current == target { report("direct", count: allowed.count); return }
            guard now.current == display.current, valid(key, group.id, target) else { return }
            let ok = await selectInOverview(key: key, screenID: screenID, target: target, owner: group.id)
            report(ok ? "overview" : "not_switched", count: allowed.count)
        }
    }

    private func valid(_ key: String, _ owner: UUID, _ target: UInt64) -> Bool {
        let manager = WorkspaceManager.shared
        guard TrackpadSwipe.enabled, manager.isDeksCurrentlyEnabled,
              let active = manager.activeWorkspaceId,
              let screen = DisplayBindings.shared.screens.first(where: { $0.id == key }),
              DisplayBindings.shared.plan(active: active, groups: manager.workspaces).workspace(on: screen) == owner,
              let group = manager.workspaces.first(where: { $0.id == owner }),
              let display = SpaceSnapshot.read()[key] else { return false }
        return route(display, key: key, group: group).contains(target)
    }

    private func report(_ status: String, count: Int) {
        TelemetryManager.shared.record(event: "space_swipe", level: "debug",
            metadata: ["result": status, "spaces": String(count)])
    }

    private func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? T
    }

    private func child(_ parent: AXUIElement, _ id: String, screen: UInt32? = nil) -> AXUIElement? {
        let children: [AXUIElement] = attribute(parent, kAXChildrenAttribute) ?? []
        return children.first {
            let identifier: String? = attribute($0, kAXIdentifierAttribute)
            guard identifier == id else { return false }
            guard let screen else { return true }
            let display: UInt32? = attribute($0, "AXDisplayID")
            return screen == display
        }
    }

    // Select an existing thumbnail by its display and current ordinal.
    // Never send a relative arrow key, click a coordinate, or create/remove spaces.
    private func selectInOverview(key: String, screenID: UInt32, target: UInt64, owner: UUID) async -> Bool {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock")
            .first?.processIdentifier else { return false }
        let dock = AXUIElementCreateApplication(pid)
        let url = URL(fileURLWithPath: "/System/Applications/Mission Control.app")
        guard child(dock, "mc") == nil, NSWorkspace.shared.open(url) else { return false }
        try? await Task.sleep(for: .milliseconds(270))
        for _ in 0..<10 {
            if let mc = child(dock, "mc"),
               let screen = child(mc, "mc.display", screen: screenID),
               let spaces = child(screen, "mc.spaces"), let list = child(spaces, "mc.spaces.list"),
               let buttons: [AXUIElement] = attribute(list, kAXChildrenAttribute),
               let display = SpaceSnapshot.read()[key], buttons.count == display.spaces.count,
               let index = display.spaces.firstIndex(where: { $0.id == target }),
               valid(key, owner, target) {
                _ = AXUIElementPerformAction(buttons[index], kAXPressAction as CFString)
                try? await Task.sleep(for: .milliseconds(420))
                break
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        if child(dock, "mc") != nil { NSWorkspace.shared.open(url) }
        return SpaceSnapshot.read()[key]?.current == target
    }
}
