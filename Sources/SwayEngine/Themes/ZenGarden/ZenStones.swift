import AppKit
import SpriteKit

/// What the zen garden's sand is raked around: a patch of grass under each
/// desktop icon, and a few stones of the garden's own, in beds of moss,
/// where no icon is, rocks along the stream, and the stream itself between
/// its grassy banks. The sand's shader rakes rings around them and draws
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

    /// The distances to the water's edge its texture holds, in points. Must
    /// match `WATER_LOW` and `WATER_HIGH`.
    static let waterRange: ClosedRange<CGFloat> = -40...24

    /// How far the water stays from an icon's patch, in points: inside the
    /// grass around it.
    private static let iconBank: CGFloat = 8

    /// A stone, or a patch of grass: a rounded rectangle, its corners as round as its narrow side allows.
    struct Stone: Equatable {
        var center: CGPoint
        var size: CGSize
        var isGrass = false
    }

    /// The garden's own groups, as shares of the screen, each piece offset
    /// from the group's middle in points. A group any icon area comes near
    /// is left out as a whole.
    enum Group: CaseIterable {
        case island, trio

        var place: CGPoint {
            switch self {
            case .island: CGPoint(x: 0.60, y: 0.60)
            case .trio: CGPoint(x: 0.36, y: 0.27)
            }
        }

        fileprivate var pieces: [Stone] {
            switch self {
            case .trio:
                return [Stone(center: CGPoint(x: 0, y: 0), size: CGSize(width: 110, height: 82)),
                        Stone(center: CGPoint(x: 94, y: -46), size: CGSize(width: 60, height: 48)),
                        Stone(center: CGPoint(x: -80, y: -34), size: CGSize(width: 40, height: 34))]
            case .island:
                // Grass, ringed with rocks of uneven sizes, with gaps.
                let ring: [(turn: CGFloat, w: CGFloat, h: CGFloat)] = [
                    (0.02, 40, 32), (0.11, 30, 26), (0.19, 44, 30), (0.31, 28, 24), (0.39, 38, 34),
                    (0.50, 32, 40), (0.585, 26, 24), (0.67, 42, 30), (0.79, 30, 28), (0.90, 36, 30),
                ]
                return [Stone(center: .zero, size: CGSize(width: 190, height: 150), isGrass: true)]
                    + ring.map {
                        Stone(center: CGPoint(x: 96 * cos($0.turn * 2 * .pi), y: 77 * sin($0.turn * 2 * .pi)),
                              size: CGSize(width: $0.w, height: $0.h))
                    }
            }
        }

        func position(in size: CGSize) -> CGPoint {
            CGPoint(x: place.x * size.width, y: place.y * size.height)
        }

        fileprivate func stones(in size: CGSize) -> [Stone] {
            let middle = position(in: size)
            return pieces.map {
                Stone(center: CGPoint(x: middle.x + $0.center.x, y: middle.y + $0.center.y),
                      size: $0.size, isGrass: $0.isGrass)
            }
        }

        func isPresent(icons: [CGRect], in size: CGSize) -> Bool {
            !stones(in: size).contains { ZenStones.crowds($0, icons: icons, clearance: Tuning.iconClearance) }
        }
    }

    /// Rocks along the stream: how far down it, on which bank, how far from
    /// the water, and their size, in points.
    private static let bankRocks: [(along: CGFloat, side: CGFloat, out: CGFloat, w: CGFloat, h: CGFloat)] = [
        (0.10, 1, 2, 44, 34), (0.14, 1, 8, 26, 22), (0.27, -1, 2, 38, 44), (0.40, 1, 0, 34, 40),
        (0.445, 1, 6, 24, 22), (0.60, -1, 2, 46, 36), (0.71, 1, 2, 36, 32), (0.755, 1, 4, 24, 26), (0.86, -1, 3, 34, 30),
    ]
    private static let bankClearance: CGFloat = 12

    static func stones(icons: [CGRect], stream: ZenStream, in size: CGSize) -> [Stone] {
        let fromIcons = icons.map {
            Stone(center: CGPoint(x: $0.midX, y: $0.midY),
                  size: CGSize(width: $0.width * Tuning.iconScale, height: $0.height * Tuning.iconScale),
                  isGrass: true)
        }
        let garden = Group.allCases.flatMap { $0.isPresent(icons: icons, in: size) ? $0.stones(in: size) : [] }
        let banks = bankRocks.map {
            Stone(center: stream.bank(along: $0.along, side: $0.side, out: $0.out), size: CGSize(width: $0.w, height: $0.h))
        }.filter { !crowds($0, icons: icons, clearance: bankClearance) }
        return fromIcons + garden + banks
    }

    private static func crowds(_ stone: Stone, icons: [CGRect], clearance: CGFloat) -> Bool {
        let reach = CGRect(x: stone.center.x - stone.size.width / 2, y: stone.center.y - stone.size.height / 2,
                           width: stone.size.width, height: stone.size.height)
            .insetBy(dx: -clearance, dy: -clearance)
        return icons.contains { $0.intersects(reach) }
    }

    /// A screen's worth of the stream, one value a texel of the field: it
    /// never moves, so it is worked out once.
    struct Course {
        fileprivate let width: Int
        fileprivate let height: Int
        fileprivate let distances: [CGFloat]
        fileprivate let directions: [UInt8]

        init(stream: ZenStream, size: CGSize) {
            let step = 1 / Tuning.resolution
            let width = max(Int((size.width * Tuning.resolution).rounded(.up)), 1)
            let height = max(Int((size.height * Tuning.resolution).rounded(.up)), 1)
            var distances = [CGFloat](repeating: 0, count: width * height)
            var directions = [UInt8](repeating: 0, count: width * height * 2)
            for row in 0..<height {
                for column in 0..<width {
                    let p = CGPoint(x: (CGFloat(column) + 0.5) * step, y: (CGFloat(row) + 0.5) * step)
                    let water = stream.water(at: p)
                    let i = row * width + column
                    distances[i] = water.distance
                        + ZenStream.Tuning.wander * exp(-max(water.distance, 0) / 40) * outlineNoise(p)
                    directions[i * 2] = byte(water.direction.dx * 0.5 + 0.5)
                    directions[i * 2 + 1] = byte(water.direction.dy * 0.5 + 0.5)
                }
            }
            self.width = width
            self.height = height
            self.distances = distances
            self.directions = directions
        }
    }

    /// Where the ground is grass, neither rock nor water, for what grows on it.
    struct Ground {
        fileprivate let width: Int
        fileprivate let grass: [Bool]

        func isGrass(at p: CGPoint) -> Bool {
            let column = Int(p.x * Tuning.resolution), row = Int(p.y * Tuning.resolution)
            let i = row * width + column
            return p.x >= 0 && p.y >= 0 && column < width && i < grass.count && grass[i]
        }
    }

    /// Two textures over the screen, alpha opaque in both (SpriteKit takes
    /// the data as premultiplied).
    /// - `field`: the distance to the nearest thing raked around in red
    ///   (over `range`; negative inside a stone only) and the direction
    ///   away from it in green and blue (−1…1 as 0…1).
    /// - `water`: the distance to the water's edge in red (over
    ///   `waterRange`; negative in the water) and the way it flows in green
    ///   and blue. The icons' grass pushes the water back.
    ///
    /// And the ground's grass.
    static func textures(for stones: [Stone], icons: Int, course: Course) -> (field: SKTexture, water: SKTexture, ground: Ground) {
        let width = course.width, height = course.height
        let step = 1 / Tuning.resolution
        var distances = [CGFloat](repeating: range.upperBound, count: width * height)
        var grassy = [Bool](repeating: false, count: width * height)
        var water = [UInt8](repeating: 255, count: width * height * 4)
        // Each stone only reaches so far; the rest of the screen keeps the far value.
        let reach = range.upperBound + Tuning.merge * log(8) + Tuning.wander
        let waterSpan = waterRange.upperBound - waterRange.lowerBound
        for row in 0..<height {
            let y = (CGFloat(row) + 0.5) * step
            for column in 0..<width {
                let i = row * width + column
                let p = CGPoint(x: (CGFloat(column) + 0.5) * step, y: y)
                let near = distance(at: p, stones: stones, icons: icons, stream: course.distances[i], reach: reach)
                distances[i] = near.any
                // The water stops where an icon's grass begins.
                let edge = max(course.distances[i], iconBank - near.icon)
                // Short of the grass's ragged edge, and of the water.
                grassy[i] = near.any >= grass && near.any < grass + 3 && edge > 3
                water[i * 4] = byte((edge - waterRange.lowerBound) / waterSpan)
                water[i * 4 + 1] = course.directions[i * 2]
                water[i * 4 + 2] = course.directions[i * 2 + 1]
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
        func texture(_ data: [UInt8]) -> SKTexture {
            let made = SKTexture(data: Data(data), size: CGSize(width: width, height: height))
            made.filteringMode = .linear
            return made
        }
        return (texture(bytes), texture(water), Ground(width: width, grass: grassy))
    }

    /// The distance to the nearest thing raked around, in points (negative
    /// inside a stone, never less than `grass` on grass or in the water),
    /// and to the nearest icon's patch, one of the first `icons` stones.
    private static func distance(at p: CGPoint, stones: [Stone], icons: Int, stream: CGFloat,
                                 reach: CGFloat) -> (any: CGFloat, icon: CGFloat) {
        // A smooth minimum (log-sum-exp) melts those that come close into one shape.
        let k = Tuning.merge
        var sum: CGFloat = stream < reach ? exp(-max(stream, -60) / k) : 0
        var rocks: CGFloat = 0
        var icon = range.upperBound
        for index in stones.indices {
            let stone = stones[index]
            guard abs(p.x - stone.center.x) < stone.size.width / 2 + reach,
                  abs(p.y - stone.center.y) < stone.size.height / 2 + reach else { continue }
            let d = roundedRectDistance(p, stone)
            let near = exp(-d / k)
            sum += near
            if !stone.isGrass { rocks = max(rocks, near) }
            if index < icons { icon = min(icon, d) }
        }
        guard sum > 0 else { return (range.upperBound, icon) }
        let merged = -k * log(sum)
        // The outline wanders near the stones and rounds off away from them.
        let noise = Tuning.wander * outlineNoise(p)
        var d = max(merged + noise * exp(-max(merged, 0) / 40), grass)
        if rocks > 0 {
            // Stones keep their own outline over the grass and the water.
            d = min(d, -k * log(rocks) + noise)
        }
        return (min(d, range.upperBound), icon)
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
