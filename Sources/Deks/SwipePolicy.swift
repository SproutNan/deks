import Foundation

/// One decision per contact sequence. Reject four-finger system gestures
/// even if a finger lifts before the others.
struct SwipePolicy {
    private var origin: CGPoint?
    private var start = 0.0
    private var blocked = false

    mutating func sample(count: Int, center: CGPoint, time: Double) -> Bool? {
        if count == 0 {
            self = SwipePolicy()
            return nil
        }
        if count > 3 { blocked = true }
        guard !blocked else { return nil }
        guard count == 3 else { origin = nil; return nil }
        guard let origin else {
            self.origin = center
            start = time
            return nil
        }
        let x = center.x - origin.x, y = center.y - origin.y
        if time - start > 0.85 || (abs(y) > 0.09 && abs(y) > abs(x)) {
            blocked = true
            return nil
        }
        // Short flicks often finish within 60–100 ms. Require a few
        // consecutive frames, with a higher travel floor for slow drifts.
        let duration = time - start
        let travel: CGFloat = duration < 0.20 ? 0.038 : 0.065
        guard duration >= 0.022, abs(x) >= travel, abs(x) > abs(y) * 1.6 else { return nil }
        blocked = true
        return x > 0
    }
}

/// Ordered like Mission Control, with just the last desktop and owned full screens.
struct NativeSpace: Equatable {
    let id: UInt64
    let type: Int
    let window: UInt32?
    let pid: Int32?

    static func canRecover(owners: Set<UUID>, group: UUID, missing: Int, unmatched: Int) -> Bool {
        owners == [group] && missing == 1 && unmatched == 1
    }

    static func route(_ spaces: [Self], current: UInt64, remembered: UInt64?,
                      windows: Set<UInt32>, applications: Set<Int32>) -> [UInt64] {
        let desktops = spaces.filter { $0.type == 0 }.map(\.id)
        let from = spaces.firstIndex { $0.id == current } ?? 0
        let nearest = spaces.indices.filter { spaces[$0].type == 0 }
            .min { abs($0 - from) < abs($1 - from) }.map { spaces[$0].id }
        let desktop = [current, remembered, nearest].compactMap { $0 }.first(where: desktops.contains)
        return spaces.compactMap { space in
            if space.id == desktop { return space.id }
            guard space.type == 4 else { return nil }
            if let window = space.window, windows.contains(window) { return space.id }
            if let pid = space.pid, applications.contains(pid) { return space.id }
            return nil
        }
    }

    // Relative navigation is safe only for actual neighbors, before filtering.
    static func adjacentOffset(_ spaces: [Self], current: UInt64, target: UInt64) -> Int? {
        guard let from = spaces.firstIndex(where: { $0.id == current }),
              let to = spaces.firstIndex(where: { $0.id == target }),
              abs(to - from) == 1 else { return nil }
        return to - from
    }

    // A full-screen Space is traversable only if the current workspace owns it.
    // Other regular desktops can lie between a user's desktop and a full screen.
    static func steps(_ spaces: [Self], allowed: [UInt64], current: UInt64, target: UInt64) -> [UInt64]? {
        guard current != target, allowed.contains(target),
              let from = spaces.firstIndex(where: { $0.id == current }),
              let to = spaces.firstIndex(where: { $0.id == target }) else { return nil }
        let direction = from < to ? 1 : -1
        let path = stride(from: from + direction, through: to, by: direction).map { spaces[$0] }
        guard path.allSatisfy({ $0.type == 0 || allowed.contains($0.id) }) else { return nil }
        return path.map(\.id)
    }

    static func destination(_ route: [UInt64], current: UInt64, reverse: Bool) -> UInt64? {
        guard route.count > 1 else { return nil }
        guard let i = route.firstIndex(of: current) else { return reverse ? route.last : route.first }
        return route[(i + (reverse ? route.count - 1 : 1)) % route.count]
    }
}
