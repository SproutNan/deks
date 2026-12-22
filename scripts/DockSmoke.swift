import AppKit

@main struct DockSmoke {
    @MainActor static func main() throws {
        let id = UUID(), other = UUID()
        let available: Set<UUID> = [id, other]
        precondition(DockLauncher.parse(URL(string: "deks-workspace://switch/" + id.uuidString)!) == id)
        precondition(DockLauncher.parse(URL(string: "deks-workspace://switch/bad")!) == nil)
        precondition(DockLauncher.target(id, active: other, previous: nil, available: available) == id)
        precondition(DockLauncher.target(id, active: id, previous: other, available: available) == other)
        precondition(DockLauncher.target(id, active: id, previous: other, available: [id]) == id)
        precondition(DockLauncher.target(id, active: other, previous: nil, available: [other]) == nil)
        let ws = Workspace(id: id, name: "实验/测试", color: .blue, assignedWindows: [],
                           idleOptimization: false, lastActiveAt: Date())
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let host = root.appendingPathComponent("Probe.app")
        let helper = root.appendingPathComponent("helper")
        var tiles: [DockLauncher.Tile] = [["key": "original"]]
        for _ in 0..<2 {
            let app = try DockLauncher.makeApp(ws, root: root, helper: helper, host: host)
            try DockLauncher.run("/usr/bin/codesign", ["--verify", "--strict", app.path])
            precondition(NSImage(contentsOf: app.appendingPathComponent("Contents/Resources/Workspace.icns")) != nil)
            DockLauncher.pin(app, id: id, tiles: &tiles)
        }
        precondition(tiles.count == 2 && tiles[0]["key"] as? String == "original")
        print(id.uuidString)
    }
}
