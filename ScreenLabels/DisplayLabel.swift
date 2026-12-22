import AppKit

/// A display's UUID survives changes in resolution, position and screen order.
struct DisplayLabel {
    let id: String
    let fallback: String
    let defaults: UserDefaults

    @MainActor
    static func forScreen(_ screen: NSScreen) -> Self? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue() else { return nil }
        return Self(id: CFUUIDCreateString(nil, uuid) as String,
                    fallback: CGDisplayIsBuiltin(number) != 0 ? "内建屏幕" : screen.localizedName,
                    defaults: .standard)
    }

    var name: String { defaults.string(forKey: "name." + id) ?? fallback }
    var color: NSColor {
        switch defaults.string(forKey: "color." + id) {
        case "blue": return NSColor(srgbRed: 0.36, green: 0.70, blue: 1, alpha: 1)
        case "purple": return NSColor(srgbRed: 0.78, green: 0.62, blue: 1, alpha: 1)
        case "pink": return NSColor(srgbRed: 1, green: 0.51, blue: 0.71, alpha: 1)
        default: return NSColor(srgbRed: 0.35, green: 0.89, blue: 0.78, alpha: 1)
        }
    }
    var atTop: Bool {
        get { defaults.object(forKey: "top." + id) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: "top." + id) }
    }

    func rename(_ input: String) {
        let value = input.components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty && value != name { defaults.set(value, forKey: "name." + id) }
    }

    func frame(in visible: CGRect, textWidth: CGFloat, editing: Bool) -> CGRect {
        let width = min(max(1, visible.width - 24), max(editing ? 322 : 56, ceil(textWidth) + (editing ? 156 : 40)))
        let height: CGFloat = editing ? 36 : 26
        let y = atTop ? visible.maxY - 7 - height : visible.minY + 7
        return CGRect(x: round(visible.midX - width / 2), y: round(y), width: width, height: height)
    }
}
