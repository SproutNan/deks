import AppKit

/// Look up only Dock items, never the contents of the application being clicked.
@MainActor
final class DockWindowAccess {
    static let shared = DockWindowAccess()
    private var monitor: Any?

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { event in
            MainActor.assumeIsolated {
                guard WorkspaceManager.shared.isDeksCurrentlyEnabled,
                      let point = event.cgEvent?.location else { return }
                self.clicked(point)
            }
        }
    }

    private func clicked(_ point: CGPoint) {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first
        else { return }
        let element = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(element, 0.08)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(element, Float(point.x), Float(point.y), &hit) == .success,
              let hit else { return }
        var pid: pid_t = 0
        guard AXUIElementGetPid(hit, &pid) == .success, pid == dock.processIdentifier else { return }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(hit, kAXSubroleAttribute as CFString, &value) == .success,
              value as? String == "AXApplicationDockItem" else { return }
        var identifier: String?
        if AXUIElementCopyAttributeValue(hit, kAXURLAttribute as CFString, &value) == .success,
           let url = value as? URL {
            identifier = Bundle(url: url)?.bundleIdentifier
        }
        if identifier == nil,
           AXUIElementCopyAttributeValue(hit, kAXTitleAttribute as CFString, &value) == .success,
           let title = value as? String {
            let matching = NSWorkspace.shared.runningApplications.filter {
                $0.activationPolicy == .regular && $0.localizedName == title
            }
            if matching.count == 1 { identifier = matching.first?.bundleIdentifier }
        }
        guard let bundle = identifier else { return }
        WorkspaceManager.shared.dockRequested(bundle: bundle)
    }
}
