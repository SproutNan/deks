import AppKit

@main
struct Check {
    static func main() {
        let suite = "ScreenLabelsTest-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let left = DisplayLabel(id: "one", fallback: "Display", defaults: defaults)
        let right = DisplayLabel(id: "two", fallback: "Display", defaults: defaults)
        left.rename("  调试\n中文  ")
        left.rename("  ")
        right.rename("Research 🧭")
        precondition(left.atTop && right.atTop)
        left.atTop = false
        let reconnected = DisplayLabel(id: "one", fallback: "Renamed Display", defaults: defaults)
        precondition(reconnected.name == "调试 中文" && !reconnected.atTop)
        precondition(right.name == "Research 🧭" && right.atTop)

        for area in [CGRect(x: 0, y: 68, width: 1440, height: 800),
                     CGRect(x: -1920, y: -280, width: 1920, height: 1000)] {
            for editing in [true, false] {
                for width: CGFloat in [0, 9.2, 148.5, 300, 2500] {
                    let low = left.frame(in: area, textWidth: width, editing: editing)
                    let high = right.frame(in: area, textWidth: width, editing: editing)
                    precondition(area.contains(low) && area.contains(high))
                    precondition(abs(low.midX - area.midX) <= 0.5 && high.midX == low.midX)
                    precondition(low.minY == area.minY + 7 && high.maxY == area.maxY - 7)
                    precondition(low.width >= min(area.width - 24, ceil(width) + 40))
                }
            }
        }
        print("ScreenLabels checks passed")
    }
}
