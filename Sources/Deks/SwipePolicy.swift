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
        guard time - start >= 0.045, abs(x) >= 0.11, abs(x) > abs(y) * 1.8 else { return nil }
        blocked = true
        return x > 0
    }
}

/// Preserve cycling order even as Deks saves a new front-to-back order.
struct SwipeCycle {
    private var order = [UUID]()
    private var last: UUID?

    mutating func target(_ candidates: [UUID], focused: UUID?, reverse: Bool) -> UUID? {
        let current = Set(candidates)
        order.removeAll { !current.contains($0) }
        for id in candidates where !order.contains(id) { order.append(id) }
        guard !order.isEmpty else { last = nil; return nil }
        let index = (focused ?? last).flatMap { order.firstIndex(of: $0) }
        guard let next = WorkspacePolicy.step(index, count: order.count, reverse: reverse) else { return nil }
        last = order[next]
        return last
    }
}
