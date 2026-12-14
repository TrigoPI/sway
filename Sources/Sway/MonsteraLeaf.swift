import AppKit
import SpriteKit

/// Procedural monstera leaves: a heart-shaped blade with splits cut in from
/// the margin, holes along the midrib, and a stem.
///
/// The image is laid out for a sprite anchored at the bottom of the stem
/// (`anchorPoint` (0.5, 0)), so a leaf pivots where its stem starts.
enum MonsteraLeaf {
    /// Texture width over height.
    static let aspectRatio: CGFloat = 1.08

    /// Blade length as a fraction of the image height. Below the blade are the
    /// lobes (0.18) and the stem (0.35); a little room is left above the tip.
    private static let bladeFraction: CGFloat = 1 / 1.6

    static func texture(seed: UInt64, height: Int) -> SKTexture {
        SKTexture(cgImage: image(seed: seed, height: height))
    }

    static func image(seed: UInt64, height: Int) -> CGImage {
        var random = SeededRandom(seed: seed)
        let width = Int(CGFloat(height) * aspectRatio)
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { fatalError("Could not create a bitmap context for a leaf") }

        // Leaf coordinates: origin where the midrib meets the stem, blade along +y.
        let length = CGFloat(height) * bladeFraction
        context.translateBy(x: CGFloat(width) / 2, y: 0.53 * length)

        let shape = Shape(length: length, random: &random)
        let blade = shape.bladePath()

        drawBlade(blade, shape: shape, in: context)
        drawVeins(shape: shape, in: context)
        cutSplitsAndHoles(shape: shape, random: &random, in: context)
        drawStem(shape: shape, in: context)

        guard let image = context.makeImage() else { fatalError("Could not render a leaf") }
        return image
    }

    private enum Palette {
        static let bladeEdge = NSColor(calibratedHue: 0.39, saturation: 0.62, brightness: 0.24, alpha: 1).cgColor
        static let bladeMiddle = NSColor(calibratedHue: 0.36, saturation: 0.55, brightness: 0.44, alpha: 1).cgColor
        static let vein = NSColor(calibratedHue: 0.31, saturation: 0.42, brightness: 0.58, alpha: 0.55).cgColor
        static let stem = NSColor(calibratedHue: 0.34, saturation: 0.5, brightness: 0.36, alpha: 1).cgColor
    }

    /// The random proportions of one leaf.
    private struct Shape {
        let length: CGFloat
        /// Half-widths of the right and left side; slightly different for a natural look.
        let rightWidth: CGFloat
        let leftWidth: CGFloat
        /// Where each lateral vein leaves the midrib, as a fraction of the length.
        let veins: [CGFloat]

        init(length: CGFloat, random: inout SeededRandom) {
            self.length = length
            rightWidth = length * CGFloat.random(in: 0.46...0.52, using: &random)
            leftWidth = length * CGFloat.random(in: 0.46...0.52, using: &random)
            let count = Int.random(in: 6...8, using: &random)
            veins = (0..<count).map { index in
                let t = CGFloat(index) / CGFloat(count)
                return 0.05 + t * 0.82 + CGFloat.random(in: -0.015...0.015, using: &random)
            }
        }

        var sinus: CGPoint { CGPoint(x: 0, y: 0.03 * length) }
        var tip: CGPoint { CGPoint(x: 0, y: length) }

        /// The heart-shaped outline: tip, widest point, lobe, sinus, on each side.
        func bladePath() -> CGPath {
            let path = CGMutablePath()
            let l = length
            path.move(to: tip)
            // Right side, from the tip down to the sinus.
            let r = rightWidth
            path.addCurve(to: CGPoint(x: r, y: 0.38 * l),
                          control1: CGPoint(x: 0.12 * r, y: 0.93 * l), control2: CGPoint(x: r, y: 0.78 * l))
            path.addCurve(to: CGPoint(x: 0.45 * r, y: -0.18 * l),
                          control1: CGPoint(x: r, y: 0.1 * l), control2: CGPoint(x: 0.8 * r, y: -0.18 * l))
            path.addCurve(to: sinus,
                          control1: CGPoint(x: 0.2 * r, y: -0.18 * l), control2: CGPoint(x: 0.05 * r, y: -0.05 * l))
            // Left side, mirrored, from the sinus back up to the tip.
            let w = leftWidth
            path.addCurve(to: CGPoint(x: -0.45 * w, y: -0.18 * l),
                          control1: CGPoint(x: -0.05 * w, y: -0.05 * l), control2: CGPoint(x: -0.2 * w, y: -0.18 * l))
            path.addCurve(to: CGPoint(x: -w, y: 0.38 * l),
                          control1: CGPoint(x: -0.8 * w, y: -0.18 * l), control2: CGPoint(x: -w, y: 0.1 * l))
            path.addCurve(to: tip,
                          control1: CGPoint(x: -w, y: 0.78 * l), control2: CGPoint(x: -0.12 * w, y: 0.93 * l))
            path.closeSubpath()
            return path
        }

        /// A point on the lateral vein that leaves the midrib at `t`, at
        /// `distance` from the midrib. `side` is 1 for right, -1 for left.
        /// Veins head down and out in the lobes, up and out near the tip, and
        /// bend slightly towards the tip as they go.
        func veinPoint(t: CGFloat, distance: CGFloat, side: CGFloat) -> CGPoint {
            let start = CGPoint(x: 0, y: t * length)
            let angle = -0.5 + t * 1.45 + 0.35 * distance / length
            return CGPoint(x: start.x + side * cos(angle) * distance,
                           y: start.y + sin(angle) * distance)
        }

        /// The direction of that vein at `distance`, for orienting holes.
        func veinAngle(t: CGFloat, distance: CGFloat, side: CGFloat) -> CGFloat {
            let angle = -0.5 + t * 1.45 + 0.7 * distance / length
            return side > 0 ? angle : .pi - angle
        }
    }

    private static func drawBlade(_ blade: CGPath, shape: Shape, in context: CGContext) {
        context.saveGState()
        context.addPath(blade)
        context.clip()
        // Lighter along the midrib, darker towards the margins.
        let gradient = CGGradient(
            colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
            colors: [Palette.bladeEdge, Palette.bladeMiddle, Palette.bladeEdge] as CFArray,
            locations: [0, 0.5, 1]
        )!
        context.drawLinearGradient(
            gradient,
            start: CGPoint(x: -shape.leftWidth, y: 0), end: CGPoint(x: shape.rightWidth, y: 0),
            options: []
        )
        context.restoreGState()
    }

    private static func drawVeins(shape: Shape, in context: CGContext) {
        context.saveGState()
        context.addPath(shape.bladePath())
        context.clip()
        context.setStrokeColor(Palette.vein)
        context.setLineCap(.round)

        context.setLineWidth(shape.length * 0.014)
        context.move(to: shape.sinus)
        context.addLine(to: CGPoint(x: 0, y: shape.length * 0.94))
        context.strokePath()

        context.setLineWidth(shape.length * 0.005)
        for t in shape.veins {
            for side: CGFloat in [1, -1] {
                let reach = (side > 0 ? shape.rightWidth : shape.leftWidth) * 1.3
                context.move(to: shape.veinPoint(t: t, distance: 0, side: side))
                for step in 1...12 {
                    context.addLine(to: shape.veinPoint(t: t, distance: reach * CGFloat(step) / 12, side: side))
                }
            }
        }
        context.strokePath()
        context.restoreGState()
    }

    /// Splits run between two veins from beyond the margin inwards, narrowing
    /// to a point; holes sit between the veins closer to the midrib.
    private static func cutSplitsAndHoles(shape: Shape, random: inout SeededRandom, in context: CGContext) {
        context.saveGState()
        context.setBlendMode(.clear)

        for (index, vein) in shape.veins.enumerated() {
            let next = index + 1 < shape.veins.count ? shape.veins[index + 1] : 0.97
            let t = (vein + next) / 2
            // The tip of the leaf stays whole.
            guard t < 0.85 else { continue }

            for side: CGFloat in [1, -1] {
                let halfWidth = side > 0 ? shape.rightWidth : shape.leftWidth
                let inner = halfWidth * CGFloat.random(in: 0.18...0.42, using: &random)
                let outer = halfWidth * 1.4
                let maxGap = shape.length * CGFloat.random(in: 0.045...0.075, using: &random)

                // A wedge along the curve between the two veins.
                var upper: [CGPoint] = []
                var lower: [CGPoint] = []
                let steps = 14
                for step in 0...steps {
                    let u = CGFloat(step) / CGFloat(steps)
                    let distance = inner + (outer - inner) * u
                    let center = shape.veinPoint(t: t, distance: distance, side: side)
                    let angle = shape.veinAngle(t: t, distance: distance, side: side)
                    let gap = maxGap * pow(u, 0.75) / 2
                    let normal = CGPoint(x: -sin(angle), y: cos(angle))
                    upper.append(CGPoint(x: center.x + normal.x * gap, y: center.y + normal.y * gap))
                    lower.append(CGPoint(x: center.x - normal.x * gap, y: center.y - normal.y * gap))
                }
                context.addLines(between: upper + lower.reversed())
                context.closePath()
                context.fillPath()

                // Holes only where the split leaves room, and not in the lobes or tip.
                guard t > 0.12, t < 0.78, Bool.random(using: &random) || Bool.random(using: &random) else { continue }
                let holeDistance = halfWidth * CGFloat.random(in: 0.07...0.12, using: &random)
                let holeLength = halfWidth * CGFloat.random(in: 0.08...0.13, using: &random)
                guard holeDistance + holeLength < inner - halfWidth * 0.05 else { continue }
                let center = shape.veinPoint(t: t, distance: holeDistance + holeLength / 2, side: side)
                let angle = shape.veinAngle(t: t, distance: holeDistance, side: side)
                context.saveGState()
                context.translateBy(x: center.x, y: center.y)
                context.rotate(by: angle)
                let holeWidth = holeLength * CGFloat.random(in: 0.4...0.55, using: &random)
                context.fillEllipse(in: CGRect(x: -holeLength / 2, y: -holeWidth / 2, width: holeLength, height: holeWidth))
                context.restoreGState()
            }
        }
        context.restoreGState()
    }

    private static func drawStem(shape: Shape, in context: CGContext) {
        let bottom = CGPoint(x: 0, y: -0.53 * shape.length)
        let path = CGMutablePath()
        path.move(to: bottom)
        path.addQuadCurve(to: shape.sinus, control: CGPoint(x: shape.length * 0.04, y: -0.25 * shape.length))
        context.saveGState()
        context.setStrokeColor(Palette.stem)
        context.setLineCap(.round)
        context.setLineWidth(shape.length * 0.022)
        context.addPath(path)
        context.strokePath()
        context.restoreGState()
    }
}

/// A small deterministic generator (SplitMix64), so a seed always gives the same leaf.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
