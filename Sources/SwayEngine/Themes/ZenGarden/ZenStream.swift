import AppKit
import SpriteKit

/// The stream winding down the left of the zen garden, from the top edge to
/// the bottom one: its course, how far each place is from its water, and
/// which way it flows. The course is worked out once for a screen; the
/// icons keep their grass, and the water goes around them (`ZenStones`).
final class ZenStream {
    enum Tuning {
        /// The course, as shares of the screen, from its source down. Its
        /// ends lie out of view.
        static let course: [CGPoint] = [
            CGPoint(x: 0.37, y: 1.16), CGPoint(x: 0.335, y: 1.03), CGPoint(x: 0.28, y: 0.84),
            CGPoint(x: 0.17, y: 0.69), CGPoint(x: 0.165, y: 0.51), CGPoint(x: 0.215, y: 0.34),
            CGPoint(x: 0.155, y: 0.16), CGPoint(x: 0.12, y: -0.03), CGPoint(x: 0.12, y: -0.16),
        ]
        /// Half its width, in points, and how much it widens and narrows.
        static let halfWidth: CGFloat = 25
        static let widthSwing: CGFloat = 6
        /// How far its banks wander in and out, in points.
        static let wander: CGFloat = 5
        /// Straight pieces between two points of the course.
        static let pieces = 8
        /// How fast it carries a leaf, in points per second. Must match `FLOW`.
        static let speed: CGFloat = 16
    }

    private struct Sample {
        var point: CGPoint
        /// The way it flows there, of length 1.
        var direction: CGVector
        var halfWidth: CGFloat
    }

    private let samples: [Sample]

    init(size: CGSize) {
        let points = Tuning.course.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
        var made: [Sample] = []
        // A Catmull-Rom curve through the points, but for the first and last.
        for i in 1..<(points.count - 2) {
            let (a, b, c, d) = (points[i - 1], points[i], points[i + 1], points[i + 2])
            for step in 0..<Tuning.pieces {
                let t = CGFloat(step) / CGFloat(Tuning.pieces)
                func curve(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) -> (CGFloat, CGFloat) {
                    let k1 = c - a, k2 = 2 * a - 5 * b + 4 * c - d, k3 = 3 * b - a - 3 * c + d
                    return (0.5 * (2 * b + k1 * t + k2 * t * t + k3 * t * t * t),
                            0.5 * (k1 + 2 * k2 * t + 3 * k3 * t * t))
                }
                let (x, dx) = curve(a.x, b.x, c.x, d.x)
                let (y, dy) = curve(a.y, b.y, c.y, d.y)
                let length = max(hypot(dx, dy), 0.001)
                let along = CGFloat(i - 1) + t
                made.append(Sample(
                    point: CGPoint(x: x, y: y), direction: CGVector(dx: dx / length, dy: dy / length),
                    halfWidth: Tuning.halfWidth + Tuning.widthSwing * sin(along * 2.3 + 0.6)))
            }
        }
        samples = made
    }

    /// The distance to the water's edge, in points, negative in the water,
    /// and the way it flows at the nearest place of its course.
    func water(at p: CGPoint) -> (distance: CGFloat, direction: CGVector) {
        var nearest = CGFloat.greatestFiniteMagnitude
        var direction = CGVector(dx: 0, dy: -1)
        for i in 0..<(samples.count - 1) {
            let a = samples[i], b = samples[i + 1]
            let ex = b.point.x - a.point.x, ey = b.point.y - a.point.y
            let px = p.x - a.point.x, py = p.y - a.point.y
            let t = min(max((px * ex + py * ey) / max(ex * ex + ey * ey, 0.001), 0), 1)
            let d = hypot(px - ex * t, py - ey * t) - (a.halfWidth + (b.halfWidth - a.halfWidth) * t)
            if d < nearest {
                nearest = d
                direction = CGVector(dx: a.direction.dx + (b.direction.dx - a.direction.dx) * t,
                                     dy: a.direction.dy + (b.direction.dy - a.direction.dy) * t)
            }
        }
        return (nearest, direction)
    }

    /// A place on a bank: how far along the course (0 at the top, 1 at the
    /// bottom), on which side (−1 on the left going down, 1 on the right),
    /// and how far from the water's edge, in points.
    func bank(along: CGFloat, side: CGFloat, out: CGFloat) -> CGPoint {
        let s = samples[min(max(Int(along * CGFloat(samples.count - 1)), 0), samples.count - 1)]
        let reach = (s.halfWidth + out) * side
        // Going down, the right of the screen is at the flow's left.
        return CGPoint(x: s.point.x - s.direction.dy * reach, y: s.point.y + s.direction.dx * reach)
    }
}
