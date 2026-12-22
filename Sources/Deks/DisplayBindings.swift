import AppKit

@MainActor
final class DisplayBindings: NSObject {
    static let shared = DisplayBindings()
    private let defaultsKey = "deks.externalDisplays.v1"
    private(set) var bindings = [String: UUID]()
    private(set) var screens = [DisplayPlan.Screen]()
    private let windowKey = "deks.windowDisplays.v1"
    private var positions = [String: String]()
    private var reconfigure: Task<Void, Never>?

    override init() {
        super.init()
        bindings = (UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: String] ?? [:])
            .compactMapValues(UUID.init(uuidString:))
        positions = UserDefaults.standard.dictionary(forKey: windowKey) as? [String: String] ?? [:]
        refresh()
        NotificationCenter.default.addObserver(self, selector: #selector(changed),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    static func identity(_ screen: NSScreen) -> (key: String, id: CGDirectDisplayID)? {
        guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32,
              let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
        return (CFUUIDCreateString(nil, uuid) as String, id)
    }

    private func refresh() {
        let height = NSScreen.screens.first?.frame.height ?? 0
        screens = NSScreen.screens.compactMap { screen -> DisplayPlan.Screen? in
            guard let (key, id) = Self.identity(screen) else { return nil }
            let v = screen.visibleFrame
            let usable = CGRect(x: v.minX, y: height - v.maxY, width: v.width, height: v.height)
            return .init(id: key, name: screen.localizedName, builtIn: CGDisplayIsBuiltin(id) != 0,
                         frame: CGDisplayBounds(id), usable: usable)
        }
    }

    @objc private func changed() {
        reconfigure?.cancel()
        reconfigure = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(550))
            guard !Task.isCancelled else { return }
            let previous = self.screens
            self.refresh()
            guard !self.screens.isEmpty, self.screens != previous else { return }
            if DisplayPlan.sameLayout(previous, self.screens) {
                MenuBarManager.shared.updateTitle()
                return
            }
            WorkspaceManager.shared.displaysChanged()
        }
    }

    func set(_ workspace: UUID?, for screen: String) {
        if let workspace, !bindings.contains(where: { $0.key != screen && $0.value == workspace }),
           let group = WorkspaceManager.shared.workspaces.first(where: { $0.id == workspace }) {
            for ref in group.assignedWindows where !ref.isPinned { positions[ref.id.uuidString] = screen }
        }
        bindings[screen] = workspace
        if workspace == nil { positions = positions.filter { $0.value != screen } }
        save()
        WorkspaceManager.shared.displaysChanged()
    }

    func forget(_ workspace: UUID? = nil) {
        if let workspace { bindings = bindings.filter { $0.value != workspace } }
        else { bindings.removeAll(); positions.removeAll() }
        save()
    }

    func preferred(_ window: UUID) -> String? { positions[window.uuidString] }

    func remember(_ window: UUID, screen: String) {
        guard positions[window.uuidString] != screen else { return }
        if let old = positions[window.uuidString], bindings[old] != nil,
           !screens.contains(where: { $0.id == old }) { return }
        positions[window.uuidString] = screen
        if positions.count > 512 {
            let live = Set(WorkspaceManager.shared.workspaces.flatMap { $0.assignedWindows.map { $0.id.uuidString } })
            positions = positions.filter { live.contains($0.key) }
        }
        UserDefaults.standard.set(positions, forKey: windowKey)
    }

    private func save() {
        UserDefaults.standard.set(positions, forKey: windowKey)
        UserDefaults.standard.set(bindings.mapValues(\.uuidString), forKey: defaultsKey)
    }

    func plan(active: UUID, groups: [Workspace]) -> DisplayPlan {
        let valid = Set(groups.map(\.id))
        return DisplayPlan(screens: screens, bindings: bindings.filter { valid.contains($0.value) }, active: active)
    }
}

/// A binding uses a display UUID and a workspace UUID. Labels may change freely.
@MainActor
final class DisplaySettings: NSView {
    private let rows = NSStackView()

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 14
        rows.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rows)
        NSLayoutConstraint.activate([
            rows.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            rows.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            rows.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func reload() {
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let manager = WorkspaceManager.shared
        let store = DisplayBindings.shared
        let title = NSTextField(labelWithString: "显示器与工作间")
        title.font = .systemFont(ofSize: 18, weight: .semibold)
        rows.addArrangedSubview(title)
        let screens = store.screens.sorted {
            if $0.builtIn != $1.builtIn { return $0.builtIn }
            return $0.frame.minX < $1.frame.minX
        }
        let external = screens.filter { !$0.builtIn }
        for screen in screens {
            let card = NSView()
            card.wantsLayer = true
            card.layer?.cornerRadius = 12
            card.layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.65).cgColor
            let symbol = NSImageView()
            symbol.image = NSImage(systemSymbolName: screen.builtIn ? "laptopcomputer" : "display",
                                   accessibilityDescription: nil)
            symbol.symbolConfiguration = .init(pointSize: 25, weight: .regular)
            symbol.contentTintColor = .controlAccentColor
            let side = external.count == 2 ? (external.first == screen ? "左侧 · " : "右侧 · ") : ""
            let name = NSTextField(labelWithString: screen.builtIn ? "内建显示器" : side + screen.name)
            name.font = .systemFont(ofSize: 14, weight: .semibold)
            let detail = NSTextField(labelWithString: "\(Int(screen.frame.width)) × \(Int(screen.frame.height))    ·    ID \(screen.id.prefix(8))")
            if let active = manager.activeWorkspaceId {
                let plan = store.plan(active: active, groups: manager.workspaces)
                if let group = manager.workspaces.first(where: { $0.id == plan.workspace(on: screen) }),
                   let count = SpaceNavigation.shared.count(key: screen.id, group: group) {
                    detail.stringValue += "    全屏 \(count)"
                }
            }
            detail.textColor = .secondaryLabelColor
            detail.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
            let info = NSStackView(views: [name, detail])
            info.orientation = .vertical
            info.alignment = .leading
            info.spacing = 4
            let control: NSView
            let flexible = screen.builtIn || (!screens.contains(where: \.builtIn) && screen == store.screens.first
                && external.allSatisfy { store.bindings[$0.id] != nil })
            if screen.builtIn {
                let current = manager.workspaces.first { $0.id == manager.activeWorkspaceId }?.displayName ?? "—"
                let label = NSTextField(labelWithString: "自由切换 · \(current)")
                label.alignment = .right
                label.lineBreakMode = .byTruncatingTail
                control = label
            } else {
                let popup = NSPopUpButton()
                popup.identifier = NSUserInterfaceItemIdentifier(screen.id)
                popup.addItem(withTitle: "跟随当前工作间")
                for (index, group) in manager.workspaces.enumerated() {
                    popup.addItem(withTitle: "\(index+1) · \(group.displayName)")
                    popup.lastItem?.representedObject = group.id
                    if store.bindings[screen.id] == group.id { popup.selectItem(at: index+1) }
                }
                if flexible { name.stringValue += "（合盖时自由切换）" }
                popup.target = self
                popup.action = #selector(selectScreen(_:))
                control = popup
            }
            for child in [symbol, info, control] {
                child.translatesAutoresizingMaskIntoConstraints = false
                card.addSubview(child)
                child.centerYAnchor.constraint(equalTo: card.centerYAnchor).isActive = true
            }
            rows.addArrangedSubview(card)
            NSLayoutConstraint.activate([
                card.widthAnchor.constraint(equalTo: rows.widthAnchor),
                card.heightAnchor.constraint(equalToConstant: 72),
                symbol.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),
                symbol.widthAnchor.constraint(equalToConstant: 38),
                info.leadingAnchor.constraint(equalTo: symbol.trailingAnchor, constant: 14),
                info.trailingAnchor.constraint(lessThanOrEqualTo: control.leadingAnchor, constant: -10),
                control.widthAnchor.constraint(equalToConstant: 270),
                control.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -18)
            ])
        }
        let badges = NSButton(checkboxWithTitle: "连接多块显示器时，在各屏菜单栏下方显示工作间名称",
                              target: self, action: #selector(toggleBadges(_:)))
        badges.state = DisplayBadges.enabled ? .on : .off
        rows.addArrangedSubview(badges)
        let swipe = NSButton(checkboxWithTitle: "三指横滑只切换本屏工作间的桌面和原生全屏空间（系统横滑请设为四指）",
                             target: self, action: #selector(toggleSwipe(_:)))
        swipe.state = TrackpadSwipe.enabled ? .on : .off
        rows.addArrangedSubview(swipe)
        let note = NSTextField(wrappingLabelWithString: "选择后立即保存，重新连接时按显示器 ID 恢复。多块屏幕选择同一工作间时，可将不同窗口拖到各屏。\n点击程序坞中的应用，会前往它所在的工作间。已在外接屏显示的窗口会直接获得焦点。")
        note.textColor = .secondaryLabelColor
        note.font = .systemFont(ofSize: 12)
        rows.addArrangedSubview(note)
        note.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
    }

    @objc private func toggleSwipe(_ button: NSButton) {
        UserDefaults.standard.set(button.state == .on, forKey: "deks.swipe")
        TrackpadSwipe.shared.configure()
    }

    @objc private func toggleBadges(_ sender: NSButton) {
        DisplayBadges.enabled = sender.state == .on
        MenuBarManager.shared.updateTitle()
    }

    @objc private func selectScreen(_ sender: NSPopUpButton) {
        guard let screen = sender.identifier?.rawValue else { return }
        DisplayBindings.shared.set(sender.selectedItem?.representedObject as? UUID, for: screen)
    }
}
