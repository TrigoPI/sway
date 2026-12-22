import AppKit
import SpriteKit

/// What the zen garden's sand is raked around: a patch of grass under each
/// desktop icon, and a few stones of the garden's own, in beds of moss,
/// where no icon is. The sand's shader rakes rings around them and draws
/// them, from a field worked out here only when the icons move: the
/// distance to the nearest one, those close together melted into one shape
/// so they share their rings.
enum ZenStones {
    enum Tuning {
        /// A patch of grass's size against its icon area's, before the
        /// moss's width around it.
        static let iconScale: CGFloat = 0.9
        /// How readily neighbouring stones melt into one shape, in points.
        static let merge: CGFloat = 16
        /// How far a stone's outline wanders in and out, in points; the
        /// wander fades outwards, so the rings round off away from the stone.
        static let wander: CGFloat = 5
        /// The garden's own stones stay this far from any icon area, in points.
        static let iconClearance: CGFloat = 100
        /// Texels per point: the distance is smooth, so half resolution is enough.
        static let resolution: CGFloat = 0.5
    }

    /// The distances the field holds, in points. Must match `LOW` and `HIGH`.
    static let range: ClosedRange<CGFloat> = -30...90

    /// Inside a patch of grass the field stops here instead of going
    /// negative, so the shader draws neither a stone nor its shadow there:
    /// past the shadow's reach, short of the moss's ragged edge.
    private static let grass: CGFloat = 7

    /// A stone, or a patch of grass: a rounded rectangle, its corners as round as its narrow side allows.
    struct Stone: Equatable {
        var center: CGPoint
        var size: CGSize
        var isGrass = false
    }

    static func stones(icons: [CGRect], in size: CGSize) -> [Stone] {
        let fromIcons = icons.map {
            Stone(center: CGPoint(x: $0.midX, y: $0.midY),
                  size: CGSize(width: $0.width * Tuning.iconScale, height: $0.height * Tuning.iconScale),
                  isGrass: true)
        }
        // The garden's own, in groups as shares of the screen, each stone
        // offset in points; a group any icon area comes near is left out.
        let groups: [(x: CGFloat, y: CGFloat, stones: [(dx: CGFloat, dy: CGFloat, w: CGFloat, h: CGFloat)])] = [
            (0.19, 0.32, [(0, 0, 124, 92), (104, -56, 66, 52), (-92, 44, 42, 36)]),
            (0.58, 0.68, [(0, 0, 96, 74)]),
        ]
        let garden = groups.flatMap { group -> [Stone] in
            let stones = group.stones.map {
                Stone(center: CGPoint(x: group.x * size.width + $0.dx, y: group.y * size.height + $0.dy),
                      size: CGSize(width: $0.w, height: $0.h))
            }
            let near = stones.contains { stone in
                let reach = CGRect(x: stone.center.x - stone.size.width / 2, y: stone.center.y - stone.size.height / 2,
                                   width: stone.size.width, height: stone.size.height)
                    .insetBy(dx: -Tuning.iconClearance, dy: -Tuning.iconClearance)
                return icons.contains { $0.intersects(reach) }
            }
            return near ? [] : stones
        }
        return fromIcons + garden
    }

    /// The field over the screen: the distance to the nearest stone in red
    /// (over `range`; negative inside a stone) and the direction away from
    /// the stones in green and blue (−1…1 as 0…1). Alpha stays opaque:
    /// SpriteKit takes the data as premultiplied.
    static func field(for stones: [Stone], size: CGSize) -> SKTexture {
        let width = max(Int((size.width * Tuning.resolution).rounded(.up)), 1)
        let height = max(Int((size.height * Tuning.resolution).rounded(.up)), 1)
        let step = 1 / Tuning.resolution
        var distances = [CGFloat](repeating: range.upperBound, count: width * height)
        // Each stone only reaches so far; the rest of the screen keeps the far value.
        let reach = range.upperBound + Tuning.merge * log(8) + Tuning.wander
        for row in 0..<height {
            let y = (CGFloat(row) + 0.5) * step
            for column in 0..<width {
                let p = CGPoint(x: (CGFloat(column) + 0.5) * step, y: y)
                distances[row * width + column] = distance(at: p, stones: stones, reach: reach)
            }
        }
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        let span = range.upperBound - range.lowerBound
        for row in 0..<height {
            for column in 0..<width {
                let i = row * width + column
                let d = distances[i]
                // The direction from the field's slope, across two texels.
                let left = distances[row * width + max(column - 1, 0)]
                let right = distances[row * width + min(column + 1, width - 1)]
                let below = distances[max(row - 1, 0) * width + column]
                let above = distances[min(row + 1, height - 1) * width + column]
                var gx = right - left, gy = above - below
                let length = hypot(gx, gy)
                if length > 0.0001 { gx /= length; gy /= length } else { gx = 0; gy = 0 }
                bytes[i * 4] = byte((d - range.lowerBound) / span)
                bytes[i * 4 + 1] = byte(gx * 0.5 + 0.5)
                bytes[i * 4 + 2] = byte(gy * 0.5 + 0.5)
            }
        }
        let texture = SKTexture(data: Data(bytes), size: CGSize(width: width, height: height))
        texture.filteringMode = .linear
        return texture
    }

    /// The distance to the stones' shape, in points: negative inside.
    private static func distance(at p: CGPoint, stones: [Stone], reach: CGFloat) -> CGFloat {
        // A smooth minimum (log-sum-exp) melts stones that come close into one shape.
        let k = Tuning.merge
        var sum: CGFloat = 0
        var nearest = range.upperBound
        var onGrass = false
        for stone in stones {
            guard abs(p.x - stone.center.x) < stone.size.width / 2 + reach,
                  abs(p.y - stone.center.y) < stone.size.height / 2 + reach else { continue }
            let d = roundedRectDistance(p, stone)
            if d < nearest {
                nearest = d
                onGrass = stone.isGrass
            }
            sum += exp(-d / k)
        }
        guard sum > 0 else { return range.upperBound }
        let merged = min(-k * log(sum), nearest)
        // The outline wanders near the stones and rounds off away from them.
        let fade = exp(-max(merged, 0) / 40)
        let d = min(merged + Tuning.wander * fade * outlineNoise(p), range.upperBound)
        return onGrass ? max(d, grass) : d
    }

    private static func roundedRectDistance(_ p: CGPoint, _ stone: Stone) -> CGFloat {
        let r = min(stone.size.width, stone.size.height) / 2
        let qx = abs(p.x - stone.center.x) - (stone.size.width / 2 - r)
        let qy = abs(p.y - stone.center.y) - (stone.size.height / 2 - r)
        let outside = hypot(max(qx, 0), max(qy, 0))
        return outside + min(max(qx, qy), 0) - r
    }

    /// Smooth noise in −1…1, fixed in screen space.
    private static func outlineNoise(_ p: CGPoint) -> CGFloat {
        0.7 * valueNoise(p.x / 38, p.y / 38) + 0.3 * valueNoise(p.x / 14 + 17.3, p.y / 14 - 4.1)
    }

    private static func valueNoise(_ x: CGFloat, _ y: CGFloat) -> CGFloat {
        let x0 = floor(x), y0 = floor(y)
        let fx = x - x0, fy = y - y0
        let ux = fx * fx * (3 - 2 * fx), uy = fy * fy * (3 - 2 * fy)
        func corner(_ i: CGFloat, _ j: CGFloat) -> CGFloat {
            var h = UInt64(bitPattern: Int64(i)) &* 0x9E37_79B9_7F4A_7C15
                ^ UInt64(bitPattern: Int64(j)) &* 0xC2B2_AE3D_27D4_EB4F
            h ^= h >> 29
            h = h &* 0xBF58_476D_1CE4_E5B9
            h ^= h >> 32
            return CGFloat(h & 0xFFFF) / 0xFFFF * 2 - 1
        }
        let top = corner(x0, y0) + (corner(x0 + 1, y0) - corner(x0, y0)) * ux
        let bottom = corner(x0, y0 + 1) + (corner(x0 + 1, y0 + 1) - corner(x0, y0 + 1)) * ux
        return top + (bottom - top) * uy
    }

    private static func byte(_ unit: CGFloat) -> UInt8 {
        UInt8((min(max(unit, 0), 1) * 255).rounded())
    }
}
