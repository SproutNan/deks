import AppKit

@main
@MainActor
final class ScreenLabels: NSObject, NSApplicationDelegate {
    static func main() {
        let app = NSApplication.shared
        let delegate = ScreenLabels()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    private var panels = [String: LabelPanel]()
    private var refreshTask: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.screensDidWakeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(updateSoon),
                                                             name: name, object: nil)
        }
        refresh()
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) { updateSoon() }

    @objc private func updateSoon() {
        refreshTask?.cancel()
        refreshTask = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(280)) } catch { return }
            refresh()
        }
    }

    private func refresh() {
        var connected = Set<String>()
        for screen in NSScreen.screens {
            guard let label = DisplayLabel.forScreen(screen) else { continue }
            connected.insert(label.id)
            let panel = panels[label.id] ?? LabelPanel(label: label)
            panels[label.id] = panel
            panel.show(on: screen)
        }
        for id in Set(panels.keys).subtracting(connected) {
            panels.removeValue(forKey: id)?.orderOut(nil)
        }
    }
}
