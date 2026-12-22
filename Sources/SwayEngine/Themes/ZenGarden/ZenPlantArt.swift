import AppKit
import SpriteKit

/// Draws the zen garden's plants (`ZenPlants`), each into one texture with
/// its shadow under it. They are built from many small strokes and leaves,
/// each lit from the top left by where it sits on the plant's round shape,
/// like the sand's furrows.
enum ZenPlantArt {
    private typealias Color = SIMD3<Double>

    /// A plant's texture's side, in points: room for its shadow and its tips.
    static func side(_ kind: ZenPlants.Kind, radius: CGFloat) -> CGFloat {
        2 * (radius * 1.15 + kind.shadow.offset + kind.shadow.blur)
    }

    static func draw(_ kind: ZenPlants.Kind, radius: CGFloat, random: inout SeededRandom) -> SKTexture {
        let side = side(kind, radius: radius)
        let scale = ZenPlants.Tuning.scale
        func canvas() -> CGContext {
            let context = Bitmap.context(width: side * scale, height: side * scale)
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: side / 2, y: side / 2)
            context.setLineCap(.round)
            return context
        }
        let plant = canvas()
        switch kind {
        case .pine: pine(plant, radius, &random)
        case .bush(let flowers): bush(plant, radius, flowers: flowers, &random)
        case .fern: fern(plant, radius, &random)
        case .grass: grass(plant, radius, &random)
        case .rosettes: foliage(plant, radius, maple: false, &random)
        case .maple: foliage(plant, radius, maple: true, &random)
        }
        let whole = canvas()
        // A shadow's offset and blur are in pixels, whatever the scale.
        whole.setShadow(offset: CGSize(width: kind.shadow.offset * scale, height: -kind.shadow.offset * scale),
                        blur: kind.shadow.blur * scale, color: CGColor(srgbRed: 0.05, green: 0.06, blue: 0.08, alpha: 0.5))
        whole.draw(plant.makeImage()!, in: CGRect(x: -side / 2, y: -side / 2, width: side, height: side))
        return Bitmap.texture(whole, filtering: .linear)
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

    /// Pads of needles on crooked branches, the lower ones darker.
    private static func pine(_ c: CGContext, _ radius: CGFloat, _ random: inout SeededRandom) {
        let pads: [(x: CGFloat, y: CGFloat, r: CGFloat)] = [
            (0.55, -0.42, 0.27), (-0.60, -0.38, 0.29), (0.66, 0.22, 0.27), (-0.05, -0.68, 0.24), (-0.68, 0.24, 0.27),
            (0.32, 0.66, 0.28), (-0.30, 0.62, 0.32), (0.24, -0.14, 0.30), (-0.24, 0.04, 0.36), (0.12, 0.30, 0.33),
        ]
        for pad in pads {
            let end = CGPoint(x: pad.x * radius, y: pad.y * radius)
            c.move(to: CGPoint(x: radius * 0.02, y: -radius * 0.02))
            c.addQuadCurve(to: end, control: CGPoint(x: end.x * 0.45 - end.y * 0.22, y: end.y * 0.45 + end.x * 0.22))
            c.setStrokeColor(CGColor(srgbRed: 0.27, green: 0.18, blue: 0.12, alpha: 1))
            c.setLineWidth(radius * 0.05)
            c.strokePath()
        }
        for (index, pad) in pads.enumerated() {
            let height = CGFloat(index) / CGFloat(pads.count - 1)
            let r = pad.r * radius
            // Each pad shades the ones below it.
            let scale = ZenPlants.Tuning.scale
            c.saveGState()
            c.setShadow(offset: CGSize(width: 5 * scale, height: -6 * scale), blur: 7 * scale,
                        color: CGColor(srgbRed: 0, green: 0.03, blue: 0.02, alpha: 0.75))
            c.setFillColor(CGColor(srgbRed: 0.05, green: 0.14, blue: 0.10, alpha: 1))
            c.fillEllipse(in: CGRect(x: pad.x * radius - r * 0.88, y: pad.y * radius - r * 0.88, width: r * 1.76, height: r * 1.76))
            c.restoreGState()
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

    /// A clipped bush: a dome of tiny leaves, some with flowers.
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
    private static func fern(_ c: CGContext, _ radius: CGFloat, _ random: inout SeededRandom) {
        for layer in 0..<2 {
            let count = layer == 0 ? 9 : 6
            let offset = CGFloat.random(in: 0..<1, using: &random)
            for n in 0..<count {
                let a = (CGFloat(n) + offset) / CGFloat(count) * 2 * .pi + .random(in: -0.15...0.15, using: &random)
                let long = radius * (layer == 0 ? .random(in: 0.88...1.05, using: &random) : .random(in: 0.5...0.68, using: &random))
                let bend = CGFloat.random(in: -0.35...0.35, using: &random)
                let steps = Int(long / 1.7)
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
            }
        }
    }

    /// A tuft of long blades falling outwards.
    private static func grass(_ c: CGContext, _ radius: CGFloat, _ random: inout SeededRandom) {
        for n in 0..<46 {
            let a = CGFloat.random(in: 0..<(2 * .pi), using: &random)
            let long = radius * .random(in: 0.55...1.05, using: &random) * (1 - CGFloat(n) / 46 * 0.3)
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

    // MARK: - Tall grass

    /// Where a tuft's foot is, as a share of its texture's height.
    static let tuftFoot: CGFloat = 0.12

    static func tuftSize(height: CGFloat) -> CGSize {
        CGSize(width: height * 1.5, height: height * 1.35)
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
            let blades = 9
            for n in 0..<blades {
                // The outer blades first, the upright ones over them.
                let k = 1 - CGFloat(n) / CGFloat(blades)
                let side: CGFloat = n % 2 == 0 ? 1 : -1
                let lean = side * k * .random(in: 0.25...0.6, using: &random)
                let long = height * .random(in: 0.62...1, using: &random) * (1 - 0.2 * k)
                let foot = CGPoint(x: side * k * 2.5, y: .random(in: -1...1, using: &random))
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
                if kind % 4 == 0, n >= blades - 3 {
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

    /// Foliage around the middle, its edge uneven, thinning outwards.
    private static func foliage(_ c: CGContext, _ radius: CGFloat, maple: Bool, _ random: inout SeededRandom) {
        // Twigs reach out, forking, and carry the leaves.
        var tips: [(p: CGPoint, k: CGFloat)] = []
        let limbs = 26
        for n in 0..<limbs {
            let a = (CGFloat(n) + .random(in: -0.3...0.3, using: &random)) / CGFloat(limbs) * 2 * .pi
            let long = radius * (0.74 + 0.16 * sin(a * 5 + 1) + .random(in: -0.10...0.10, using: &random))
            let bend = CGFloat.random(in: -0.25...0.25, using: &random)
            c.move(to: .zero)
            for s in 1...12 {
                let k = CGFloat(s) / 12
                let p = CGPoint(x: cos(a + bend * k) * long * k, y: sin(a + bend * k) * long * k)
                c.addLine(to: p)
                if k > 0.35 {
                    for _ in 0..<2 {
                        let spread = radius * 0.085
                        tips.append((CGPoint(x: p.x + .random(in: -spread...spread, using: &random),
                                             y: p.y + .random(in: -spread...spread, using: &random)), k))
                    }
                }
            }
            c.setStrokeColor(CGColor(srgbRed: 0.24, green: 0.16, blue: 0.11, alpha: 1))
            c.setLineWidth(2.2)
            c.strokePath()
        }
        tips.shuffle(using: &random)
        for (index, tip) in tips.enumerated() {
            // The first drawn lie deepest, in the shade of the others.
            let height = CGFloat(index) / CGFloat(tips.count)
            let turn = CGFloat.random(in: 0..<(2 * .pi), using: &random)
            if maple {
                let size = radius * .random(in: 0.050...0.075, using: &random)
                let hue = Double.random(in: 0...1, using: &random)
                let bright = Color(0.90, 0.24, 0.11) + (Color(0.97, 0.58, 0.18) - Color(0.90, 0.24, 0.11)) * hue
                c.saveGState()
                c.translateBy(x: tip.p.x, y: tip.p.y)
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
                    leaf(c, at: tip.p, turn: a, long: size, wide: size * 0.30)
                    c.move(to: tip.p)
                    c.addLine(to: CGPoint(x: tip.p.x + cos(a) * size * 0.85, y: tip.p.y + sin(a) * size * 0.85))
                    c.setStrokeColor(color(Color(0.12, 0.26, 0.09), Color(0.74, 0.88, 0.45), tone, alpha: 0.7))
                    c.setLineWidth(0.6)
                    c.strokePath()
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
