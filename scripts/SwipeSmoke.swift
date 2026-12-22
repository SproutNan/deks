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
            precondition(sample(3, 0.5 + direction * 0.06, 0.4, 0.05) == nil)
            precondition(sample(3, 0.5 + direction * 0.18, 0.42, 0.1) == (direction > 0))
            precondition(sample(3, 0.5 + direction * 0.25, 0.42, 0.2) == nil)
            precondition(sample(0, 0, 0, 0.3) == nil)
        }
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
        let a = UUID(), b = UUID(), c = UUID()
        var cycle = SwipeCycle()
        precondition(cycle.target([a,b,c], focused: a, reverse: false) == b)
        precondition(cycle.target([b,a,c], focused: b, reverse: false) == c)
        precondition(cycle.target([c,b,a], focused: c, reverse: false) == a)
        precondition(cycle.target([a,c,b], focused: a, reverse: true) == c)
        precondition(cycle.target([a,b], focused: b, reverse: false) == a)
        precondition(cycle.target([], focused: nil, reverse: true) == nil)
        print("Swipe checks passed")
    }
}
