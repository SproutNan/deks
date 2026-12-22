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
        let element = AXUIElementCreateApplication(dock.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.08)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(element, Float(point.x), Float(point.y), &hit) == .success,
              let hit else { return }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(hit, kAXSubroleAttribute as CFString, &value) == .success,
              value as? String == "AXApplicationDockItem",
              AXUIElementCopyAttributeValue(hit, kAXURLAttribute as CFString, &value) == .success,
              let url = value as? URL,
              let bundle = Bundle(url: url)?.bundleIdentifier else { return }
        WorkspaceManager.shared.dockRequested(bundle: bundle)
    }
}
