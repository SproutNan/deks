import AppKit

enum DockLauncher {
    static func parse(_ url: URL) -> UUID? {
        guard url.scheme == "deks-workspace", url.host == "switch",
              url.pathComponents.count == 2 else { return nil }
        return UUID(uuidString: url.lastPathComponent)
    }

    static func target(_ id: UUID, active: UUID?, previous: UUID?, available: Set<UUID>) -> UUID? {
        guard available.contains(id) else { return nil }
        if active == id, let previous, available.contains(previous) { return previous }
        return id
    }

    static func run(_ path: String, _ args: [String]) throws {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = args
        try task.run()
        task.waitUntilExit()
        if task.terminationStatus != 0 { throw NSError(domain: path, code: Int(task.terminationStatus)) }
    }

    @MainActor static func icon(_ ws: Workspace, at output: URL) throws {
        let image = NSImage(size: NSSize(width: 512, height: 512))
        image.lockFocus()
        let rect = NSRect(x: 34, y: 34, width: 444, height: 444)
        let color = ws.color.nsColor
        let shape = NSBezierPath(roundedRect: rect, xRadius: 105, yRadius: 105)
        NSGradient(starting: color, ending: color.blended(withFraction: 0.34, of: .black) ?? color)?
            .draw(in: shape, angle: -75)
        let label = String(ws.displayName.prefix(1)) as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 270, weight: .bold), .foregroundColor: NSColor.white
        ]
        let size = label.size(withAttributes: attrs)
        label.draw(at: NSPoint(x: 256 - size.width/2, y: 256 - size.height/2), withAttributes: attrs)
        image.unlockFocus()
        guard let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
        else { throw CocoaError(.fileWriteUnknown) }
        var data = Data("icns".utf8)
        func length(_ n: Int) -> Data { withUnsafeBytes(of: UInt32(n).bigEndian) { Data($0) } }
        data.append(length(png.count + 16))
        data.append(Data((NSBitmapImageRep(data: png)?.pixelsWide == 1024 ? "ic10" : "ic09").utf8))
        data.append(length(png.count + 8))
        data.append(png)
        try data.write(to: output)
    }

    @MainActor static func makeApp(_ ws: Workspace, root: URL, helper: URL, host: URL) throws -> URL {
        let fm = FileManager.default
        let id = ws.id.uuidString
        let dir = root.appendingPathComponent(id)
        let cleaned = ws.displayName.components(separatedBy: CharacterSet(charactersIn: "/:").union(.controlCharacters))
            .joined(separator: "-").trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let name = cleaned.isEmpty ? "Deks" : String(cleaned.prefix(48))
        let dest = dir.appendingPathComponent(name + ".app")
        let temp = dir.appendingPathComponent(UUID().uuidString + ".app")
        defer { try? fm.removeItem(at: temp) }
        let contents = temp.appendingPathComponent("Contents")
        for sub in ["MacOS", "Resources"] {
            try fm.createDirectory(at: contents.appendingPathComponent(sub), withIntermediateDirectories: true)
        }
        try fm.copyItem(at: helper, to: contents.appendingPathComponent("MacOS/Launcher"))
        let info: [String: Any] = [
            "CFBundleExecutable": "Launcher", "CFBundleIdentifier": "com.neelbansal.deks.ws." + id,
            "CFBundleName": name, "CFBundlePackageType": "APPL", "CFBundleVersion": "1",
            "CFBundleIconFile": "Workspace.icns", "LSUIElement": true,
            "WorkspaceID": id, "DeksPath": host.path
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        try icon(ws, at: contents.appendingPathComponent("Resources/Workspace.icns"))
        try run("/usr/bin/codesign", ["--force", "--sign", "-", temp.path])
        if fm.fileExists(atPath: dest.path) {
            _ = try fm.replaceItemAt(dest, withItemAt: temp)
        } else { try fm.moveItem(at: temp, to: dest) }
        return dest
    }

    typealias Tile = [String: Any]
    static func pin(_ app: URL, id: UUID, tiles: inout [Tile]) {
        let bundleID = "com.neelbansal.deks.ws." + id.uuidString
        let tile: Tile = ["tile-type": "file-tile", "tile-data": [
            "bundle-identifier": bundleID, "file-label": app.deletingPathExtension().lastPathComponent,
            "file-data": ["_CFURLString": app.absoluteString, "_CFURLStringType": 15]
        ] as Tile]
        if let index = tiles.firstIndex(where: {
            ($0["tile-data"] as? Tile)?["bundle-identifier"] as? String == bundleID
        }) { tiles[index] = tile } else { tiles.append(tile) }
    }

    @MainActor static func install(_ ws: Workspace) throws {
        guard let helper = Bundle.main.url(forResource: "WorkspaceLauncher", withExtension: nil)
        else { throw CocoaError(.fileNoSuchFile) }
        let app = try makeApp(ws, root: Persistence.appSupportDir.appendingPathComponent("Launchers"),
                              helper: helper, host: Bundle.main.bundleURL)
        let domain = "com.apple.dock" as CFString
        let key = "persistent-apps" as CFString
        do {
            guard CFPreferencesAppSynchronize(domain),
                  var tiles = CFPreferencesCopyAppValue(key, domain) as? [Tile]
            else { throw CocoaError(.fileReadUnknown) }
            pin(app, id: ws.id, tiles: &tiles)
            CFPreferencesSetAppValue(key, tiles as CFArray, domain)
            guard CFPreferencesAppSynchronize(domain) else { throw CocoaError(.fileWriteUnknown) }
            try run("/usr/bin/killall", ["-u", NSUserName(), "Dock"])
        } catch {
            NSWorkspace.shared.activateFileViewerSelecting([app])
            throw NSError(domain: "Deks", code: 1, userInfo: [NSLocalizedDescriptionKey:
                "启动器已生成，程序坞未能自动刷新。若图标未出现，请从访达拖入程序坞。"])
        }
    }
}
