import Foundation

@main
struct SwipeSmoke {
    static func main() {
        var gesture = SwipePolicy()
        func sample(_ n: Int, _ x: CGFloat, _ y: CGFloat, _ t: Double) -> Bool? {
            gesture.sample(count: n, center: CGPoint(x: x, y: y), time: t)
        }
        for direction in [-1.0, 1.0] {
            precondition(sample(3, 0.5, 0.4, 0) == nil)
            precondition(sample(3, 0.5 + direction * 0.02, 0.4, 0.05) == nil)
            precondition(sample(3, 0.5 + direction * 0.18, 0.42, 0.1) == (direction > 0))
            precondition(sample(3, 0.5 + direction * 0.25, 0.42, 0.2) == nil)
            precondition(sample(0, 0, 0, 0.3) == nil)
        }
        for (distance, duration) in [(0.077, 0.088), (-0.089, 0.120), (0.045, 0.040)] {
            precondition(sample(3, 0.5, 0.4, 0) == nil)
            precondition(sample(3, 0.5 + distance, 0.413, duration) == (distance > 0))
            precondition(sample(0, 0, 0, 0.3) == nil)
        }
        precondition(sample(3, 0.4, 0.4, 0) == nil)
        precondition(sample(3, 0.48, 0.4, 0.008) == nil)
        precondition(sample(3, 0.44, 0.4, 0.35) == nil)
        precondition(sample(0, 0, 0, 0.4) == nil)
        for n in [2, 4] {
            precondition(sample(n, 0.4, 0.4, 0) == nil)
            precondition(sample(n, 0.8, 0.4, 0.12) == nil)
            precondition(sample(3, 0.5, 0.4, 0.15) == nil)
            if n == 4 { precondition(sample(3, 0.8, 0.4, 0.24) == nil) }
            precondition(sample(0, 0, 0, 0.3) == nil)
        }
        precondition(sample(3, 0.5, 0.4, 0) == nil)
        precondition(sample(3, 0.6, 0.8, 0.12) == nil)
        precondition(sample(3, 0.9, 0.45, 0.18) == nil)
        let spaces = [
            NativeSpace(id: 1, type: 0, window: nil, pid: nil),
            NativeSpace(id: 2, type: 0, window: nil, pid: nil),
            NativeSpace(id: 3, type: 4, window: 30, pid: 100),
            NativeSpace(id: 4, type: 4, window: 40, pid: 100),
            NativeSpace(id: 5, type: 4, window: 50, pid: 200)
        ]
        precondition(NativeSpace.adjacentOffset(spaces, current: 2, target: 3) == 1)
        precondition(NativeSpace.adjacentOffset(spaces, current: 3, target: 2) == -1)
        precondition(NativeSpace.adjacentOffset(spaces, current: 3, target: 5) == nil)
        precondition(NativeSpace.adjacentOffset(spaces, current: 5, target: 1) == nil)
        precondition(NativeSpace.adjacentOffset(spaces, current: 5, target: 5) == nil)
        let route = NativeSpace.route(spaces, current: 3, remembered: 2, windows: [30], applications: [200])
        precondition(route == [2,3,5])
        precondition(NativeSpace.destination(route, current: 3, reverse: false) == 5)
        precondition(NativeSpace.destination(route, current: 2, reverse: true) == 5)
        precondition(NativeSpace.destination(route, current: 5, reverse: false) == 2)
        precondition(NativeSpace.destination(route, current: 4, reverse: false) == 2)
        // Two desktops followed by two full-screen windows (left HP).
        let left = Array(spaces.prefix(4))
        let leftRoute = NativeSpace.route(left, current: 3, remembered: nil,
                                          windows: [30,40], applications: [])
        precondition(leftRoute == [2,3,4])
        precondition(NativeSpace.steps(left, allowed: leftRoute, current: 4, target: 2) == [3,2])
        precondition(NativeSpace.steps(left, allowed: leftRoute, current: 2, target: 4) == [3,4])
        // An intervening desktop is OK, an unrelated full screen is not.
        precondition(NativeSpace.steps(spaces, allowed: [1,3], current: 1, target: 3) == [2,3])
        precondition(NativeSpace.steps(spaces, allowed: [1,3], current: 3, target: 1) == [2,1])
        precondition(NativeSpace.steps(spaces, allowed: [2,3,5], current: 3, target: 5) == nil)
        precondition(NativeSpace.steps(spaces, allowed: [2,3,5], current: 3, target: 4) == nil)
        precondition(NativeSpace.steps(spaces, allowed: [2,3], current: 2, target: 3) == [3])
        precondition(NativeSpace.steps(spaces, allowed: [2,3], current: 3, target: 2) == [2])
        let empty = NativeSpace.route(spaces, current: 1, remembered: 2, windows: [], applications: [])
        precondition(empty == [1])
        precondition(NativeSpace.destination(empty, current: 1, reverse: false) == nil)
        precondition(NativeSpace.destination(empty, current: 4, reverse: true) == nil)
        let owner = UUID()
        precondition(NativeSpace.canRecover(owners: [owner], group: owner, missing: 1, unmatched: 1))
        precondition(!NativeSpace.canRecover(owners: [owner, UUID()], group: owner, missing: 1, unmatched: 1))
        precondition(!NativeSpace.canRecover(owners: [owner], group: owner, missing: 1, unmatched: 2))
        precondition(NativeSpace.destination([], current: 2, reverse: true) == nil)
        print("Swipe checks passed")
    }
}
