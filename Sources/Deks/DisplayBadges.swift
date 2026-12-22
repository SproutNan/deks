import AppKit

@MainActor
final class DisplayBadges: NSObject {
    override init() {
        super.init()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(spaceChanged),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
    }

    @objc private func spaceChanged() {
        DispatchQueue.main.async { [weak self] in _ = self?.refresh() }
    }

    private static let key = "deks.displayBadges"
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    private var panels = [String: BadgePanel]()

    // Only suppress the shared menu title when per-screen labels are visible.
    func refresh() -> Bool {
        let manager = WorkspaceManager.shared
        let store = DisplayBindings.shared
        var visible = Set<String>()
        if Self.enabled, manager.isDeksCurrentlyEnabled, store.screens.count > 1,
           let active = manager.activeWorkspaceId {
            let plan = store.plan(active: active, groups: manager.workspaces)
            let spaces = SpaceSnapshot.read()
            for screen in NSScreen.screens {
                guard let key = DisplayBindings.identity(screen)?.key,
                      let target = plan.screens.first(where: { $0.id == key }),
                      let group = manager.workspaces.first(where: { $0.id == plan.workspace(on: target) })
                else { continue }
                let panel = panels[key] ?? BadgePanel()
                panels[key] = panel
                let title = SpaceNavigation.shared.badgeTitle(key: key, group: group, display: spaces[key])
                panel.show(group, title: title, on: screen)
                visible.insert(key)
            }
        }
        for key in Set(panels.keys).subtracting(visible) {
            panels.removeValue(forKey: key)?.orderOut(nil)
        }
        return visible.count > 1
    }
}

private final class BadgePanel: NSPanel {
    private let nameLabel = NSTextField(labelWithString: "")
    private let dot = NSView(frame: NSRect(x: 9, y: 7, width: 8, height: 8))

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isExcludedFromWindowsMenu = true
        let pill = NSView()
        pill.wantsLayer = true
        pill.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.72).cgColor
        pill.layer?.cornerRadius = 11
        contentView = pill
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 4
        pill.addSubview(dot)
        nameLabel.font = .systemFont(ofSize: 12, weight: .medium)
        nameLabel.textColor = .white
        nameLabel.lineBreakMode = .byClipping
        nameLabel.maximumNumberOfLines = 1
        pill.addSubview(nameLabel)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func show(_ group: Workspace, title: String, on screen: NSScreen) {
        nameLabel.stringValue = title
        dot.layer?.backgroundColor = group.color.nsColor.cgColor
        let size = nameLabel.intrinsicContentSize
        // Leave room for the text cell insets and rounding on mixed-scale screens.
        let textWidth = max(size.width, nameLabel.attributedStringValue.size().width)
        let width = min(screen.visibleFrame.width - 24, ceil(textWidth) + 42)
        let top = min(screen.visibleFrame.maxY, screen.frame.maxY - NSStatusBar.system.thickness)
        let rect = NSRect(x: round(screen.frame.midX - width / 2), y: floor(top - 26),
                          width: width, height: 22)
        if frame != rect { setFrame(rect, display: true) }
        nameLabel.frame = NSRect(x: 22, y: floor((22 - size.height) / 2),
                                 width: width - 32, height: size.height)
        if !isVisible { orderFrontRegardless() }
    }
}
