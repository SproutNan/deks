import AppKit

// Optional private macOS API. No raw touches leave the callback and no
// system events are swallowed. Disable the feature if the framework is absent.
private typealias Device = UnsafeRawPointer
private typealias FrameCallback = @convention(c) (Device, UnsafeRawPointer?, Int32, Double, Int32) -> Void
private typealias Register = @convention(c) (Device, FrameCallback) -> Void
private typealias Start = @convention(c) (Device, Int32) -> Int32
private typealias Stop = @convention(c) (Device) -> Void
private typealias Create = @convention(c) () -> Unmanaged<CFArray>?

private final class SwipeInput: @unchecked Sendable {
    static let shared = SwipeInput()
    private let lock = NSLock()
    private var gestures = [UInt: SwipePolicy]()

    func clear() { lock.withLock { gestures.removeAll() } }

    func read(_ device: Device, _ raw: UnsafeRawPointer?, _ count: Int32, _ time: Double) {
        guard (0...32).contains(count) else { return }
        var fingers = 0
        var center = CGPoint.zero
        if let raw {
            for i in 0..<Int(count) {
                // 64-bit MTTouch layout: phase, normalized X and Y.
                let p = raw.advanced(by: i * 96)
                let phase = p.loadUnaligned(fromByteOffset: 20, as: Int32.self)
                guard phase == 3 || phase == 4 else { continue }
                fingers += 1
                if count == 3 {
                    let x = p.loadUnaligned(fromByteOffset: 32, as: Float.self)
                    let y = p.loadUnaligned(fromByteOffset: 36, as: Float.self)
                    guard (0...1).contains(x), (0...1).contains(y) else { return }
                    center.x += CGFloat(x) / 3
                    center.y += CGFloat(y) / 3
                }
            }
        }
        if fingers == 3 && count != 3 { fingers = 4 }
        let reverse = lock.withLock {
            gestures[UInt(bitPattern: device), default: SwipePolicy()].sample(
                count: fingers, center: center, time: time)
        }
        if let reverse {
            DispatchQueue.main.async { TrackpadSwipe.shared.cycle(reverse: reverse) }
        }
    }
}

private func receiveTouches(_ device: Device, _ data: UnsafeRawPointer?, _ count: Int32,
                            _ time: Double, _ frame: Int32) {
    SwipeInput.shared.read(device, data, count, time)
}

@MainActor
final class TrackpadSwipe {
    static let shared = TrackpadSwipe()
    static var enabled: Bool { UserDefaults.standard.bool(forKey: "deks.swipe") }
    static var fill: Bool { UserDefaults.standard.object(forKey: "deks.swipeFill") as? Bool ?? true }
    private let framework = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW)
    private var devices: CFArray?
    private var active = [Device]()
    private var cycles = [String: SwipeCycle]()

    func configure() {
        guard let framework,
              let create = dlsym(framework, "MTDeviceCreateList"),
              let register = dlsym(framework, "MTRegisterContactFrameCallback"),
              let unregister = dlsym(framework, "MTUnregisterContactFrameCallback"),
              let start = dlsym(framework, "MTDeviceStart"),
              let stop = dlsym(framework, "MTDeviceStop") else { return }
        for device in active {
            unsafeBitCast(unregister, to: Register.self)(device, receiveTouches)
            unsafeBitCast(stop, to: Stop.self)(device)
        }
        active.removeAll()
        devices = nil
        cycles.removeAll()
        SwipeInput.shared.clear()
        guard Self.enabled, WorkspaceManager.shared.isDeksCurrentlyEnabled, AXIsProcessTrusted(),
              let list = unsafeBitCast(create, to: Create.self)()?.takeRetainedValue() else { return }
        devices = list
        for i in 0..<CFArrayGetCount(list) {
            guard let device = CFArrayGetValueAtIndex(list, i) else { continue }
            unsafeBitCast(register, to: Register.self)(device, receiveTouches)
            if unsafeBitCast(start, to: Start.self)(device, 0) == 0 {
                active.append(device)
            } else {
                unsafeBitCast(unregister, to: Register.self)(device, receiveTouches)
            }
        }
        TelemetryManager.shared.record(event: "swipe_devices", metadata: ["count": String(active.count)])
    }

    func cycle(reverse: Bool) {
        let manager = WorkspaceManager.shared
        guard Self.enabled, !active.isEmpty, manager.isDeksCurrentlyEnabled,
              !manager.isManualOrganizationModeEnabled, NSEvent.pressedMouseButtons == 0,
              let id = manager.activeWorkspaceId,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }),
              let key = DisplayBindings.identity(screen)?.key else { return }
        let plan = DisplayBindings.shared.plan(active: id, groups: manager.workspaces)
        guard let display = plan.screens.first(where: { $0.id == key }),
              let group = manager.workspaces.first(where: { $0.id == plan.workspace(on: display) }) else { return }
        let tracker = WindowTracker.shared
        let layout = WindowLayoutManager.shared
        var targets = [UUID: WindowTracker.SessionWindow]()
        let candidates = group.assignedWindows.compactMap { ref -> UUID? in
            guard !ref.isPinned, let window = tracker.sessionWindows[ref.id] else { return nil }
            let elements = window.wholeApp ? tracker.applicationWindows(window.bundleID) : [window.axElement]
            guard let element = elements.first(where: { element in
                guard let frame = layout.currentFrame(of: element), plan.screen(for: frame)?.id == key,
                      frame.width > 50, frame.height > 50 else { return false }
                var full: CFTypeRef?
                _ = AXUIElementCopyAttributeValue(element, "AXFullScreen" as CFString, &full)
                return full as? Bool != true
            }) else { return nil }
            if window.wholeApp {
                // Focus an actual window on this screen, never an unrelated
                // frontmost window of the same app on another screen.
                var pid: pid_t = 0
                guard AXUIElementGetPid(element, &pid) == .success else { return nil }
                targets[ref.id] = WindowTracker.SessionWindow(id: ref.id, axElement: element,
                    pid: pid, bundleID: window.bundleID, appName: window.appName,
                    initialTitle: "", windowNumber: nil, cgWindowID: cgWindowIDForAXElement(element))
            } else {
                targets[ref.id] = window
            }
            return ref.id
        }
        var focused = tracker.getFrontmostSessionWindow()?.id
        if focused.map(candidates.contains) != true {
            // The keyboard focus can be on a different display.
            let stack = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                kCGNullWindowID) as? [[String: Any]] ?? []
            focused = stack.lazy.compactMap { info -> UUID? in
                guard let number = info[kCGWindowNumber as String] as? CGWindowID else { return nil }
                return targets.first { $0.value.cgWindowID == number }?.key
            }.first
        }
        let scope = key + group.id.uuidString
        guard let target = cycles[scope, default: SwipeCycle()].target(candidates,
            focused: focused, reverse: reverse),
              let window = targets[target] else { return }
        _ = tracker.showSessionWindow(window)
        if let app = NSRunningApplication(processIdentifier: window.pid) {
            if app.isHidden { app.unhide() }
            if #available(macOS 14.0, *) { app.activate() }
            else { app.activate(options: [.activateIgnoringOtherApps]) }
        }
        if Self.fill && tracker.sessionWindows[target]?.wholeApp == false { layout.fillForSwipe(window.axElement, frame: display.usable) }
        _ = tracker.focusAndRaiseSessionWindow(window)
    }
}
