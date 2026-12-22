import Foundation

@main
struct SwipeSmoke {
    static func main() {
        precondition(SwipePolicy.movesLeft(fingerRight: false, natural: false))
        precondition(!SwipePolicy.movesLeft(fingerRight: true, natural: false))
        precondition(!SwipePolicy.movesLeft(fingerRight: false, natural: true))
        precondition(SwipePolicy.movesLeft(fingerRight: true, natural: true))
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
        let route = NativeSpace.route(spaces, windows: [30], applications: [200])
        precondition(route == [1,2,3,5])
        func next(_ current: UInt64, left: Bool) -> UInt64? {
            NativeSpace.destination(spaces, allowed: route, current: current, reverse: left)
        }
        precondition(next(3, left: false) == 5)
        precondition(next(4, left: false) == 5)
        precondition(next(4, left: true) == 3)
        precondition(next(1, left: true) == nil)
        precondition(next(5, left: false) == nil)
        precondition(next(99, left: true) == nil)
        // Two desktops followed by two full-screen windows (left HP).
        let left = Array(spaces.prefix(4))
        let leftRoute = NativeSpace.route(left, windows: [30,40], applications: [])
        precondition(leftRoute == [1,2,3,4])
        for (i, id) in leftRoute.enumerated() {
            for reverse in [false, true] {
                let target = NativeSpace.destination(left, allowed: leftRoute, current: id, reverse: reverse)
                let index = i + (reverse ? -1 : 1)
                precondition(target == (leftRoute.indices.contains(index) ? leftRoute[index] : nil))
            }
        }
        precondition(NativeSpace.steps(spaces, allowed: route, current: 3, target: 5) == nil)
        precondition(NativeSpace.steps(spaces, allowed: route, current: 3, target: 4) == nil)
        let empty = NativeSpace.route(spaces, windows: [], applications: [])
        precondition(empty == [1,2])
        precondition(NativeSpace.destination(spaces, allowed: empty, current: 1, reverse: false) == 2)
        precondition(NativeSpace.destination(spaces, allowed: empty, current: 2, reverse: false) == nil)
        let owner = UUID()
        precondition(NativeSpace.canRecover(owners: [owner], group: owner, missing: 1, unmatched: 1))
        precondition(!NativeSpace.canRecover(owners: [owner, UUID()], group: owner, missing: 1, unmatched: 1))
        precondition(!NativeSpace.canRecover(owners: [owner], group: owner, missing: 1, unmatched: 2))
        precondition(NativeSpace.destination([], allowed: [], current: 2, reverse: true) == nil)
        print("Swipe checks passed")
    }
}
