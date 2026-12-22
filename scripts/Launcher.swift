import AppKit

let info = Bundle.main.infoDictionary ?? [:]
guard let raw = info["WorkspaceID"] as? String, let id = UUID(uuidString: raw),
      let path = info["DeksPath"] as? String,
      let url = URL(string: "deks-workspace://switch/" + id.uuidString)
else { exit(1) }
let app = URL(fileURLWithPath: path)
let config = NSWorkspace.OpenConfiguration()
config.activates = false
NSWorkspace.shared.open([url], withApplicationAt: app, configuration: config) { _, error in
    DispatchQueue.main.async {
        if let error { NSAlert(error: error).runModal() }
        exit(error == nil ? 0 : 1)
    }
}
RunLoop.main.run()
