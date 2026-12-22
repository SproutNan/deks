import AppKit
import ServiceManagement

private final class LabelButton: NSButton {
    var tint = NSColor.white
    private var hovering = false { didSet { needsDisplay = true } }
    private var tracking: NSTrackingArea?
    private let titleFont = NSFont.systemFont(ofSize: 13, weight: .medium)
    private var text: NSAttributedString {
        NSAttributedString(string: title, attributes: [.font: titleFont, .foregroundColor: NSColor.white])
    }
    var textWidth: CGFloat { text.size().width }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeAlways, .mouseEnteredAndExited],
                                  owner: self)
        addTrackingArea(area)
        tracking = area
        if let window { hovering = bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) }
    }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override func draw(_ dirtyRect: NSRect) {
        if hovering, let pencil = NSImage(systemSymbolName: "pencil", accessibilityDescription: nil) {
            pencil.draw(in: NSRect(x: 6, y: 6, width: 14, height: 14))
        } else {
            tint.setFill()
            NSBezierPath(ovalIn: NSRect(x: 9, y: 9, width: 8, height: 8)).fill()
        }
        let size = text.size()
        text.draw(at: NSPoint(x: max(24, round((bounds.width - size.width + 10) / 2)),
                              y: floor((bounds.height - size.height) / 2)))
    }
}

private final class ActionButton: NSButton {
    init(_ text: String, primary: Bool) {
        super.init(frame: .zero)
        isBordered = false
        refusesFirstResponder = true
        focusRingType = .none
        attributedTitle = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: primary ? NSColor.black : NSColor.white
        ])
        wantsLayer = true
        layer?.backgroundColor = NSColor.white.withAlphaComponent(primary ? 0.96 : 0.13).cgColor
        layer?.cornerRadius = 13
        setAccessibilityLabel(text)
    }
    required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

/// The panel only takes keyboard focus while renaming. No global event monitors.
final class LabelPanel: NSPanel, NSTextFieldDelegate {
    private let label: DisplayLabel
    private let button = LabelButton()
    private let field = NSTextField()
    private let discardButton = ActionButton("取消", primary: false)
    private let saveButton = ActionButton("保存", primary: true)
    private var area = CGRect.zero
    private var editing = false
    override var canBecomeMain: Bool { false }
    override var canBecomeKey: Bool { editing }

    init(label: DisplayLabel) {
        self.label = label
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        hidesOnDeactivate = false
        isExcludedFromWindowsMenu = true
        isMovable = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        appearance = NSAppearance(named: .darkAqua)
        let surface = NSView()
        surface.wantsLayer = true
        surface.layer?.backgroundColor = NSColor(srgbRed: 0.08, green: 0.09, blue: 0.12, alpha: 0.9).cgColor
        surface.layer?.borderWidth = 1
        contentView = surface
        button.isBordered = false
        button.focusRingType = .none
        button.tint = label.color
        button.target = self
        button.action = #selector(beginRename)
        button.setAccessibilityHelp("点按编辑，右键打开菜单")
        surface.addSubview(button)
        field.isBordered = false
        field.drawsBackground = false
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 14, weight: .medium)
        field.textColor = .white
        field.delegate = self
        field.setAccessibilityLabel("编辑屏幕标签")
        surface.addSubview(field)
        discardButton.target = self
        discardButton.action = #selector(discardRename)
        saveButton.target = self
        saveButton.action = #selector(saveRename)
        surface.addSubview(discardButton)
        surface.addSubview(saveButton)
        let menu = NSMenu()
        menu.delegate = self
        button.menu = menu
    }

    func show(on screen: NSScreen) {
        area = screen.visibleFrame
        layoutLabel()
        if !isVisible { orderFrontRegardless() }
    }

    private func layoutLabel() {
        title = label.name
        button.title = title
        button.toolTip = title + " · 点按编辑，右键设置或退出"
        let rect = label.frame(in: area, textWidth: button.textWidth, editing: editing)
        if frame != rect { setFrame(rect, display: true) }
        contentView?.layer?.cornerRadius = rect.height / 2
        contentView?.layer?.borderColor = (editing ? label.color : NSColor.white.withAlphaComponent(0.2)).cgColor
        button.frame = CGRect(origin: .zero, size: rect.size)
        button.isHidden = editing
        field.isHidden = !editing
        saveButton.isHidden = !editing
        discardButton.isHidden = !editing
        if editing {
            field.frame = CGRect(x: 12, y: floor((rect.height - field.fittingSize.height) / 2),
                                 width: max(1, rect.width - 130), height: field.fittingSize.height)
            discardButton.frame = CGRect(x: rect.width - 110, y: 5, width: 50, height: 26)
            saveButton.frame = CGRect(x: rect.width - 55, y: 5, width: 50, height: 26)
        }
        invalidateShadow()
    }

    @objc private func beginRename() {
        guard !editing else { return }
        editing = true
        field.stringValue = label.name
        layoutLabel()
        makeKeyAndOrderFront(nil)
        if makeFirstResponder(field) {
            field.currentEditor()?.selectAll(nil)
        }
    }

    @objc private func saveRename() { finish(save: true) }
    @objc private func discardRename() { finish(save: false) }
    override func cancelOperation(_ sender: Any?) { discardRename() }

    private func finish(save: Bool) {
        guard editing else { return }
        editing = false
        let value = field.currentEditor()?.string ?? field.stringValue
        if save { label.rename(value) }
        makeFirstResponder(nil)
        layoutLabel()
        if isKeyWindow { resignKey() }
    }

    override func resignKey() {
        super.resignKey()
        finish(save: true)
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        finish(save: true)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            finish(save: true)
        case #selector(NSResponder.cancelOperation(_:)):
            finish(save: false)
        default: return false
        }
        return true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if editing, let editor = field.currentEditor(),
           event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command {
            switch event.charactersIgnoringModifiers {
            case "a": editor.selectAll(nil)
            case "c": editor.copy(nil)
            case "v": editor.paste(nil)
            case "x": editor.cut(nil)
            case "z": editor.undoManager?.undo()
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

extension LabelPanel: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector) {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        add("编辑标签", #selector(beginRename))
        add(label.atTop ? "移到屏幕底部" : "移到菜单栏下方", #selector(moveLabel))
        menu.addItem(.separator())
        add("登录时启动", #selector(toggleLogin))
        menu.items.last?.state = SMAppService.mainApp.status == .enabled ? .on : .off
        add("退出屏幕标签", #selector(quit))
    }

    @objc private func moveLabel() {
        label.atTop.toggle()
        layoutLabel()
    }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default:
                try service.register()
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }
}
