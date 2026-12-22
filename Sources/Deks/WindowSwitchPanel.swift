import AppKit

/// The tap runs on the main run loop. Never do AX queries or rendering in its callback.
@MainActor
final class WindowSwitchPanel {
    static let shared = WindowSwitchPanel()
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var capturing = false
    private var group: UUID?
    private var ids: [UUID] = []
    private var index: Int?
    private var overlay: NSPanel?
    private var recent: UUID?

    func configure() {
        cancel()
        if let tap { CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        guard WorkspacePolicy.localSwitch, WorkspaceManager.shared.isDeksCurrentlyEnabled else { return }
        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
            options: .defaultTap, eventsOfInterest: CGEventMask(mask), callback: { _, type, event, _ in
                let eat = MainActor.assumeIsolated {
                    WindowSwitchPanel.shared.consume(type, event)
                }
                return eat ? nil : Unmanaged.passUnretained(event)
            }, userInfo: nil) else {
            TelemetryManager.shared.record(event: "workspace_switch_tap_unavailable", level: "warning")
            return
        }
        tap = port
        source = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        TelemetryManager.shared.record(event: "workspace_switch_tap_ready")
    }

    private func consume(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            cancel()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        if type == .flagsChanged {
            if capturing && !event.flags.contains(.maskCommand) {
                capturing = false
                DispatchQueue.main.async { self.commit() }
            }
            return false
        }
        let key = event.getIntegerValueField(.keyboardEventKeycode)
        if capturing && key == 53 {
            capturing = false
            DispatchQueue.main.async { self.dismiss() }
            return true
        }
        guard key == 48, event.flags.contains(.maskCommand),
              event.flags.intersection([.maskAlternate, .maskControl]).isEmpty else { return false }
        let manager = WorkspaceManager.shared
        guard manager.isDeksCurrentlyEnabled, let active = manager.activeWorkspaceId else { return false }
        // Do not trap the user in an empty workspace.
        guard capturing || manager.allShownWindowIDs(active: active)
            .contains(where: { WindowTracker.shared.sessionWindows[$0] != nil }) else { return false }
        let reverse = event.flags.contains(.maskShift)
        capturing = true
        DispatchQueue.main.async { self.advance(active: active, reverse: reverse) }
        return true
    }

    func cancel() {
        capturing = false
        dismiss()
    }

    private func dismiss() {
        overlay?.orderOut(nil)
        ids = []
        group = nil
        index = nil
    }

    private func advance(active: UUID, reverse: Bool) {
        let manager = WorkspaceManager.shared
        guard manager.activeWorkspaceId == active, manager.isDeksCurrentlyEnabled else { cancel(); return }
        guard let active = group ?? manager.focusedWorkspaceId else { return }
        let tracker = WindowTracker.shared
        if group != active {
            group = active
            ids = manager.visibleWindowIDs(active: active)
                .filter { tracker.sessionWindows[$0] != nil }
            let current = tracker.getFrontmostSessionWindow()?.id
            for id in [recent, current].compactMap({ $0 }) {
                if let i = ids.firstIndex(of: id) { ids.insert(ids.remove(at: i), at: 0) }
            }
            index = current.flatMap { ids.firstIndex(of: $0) }
            recent = current
        }
        index = WorkspacePolicy.step(index, count: ids.count, reverse: reverse)
        render(name: manager.workspaces.first { $0.id == active }?.displayName ?? "Deks")
    }

    private func commit() {
        defer { dismiss() }
        let manager = WorkspaceManager.shared
        guard let group, manager.isShown(group), manager.isDeksCurrentlyEnabled,
              let index, ids.indices.contains(index),
              manager.visibleWindowIDs(active: group).contains(ids[index]),
              let window = WindowTracker.shared.sessionWindows[ids[index]] else { return }
        _ = WindowTracker.shared.showSessionWindow(window)
        if let app = NSRunningApplication(processIdentifier: window.pid) {
            if app.isHidden { app.unhide() }
            if #available(macOS 14.0, *) { app.activate() }
            else { app.activate(options: [.activateIgnoringOtherApps]) }
        }
        _ = WindowTracker.shared.focusAndRaiseSessionWindow(window)
    }

    private func render(name: String) {
        guard let frame = NSScreen.main?.visibleFrame else { return }
        let count = min(ids.count, 7)
        let start = min(max((index ?? 0) - 3, 0), ids.count - count)
        let width = min(520, frame.width - 20), height = CGFloat(58 + 54 * count)
        let rect = NSRect(x: frame.midX-width/2, y: frame.midY-height/2, width: width, height: height)
        let panel = overlay ?? NSPanel(contentRect: rect, styleMask: [.borderless,.nonactivatingPanel],
                                      backing: .buffered, defer: false)
        overlay = panel
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.hasShadow = true
        panel.setFrame(rect, display: false)
        let view = NSVisualEffectView(frame: NSRect(origin: .zero, size: rect.size))
        view.material = .hudWindow
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        view.wantsLayer = true
        view.layer?.cornerRadius = 18
        view.layer?.masksToBounds = true
        func label(_ text: String, x: CGFloat, y: CGFloat, strong: Bool) {
            let item = NSTextField(labelWithString: text)
            item.font = .systemFont(ofSize: strong ? 14 : 12, weight: strong ? .semibold : .regular)
            item.textColor = strong ? .white : .white.withAlphaComponent(0.78)
            item.lineBreakMode = .byTruncatingMiddle
            item.frame = NSRect(x: x,y: y,width: width-x-20,height: 19)
            view.addSubview(item)
        }
        let counter = index.map { "\($0+1) / \(ids.count)" } ?? "暂无窗口"
        label("\(name)    ·    \(counter)     松开 ⌘ 确认    Esc 取消", x: 20, y: height-34, strong: false)
        for i in start..<(start+count) {
            guard let win = WindowTracker.shared.sessionWindows[ids[i]] else { continue }
            let y = height-96-CGFloat(i-start)*54
            if i == index {
                let highlight = NSView(frame: NSRect(x: 9,y: y,width: width-18,height: 52))
                highlight.wantsLayer = true
                highlight.layer?.backgroundColor = NSColor.systemBlue.withAlphaComponent(0.8).cgColor
                highlight.layer?.cornerRadius = 10
                view.addSubview(highlight)
            }
            let icon = NSImageView(frame: NSRect(x: 20,y: y+8,width: 36,height: 36))
            icon.image = NSRunningApplication(processIdentifier: win.pid)?.icon
            view.addSubview(icon)
            label(win.appName, x: 68, y: y+26, strong: true)
            label(win.currentTitle, x: 68, y: y+6, strong: false)
        }
        panel.contentView = view
        panel.orderFrontRegardless()
    }
}
