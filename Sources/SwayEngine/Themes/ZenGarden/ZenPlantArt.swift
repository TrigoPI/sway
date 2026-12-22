import AppKit
import SpriteKit

/// Draws the zen garden's plants (`ZenPlants`) in pieces, one for each
/// branch that swings on its own, its shadow under it. They are built from
/// many small strokes and leaves, each lit from the top left by where it
/// sits on the plant's round shape, like the sand's furrows.
enum ZenPlantArt {
    private typealias Color = SIMD3<Double>

    /// One branch, from its foot to its tip, drawn as it lies at rest.
    struct Piece {
        let image: CGImage
        let size: CGSize
        /// Its foot in the image, as shares of its size.
        let anchor: CGPoint
        /// From the plant's middle to its foot, and from its foot to its tip.
        let foot: CGPoint
        let reach: CGVector
        /// Half its leaves' width, in points.
        let halfWidth: CGFloat
    }

    /// The pieces, back to front.
    static func draw(_ kind: ZenPlants.Kind, radius: CGFloat, random: inout SeededRandom) -> [Piece] {
        switch kind {
        case .pine: pine(radius, &random)
        case .bush(let flowers): [bush(radius, flowers: flowers, &random)]
        case .fern: fern(radius, &random)
        case .grass: grass(radius, &random)
        case .rosettes(let turns): foliage(radius, turns: turns, maple: false, &random)
        case .maple(let turns): foliage(radius, turns: turns, maple: true, &random)
        }
    }

    /// Draws a piece running from `foot` to `tip`, around the plant's
    /// middle, everything in it within `halfWidth` of `spine`.
    private static func piece(from foot: CGPoint, to tip: CGPoint, spine: [CGPoint] = [], halfWidth: CGFloat,
                              shadow: (offset: CGFloat, blur: CGFloat, alpha: CGFloat),
                              draw: (CGContext) -> Void) -> Piece {
        let scale = ZenPlants.Tuning.scale
        var box = CGRect(origin: foot, size: .zero)
        for p in spine + [tip] { box = box.union(CGRect(origin: p, size: .zero)) }
        box = box.insetBy(dx: -halfWidth - 2, dy: -halfWidth - 2)
        let blur = shadow.blur + 1
        box = CGRect(x: box.minX - max(blur - shadow.offset, 0), y: box.minY - shadow.offset - blur,
                     width: box.width + max(blur - shadow.offset, 0) + shadow.offset + blur,
                     height: box.height + shadow.offset + blur + max(blur - shadow.offset, 0))
        func canvas() -> CGContext {
            let context = Bitmap.context(width: box.width * scale, height: box.height * scale)
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -box.minX, y: -box.minY)
            context.setLineCap(.round)
            return context
        }
        let bare = canvas()
        draw(bare)
        let whole = canvas()
        // A shadow's offset and blur are in pixels, whatever the scale.
        whole.setShadow(offset: CGSize(width: shadow.offset * scale, height: -shadow.offset * scale),
                        blur: shadow.blur * scale, color: CGColor(srgbRed: 0.05, green: 0.06, blue: 0.08, alpha: shadow.alpha))
        // Whole pixels, so the copy stays sharp.
        let size = CGSize(width: CGFloat(bare.width) / scale, height: CGFloat(bare.height) / scale)
        whole.draw(bare.makeImage()!, in: CGRect(origin: box.origin, size: size))
        return Piece(image: whole.makeImage()!, size: size,
                     anchor: CGPoint(x: (foot.x - box.minX) / size.width, y: (foot.y - box.minY) / size.height),
                     foot: foot, reach: CGVector(dx: tip.x - foot.x, dy: tip.y - foot.y), halfWidth: halfWidth)
    }

    // MARK: - Light and colour

    /// How a round shape catches the light at (x, y), each −1…1 across it.
    private static func light(_ x: CGFloat, _ y: CGFloat) -> CGFloat {
        let z = sqrt(max(1 - x * x - y * y, 0))
        return max((-0.55 * x + 0.62 * y + 0.56 * z), 0)
    }

    private static func color(_ dark: Color, _ bright: Color, _ k: CGFloat, alpha: CGFloat = 1) -> CGColor {
        let c = dark + (bright - dark) * Double(min(max(k, 0), 1))
        return CGColor(srgbRed: c.x, green: c.y, blue: c.z, alpha: alpha)
    }

    private static func inDisc(_ random: inout SeededRandom) -> CGPoint {
        let r = sqrt(CGFloat.random(in: 0...1, using: &random)), a = CGFloat.random(in: 0..<(2 * .pi), using: &random)
        return CGPoint(x: r * cos(a), y: r * sin(a))
    }

    // MARK: - Plants

    /// Pads of needles, each at the end of its crooked branch, the lower ones darker.
    private static func pine(_ radius: CGFloat, _ random: inout SeededRandom) -> [Piece] {
        let pads: [(x: CGFloat, y: CGFloat, r: CGFloat)] = [
            (0.55, -0.42, 0.27), (-0.60, -0.38, 0.29), (0.66, 0.22, 0.27), (-0.05, -0.68, 0.24), (-0.68, 0.24, 0.27),
            (0.32, 0.66, 0.28), (-0.30, 0.62, 0.32), (0.24, -0.14, 0.30), (-0.24, 0.04, 0.36), (0.12, 0.30, 0.33),
        ]
        return pads.enumerated().map { index, pad in
            let height = CGFloat(index) / CGFloat(pads.count - 1)
            let r = pad.r * radius
            let end = CGPoint(x: pad.x * radius, y: pad.y * radius)
            let trunk = CGPoint(x: radius * 0.02, y: -radius * 0.02)
            // Each pad shades the ones below it.
            return piece(from: trunk, to: end, halfWidth: r + 6, shadow: (9, 8, 0.55)) { c in
                c.move(to: trunk)
                c.addQuadCurve(to: end, control: CGPoint(x: end.x * 0.45 - end.y * 0.22, y: end.y * 0.45 + end.x * 0.22))
                c.setStrokeColor(CGColor(srgbRed: 0.27, green: 0.18, blue: 0.12, alpha: 1))
                c.setLineWidth(radius * 0.05)
                c.strokePath()
                c.setFillColor(CGColor(srgbRed: 0.05, green: 0.14, blue: 0.10, alpha: 1))
                c.fillEllipse(in: CGRect(x: end.x - r * 0.88, y: end.y - r * 0.88, width: r * 1.76, height: r * 1.76))
                let count = Int(r * r * 1.5)
                for n in 0..<count {
                    // From the rim in, so the crown lies on top.
                    let k = CGFloat(n) / CGFloat(count)
                    let a = CGFloat.random(in: 0..<(2 * .pi), using: &random)
                    let d = sqrt(1 - k) * .random(in: 0.86...1, using: &random) * (0.90 + 0.10 * sin(a * 5 + CGFloat(index)))
                    let x = d * cos(a), y = d * sin(a)
                    let lit = light(x * 0.95, y * 0.95)
                    let tone = lit * 0.80 + height * 0.10 - 0.04 + .random(in: -0.16...0.20, using: &random)
                    let from = CGPoint(x: pad.x * radius + x * r, y: pad.y * radius + y * r)
                    let turn = a + .random(in: -0.8...0.8, using: &random)
                    let long = CGFloat.random(in: 3.5...7, using: &random)
                    c.move(to: from)
                    c.addLine(to: CGPoint(x: from.x + cos(turn) * long, y: from.y + sin(turn) * long))
                    c.setStrokeColor(color(Color(0.04, 0.14, 0.11), Color(0.60, 0.78, 0.42), tone))
                    c.setLineWidth(0.9)
                    c.strokePath()
                }
            }
        }
    }

    /// A clipped bush: a dome of tiny leaves, some with flowers.
    private static func bush(_ radius: CGFloat, flowers: Bool, _ random: inout SeededRandom) -> Piece {
        piece(from: .zero, to: .zero, halfWidth: radius * 1.1 + 3, shadow: (7, 6, 0.5)) {
            bush($0, radius, flowers: flowers, &random)
        }
    }

    private static func bush(_ c: CGContext, _ radius: CGFloat, flowers: Bool, _ random: inout SeededRandom) {
        let wobble = CGFloat.random(in: 0..<6, using: &random)
        func outline(_ a: CGFloat) -> CGFloat { 0.95 + 0.035 * sin(a * 3 + wobble) + 0.02 * sin(a * 7 - wobble) }
        c.setFillColor(CGColor(srgbRed: 0.10, green: 0.20, blue: 0.08, alpha: 1))
        c.fillEllipse(in: CGRect(x: -radius * 0.93, y: -radius * 0.93, width: radius * 1.86, height: radius * 1.86))
        let count = Int(radius * radius * 2.2)
        for n in 0..<count {
            let k = CGFloat(n) / CGFloat(count)
            let a = CGFloat.random(in: 0..<(2 * .pi), using: &random)
            let d = sqrt(1 - k) * outline(a)
            let x = d * cos(a), y = d * sin(a)
            let tone = light(x, y) * 0.85 + .random(in: -0.20...0.16, using: &random)
            c.setFillColor(color(Color(0.09, 0.20, 0.07), Color(0.60, 0.74, 0.27), tone))
            leaf(c, at: CGPoint(x: x * radius, y: y * radius), turn: .random(in: 0..<(2 * .pi), using: &random),
                 long: .random(in: 2.2...3.6, using: &random), wide: 1.7)
        }
        guard flowers else { return }
        for _ in 0..<Int(radius * 1.1) {
            let at = inDisc(&random)
            let tone = light(at.x, at.y)
            let p = CGPoint(x: at.x * radius * 0.88, y: at.y * radius * 0.88)
            let turn = CGFloat.random(in: 0..<2, using: &random)
            c.setFillColor(color(Color(0.62, 0.25, 0.42), Color(1.0, 0.74, 0.84), tone * 0.9 + 0.15))
            for petal in 0..<5 {
                let a = turn + CGFloat(petal) * 2 * .pi / 5
                c.fillEllipse(in: CGRect(x: p.x + cos(a) * 1.3 - 1.1, y: p.y + sin(a) * 1.3 - 1.1, width: 2.2, height: 2.2))
            }
            c.setFillColor(CGColor(srgbRed: 0.98, green: 0.86, blue: 0.52, alpha: 1))
            c.fillEllipse(in: CGRect(x: p.x - 0.6, y: p.y - 0.6, width: 1.2, height: 1.2))
        }
    }

    /// Fronds arching out of one foot, their leaflets shorter to the tip.
    private static func fern(_ radius: CGFloat, _ random: inout SeededRandom) -> [Piece] {
        var fronds: [Piece] = []
        for layer in 0..<2 {
            let count = layer == 0 ? 9 : 6
            let offset = CGFloat.random(in: 0..<1, using: &random)
            for n in 0..<count {
                let a = (CGFloat(n) + offset) / CGFloat(count) * 2 * .pi + .random(in: -0.15...0.15, using: &random)
                let long = radius * (layer == 0 ? .random(in: 0.88...1.05, using: &random) : .random(in: 0.5...0.68, using: &random))
                let bend = CGFloat.random(in: -0.35...0.35, using: &random)
                let steps = Int(long / 1.7)
                func along(_ k: CGFloat) -> CGPoint { CGPoint(x: cos(a + bend * k) * long * k, y: sin(a + bend * k) * long * k) }
                fronds.append(piece(from: .zero, to: along(1), spine: [along(0.5)], halfWidth: radius * 0.21 + 2, shadow: (4, 4, 0.3)) { c in
                    for s in 1...steps {
                        let k = CGFloat(s) / CGFloat(steps)
                        let turn = a + bend * k
                        let p = CGPoint(x: cos(turn) * long * k, y: sin(turn) * long * k)
                        let reach = radius * 0.21 * sin(.pi * min(k * 0.86 + 0.14, 1)) + 0.8
                        let lit = light(cos(turn) * k * 0.7, sin(turn) * k * 0.7)
                        for side: CGFloat in [-1, 1] {
                            let tone = lit * 0.7 + (side * sin(turn + 0.8) > 0 ? 0.16 : -0.02) + CGFloat(layer) * 0.12
                                + .random(in: -0.06...0.06, using: &random)
                            c.setFillColor(color(Color(0.10, 0.25, 0.08), Color(0.52, 0.76, 0.28), tone))
                            leaf(c, at: p, turn: turn + side * 1.05, long: reach, wide: 1.5)
                        }
                    }
                })
            }
        }
        return fronds
    }

    /// A tuft of long blades falling outwards.
    private static func grass(_ radius: CGFloat, _ random: inout SeededRandom) -> [Piece] {
        // A few blades to a piece, side by side.
        let count = 6
        return (0..<count).map { part in
            let middle = (CGFloat(part) + 0.5) / CGFloat(count) * 2 * .pi
            let tip = CGPoint(x: cos(middle) * radius, y: sin(middle) * radius)
            return piece(from: .zero, to: tip, halfWidth: radius * 0.8, shadow: (4, 4, 0.3)) { c in
                for n in 0..<8 {
                    let a = middle + .random(in: -0.55...0.55, using: &random)
                    let long = radius * .random(in: 0.55...1.05, using: &random) * (1 - CGFloat(n) / 8 * 0.3)
                    let bend = CGFloat.random(in: -0.6...0.6, using: &random)
                    let tip = CGPoint(x: cos(a + bend) * long, y: sin(a + bend) * long)
                    let tone = 0.25 + light(cos(a) * 0.7, sin(a) * 0.7) * 0.6 + .random(in: -0.12...0.12, using: &random)
                    let middle = CGPoint(x: cos(a) * long * 0.6, y: sin(a) * long * 0.6)
                    let across = CGPoint(x: -sin(a) * 1.0, y: cos(a) * 1.0)
                    c.move(to: CGPoint(x: -across.x, y: -across.y))
                    c.addQuadCurve(to: tip, control: CGPoint(x: middle.x - across.x, y: middle.y - across.y))
                    c.addQuadCurve(to: CGPoint(x: across.x, y: across.y), control: CGPoint(x: middle.x + across.x, y: middle.y + across.y))
                    c.setFillColor(color(Color(0.15, 0.27, 0.09), Color(0.72, 0.80, 0.38), tone))
                    c.fillPath()
                }
            }
        }
    }

    // MARK: - Tall grass

    /// Where a tuft's foot is, as a share of its texture's height.
    static let tuftFoot: CGFloat = 0.12

    static func tuftSize(height: CGFloat) -> CGSize {
        CGSize(width: height * 1.8, height: height * 1.35)
    }

    /// Tufts of tall grass (`ZenGrass`), a few blades fanning up from one
    /// foot, some in seed; packed in one atlas so they draw in one pass.
    static func tufts(count: Int, height: CGFloat) -> [SKTexture] {
        let scale = ZenPlants.Tuning.scale
        let size = tuftSize(height: height)
        var random = SeededRandom(seed: 0x7F_A11)
        var images: [String: CGImage] = [:]
        for kind in 0..<count {
            let c = Bitmap.context(width: size.width * scale, height: size.height * scale)
            c.scaleBy(x: scale, y: scale)
            c.translateBy(x: size.width / 2, y: size.height * tuftFoot)
            let blades = 15
            for n in 0..<blades {
                // The outer blades first, the upright ones over them.
                let k = 1 - CGFloat(n) / CGFloat(blades)
                let side: CGFloat = n % 2 == 0 ? 1 : -1
                let lean = side * k * .random(in: 0.25...0.6, using: &random)
                let long = height * .random(in: 0.62...1, using: &random) * (1 - 0.2 * k)
                let foot = CGPoint(x: side * k * 6, y: .random(in: -1...1, using: &random))
                let tip = CGPoint(x: foot.x + sin(lean) * long * 1.1, y: foot.y + cos(lean) * long)
                let middle = CGPoint(x: foot.x + sin(lean) * long * 0.28, y: foot.y + long * 0.6)
                let wide = CGFloat.random(in: 0.9...1.4, using: &random)
                // Lit from the left, dark at the foot.
                let tone = 0.55 - lean * 0.45 + .random(in: -0.12...0.12, using: &random)
                c.saveGState()
                c.move(to: CGPoint(x: foot.x - wide, y: foot.y))
                c.addQuadCurve(to: tip, control: CGPoint(x: middle.x - wide * 0.8, y: middle.y))
                c.addQuadCurve(to: CGPoint(x: foot.x + wide, y: foot.y), control: CGPoint(x: middle.x + wide * 0.8, y: middle.y))
                c.clip()
                let shades = [color(Color(0.09, 0.19, 0.05), Color(0.22, 0.36, 0.10), tone),
                              color(Color(0.36, 0.52, 0.17), Color(0.74, 0.82, 0.38), tone)]
                c.drawLinearGradient(CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: shades as CFArray, locations: [0, 1])!,
                                     start: foot, end: tip, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                c.restoreGState()
                if kind % 4 == 0, n >= blades - 4 {
                    // A head of seed at the tip.
                    for grain in 0..<5 {
                        let along = 1 - CGFloat(grain) * 0.055
                        let x = foot.x + (tip.x - foot.x) * along + (grain % 2 == 0 ? 0.6 : -0.6)
                        let y = foot.y + (tip.y - foot.y) * along
                        c.setFillColor(color(Color(0.62, 0.52, 0.26), Color(0.93, 0.84, 0.55), tone))
                        c.fillEllipse(in: CGRect(x: x - 0.8, y: y - 1.2, width: 1.6, height: 2.4))
                    }
                }
            }
            images["\(kind)"] = c.makeImage()!
        }
        let textures = Bitmap.atlas(images, filtering: .linear)
        return (0..<count).map { textures["\($0)"]! }
    }

    /// Boughs reaching out of the middle over a range of directions, in
    /// turns, each a twig carrying its leaves.
    private static func foliage(_ radius: CGFloat, turns: ClosedRange<CGFloat>, maple: Bool, _ random: inout SeededRandom) -> [Piece] {
        let limbs = Int((turns.upperBound - turns.lowerBound) * 28)
        // Shuffled, so neighbours overlap either way.
        return (0..<limbs).shuffled(using: &random).enumerated().map { depth, n in
            let share = (CGFloat(n) + 0.5 + .random(in: -0.3...0.3, using: &random)) / CGFloat(limbs)
            let a = (turns.lowerBound + share * (turns.upperBound - turns.lowerBound)) * 2 * .pi
            let long = radius * (0.76 + 0.14 * sin(a * 5 + 1) + .random(in: -0.12...0.10, using: &random))
            let bend = CGFloat.random(in: -0.25...0.25, using: &random)
            func along(_ k: CGFloat) -> CGPoint { CGPoint(x: cos(a + bend * k) * long * k, y: sin(a + bend * k) * long * k) }
            let spread = radius * 0.085
            return piece(from: .zero, to: along(1), spine: [along(0.5)], halfWidth: spread + radius * 0.09, shadow: (18, 10, 0.32)) { c in
                var tips: [CGPoint] = []
                c.move(to: .zero)
                for s in 1...12 {
                    let k = CGFloat(s) / 12
                    let p = along(k)
                    c.addLine(to: p)
                    guard k > 0.35 else { continue }
                    for _ in 0..<2 {
                        tips.append(CGPoint(x: p.x + .random(in: -spread...spread, using: &random),
                                            y: p.y + .random(in: -spread...spread, using: &random)))
                    }
                }
                c.setStrokeColor(CGColor(srgbRed: 0.24, green: 0.16, blue: 0.11, alpha: 1))
                c.setLineWidth(2.2)
                c.strokePath()
                tips.shuffle(using: &random)
                for (index, tip) in tips.enumerated() {
                    // The first drawn lie deepest, in the shade of the others.
                    let height = 0.65 * CGFloat(index) / CGFloat(tips.count) + 0.35 * CGFloat(depth) / CGFloat(limbs)
                    let turn = CGFloat.random(in: 0..<(2 * .pi), using: &random)
                    if maple {
                        let size = radius * .random(in: 0.050...0.075, using: &random)
                        let hue = Double.random(in: 0...1, using: &random)
                        let bright = Color(0.90, 0.24, 0.11) + (Color(0.97, 0.58, 0.18) - Color(0.90, 0.24, 0.11)) * hue
                        c.saveGState()
                        c.translateBy(x: tip.x, y: tip.y)
                        c.rotate(by: turn)
                        c.addPath(ZenLeaves.leafPath(center: .zero, radius: size))
                        c.setFillColor(color(Color(0.30, 0.06, 0.05), bright, 0.15 + height * 0.8 + .random(in: -0.1...0.1, using: &random)))
                        c.fillPath()
                        c.restoreGState()
                    } else {
                        let petals = 8
                        let size = radius * .random(in: 0.062...0.085, using: &random)
                        for petal in 0..<petals {
                            let a = turn + CGFloat(petal) / CGFloat(petals) * 2 * .pi
                            let tone = height * 0.62 + light(cos(a) * 0.75, sin(a) * 0.75) * 0.40 + .random(in: -0.05...0.05, using: &random)
                            c.setFillColor(color(Color(0.05, 0.16, 0.06), Color(0.50, 0.74, 0.24), tone))
                            leaf(c, at: tip, turn: a, long: size, wide: size * 0.30)
                            c.move(to: tip)
                            c.addLine(to: CGPoint(x: tip.x + cos(a) * size * 0.85, y: tip.y + sin(a) * size * 0.85))
                            c.setStrokeColor(color(Color(0.12, 0.26, 0.09), Color(0.74, 0.88, 0.45), tone, alpha: 0.7))
                            c.setLineWidth(0.6)
                            c.strokePath()
                        }
                    }
                }
            }
        }
    }

    /// A pointed leaf from its foot at `p`.
    private static func leaf(_ c: CGContext, at p: CGPoint, turn: CGFloat, long: CGFloat, wide: CGFloat) {
        let tip = CGPoint(x: p.x + cos(turn) * long, y: p.y + sin(turn) * long)
        let middle = CGPoint(x: p.x + cos(turn) * long * 0.5, y: p.y + sin(turn) * long * 0.5)
        let across = CGPoint(x: -sin(turn) * wide, y: cos(turn) * wide)
        c.move(to: p)
        c.addQuadCurve(to: tip, control: CGPoint(x: middle.x + across.x, y: middle.y + across.y))
        c.addQuadCurve(to: p, control: CGPoint(x: middle.x - across.x, y: middle.y - across.y))
        c.fillPath()
    }
}
