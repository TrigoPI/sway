import AppKit
import SpriteKit

/// The Water theme's sea floor: sand with darker patches and wind ripples,
/// strewn with pebbles, shells, starfish and small coral heads.
///
/// It is drawn once, when the theme is built, into a mostly transparent texture
/// laid over the lagoon's own colour; the water shader tints it and bends it
/// under the ripples, so it costs nothing per frame on the CPU.
/// A fixed seed keeps the floor the same from one launch to the next.
enum SeaFloor {
    enum Tuning {
        static let seed: UInt64 = 0x5EA_F100
        /// How many of each thing per million square points (a laptop screen is about 1.3).
        static let patches = 9.0
        static let rippleFields = 7.0
        static let pebbleClusters = 16.0
        static let shells = 26.0
        static let starfish = 5.0
        static let corals = 5.0
    }

    private enum Palette {
        static let darkPatch = NSColor(calibratedRed: 0.42, green: 0.44, blue: 0.32, alpha: 0.45).cgColor
        static let lightPatch = NSColor(calibratedRed: 0.95, green: 0.90, blue: 0.74, alpha: 0.30).cgColor
        static let ripple = NSColor(calibratedRed: 0.55, green: 0.50, blue: 0.38, alpha: 0.35).cgColor
        static let rippleLight = NSColor(calibratedRed: 0.97, green: 0.93, blue: 0.80, alpha: 0.30).cgColor
        static let pebbles: [(CGFloat, CGFloat, CGFloat)] = [
            (0.46, 0.43, 0.38), (0.58, 0.54, 0.47), (0.36, 0.35, 0.33), (0.66, 0.60, 0.50),
        ]
        static let shells: [(CGFloat, CGFloat, CGFloat)] = [
            (0.98, 0.88, 0.80), (0.96, 0.78, 0.72), (0.94, 0.92, 0.84),
        ]
        static let starfish: [(CGFloat, CGFloat, CGFloat)] = [
            (0.92, 0.42, 0.22), (0.86, 0.30, 0.30), (0.95, 0.62, 0.25),
        ]
        static let corals: [(CGFloat, CGFloat, CGFloat)] = [
            (0.88, 0.48, 0.58), (0.66, 0.42, 0.72), (0.90, 0.66, 0.36),
        ]
    }

    static func texture(size: CGSize) -> SKTexture {
        let width = max(Int(size.width.rounded(.up)), 1)
        let height = max(Int(size.height.rounded(.up)), 1)
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        var random = SeededRandom(seed: Tuning.seed)
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let area = Double(width * height) / 1_000_000
        func count(_ density: Double) -> Int { max(Int((density * area).rounded()), 1) }
        func spot() -> CGPoint {
            CGPoint(x: .random(in: 0...bounds.width, using: &random), y: .random(in: 0...bounds.height, using: &random))
        }

        for index in 0..<count(Tuning.patches) {
            drawPatch(at: spot(), radius: .random(in: 90...220, using: &random),
                      color: index.isMultiple(of: 3) ? Palette.lightPatch : Palette.darkPatch, in: context)
        }
        for _ in 0..<count(Tuning.rippleFields) { drawRipples(at: spot(), random: &random, in: context) }
        for _ in 0..<count(Tuning.pebbleClusters) { drawPebbles(at: spot(), random: &random, in: context) }
        for _ in 0..<count(Tuning.shells) { drawShell(at: spot(), random: &random, in: context) }
        for _ in 0..<count(Tuning.corals) { drawCoral(at: spot(), random: &random, in: context) }
        for _ in 0..<count(Tuning.starfish) { drawStarfish(at: spot(), random: &random, in: context) }

        let texture = SKTexture(cgImage: context.makeImage()!)
        texture.filteringMode = .linear
        return texture
    }

    // MARK: - Pieces

    private static func color(_ rgb: (CGFloat, CGFloat, CGFloat), shade: CGFloat = 1, alpha: CGFloat = 1) -> CGColor {
        NSColor(calibratedRed: rgb.0 * shade, green: rgb.1 * shade, blue: rgb.2 * shade, alpha: alpha).cgColor
    }

    /// A soft blotch of darker (weed, silt) or lighter sand.
    private static func drawPatch(at center: CGPoint, radius: CGFloat, color: CGColor, in context: CGContext) {
        let clear = color.copy(alpha: 0)!
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  colors: [color, clear] as CFArray, locations: [0, 1])!
        context.saveGState()
        context.translateBy(x: center.x, y: center.y)
        context.scaleBy(x: 1.6, y: 1)
        context.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0,
                                   endCenter: .zero, endRadius: radius, options: [])
        context.restoreGState()
    }

    /// A field of wavy parallel ridges, as currents leave in sand, fading at its edges.
    private static func drawRipples(at center: CGPoint, random: inout SeededRandom, in context: CGContext) {
        let angle = CGFloat.random(in: -0.5...0.5, using: &random)
        let length = CGFloat.random(in: 160...300, using: &random)
        let spacing = CGFloat.random(in: 9...13, using: &random)
        let ridges = Int(CGFloat.random(in: 8...16, using: &random))
        let phase = CGFloat.random(in: 0...(2 * .pi), using: &random)
        context.saveGState()
        context.translateBy(x: center.x, y: center.y)
        context.rotate(by: angle)
        context.setLineCap(.round)
        for ridge in 0..<ridges {
            let offset = (CGFloat(ridge) - CGFloat(ridges) / 2) * spacing
            // Ridges near the edge of the field are shorter, so it has no hard border.
            let edge = 1 - abs(offset) / (CGFloat(ridges) / 2 * spacing + 1)
            let half = length / 2 * (0.4 + 0.6 * edge)
            let path = CGMutablePath()
            var x = -half
            while x <= half {
                let y = offset + 3 * sin(x * 0.035 + phase + offset * 0.08)
                x == -half ? path.move(to: CGPoint(x: x, y: y)) : path.addLine(to: CGPoint(x: x, y: y))
                x += 6
            }
            context.addPath(path)
            context.setStrokeColor(Palette.ripple.copy(alpha: Palette.ripple.alpha * edge)!)
            context.setLineWidth(2.2)
            context.strokePath()
            context.saveGState()
            context.translateBy(x: 0, y: 2)
            context.addPath(path)
            context.setStrokeColor(Palette.rippleLight.copy(alpha: Palette.rippleLight.alpha * edge)!)
            context.setLineWidth(1.4)
            context.strokePath()
            context.restoreGState()
        }
        context.restoreGState()
    }

    private static func drawPebbles(at center: CGPoint, random: inout SeededRandom, in context: CGContext) {
        let pebbles = Int.random(in: 4...12, using: &random)
        let spread = CGFloat.random(in: 22...50, using: &random)
        for _ in 0..<pebbles {
            let p = CGPoint(x: center.x + .random(in: -spread...spread, using: &random),
                            y: center.y + .random(in: -spread...spread, using: &random) * 0.7)
            let w = CGFloat.random(in: 4...12, using: &random)
            let h = w * .random(in: 0.6...0.9, using: &random)
            let tone = Palette.pebbles.randomElement(using: &random)!
            let rect = CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h)
            // A shadow below, the stone, and light on its top.
            context.setFillColor(color(tone, shade: 0.5, alpha: 0.35))
            context.fillEllipse(in: rect.offsetBy(dx: 0.8, dy: -1))
            context.setFillColor(color(tone))
            context.fillEllipse(in: rect)
            context.setFillColor(color(tone, shade: 1.35, alpha: 0.5))
            context.fillEllipse(in: rect.insetBy(dx: w * 0.25, dy: h * 0.25).offsetBy(dx: -w * 0.1, dy: h * 0.12))
        }
    }

    /// A scallop: a fan of ribs from a hinge.
    private static func drawShell(at center: CGPoint, random: inout SeededRandom, in context: CGContext) {
        let size = CGFloat.random(in: 7...13, using: &random)
        let tone = Palette.shells.randomElement(using: &random)!
        context.saveGState()
        context.translateBy(x: center.x, y: center.y)
        context.rotate(by: .random(in: 0...(2 * .pi), using: &random))
        let fan = CGMutablePath()
        fan.move(to: CGPoint(x: 0, y: -size * 0.45))
        fan.addArc(center: CGPoint(x: 0, y: -size * 0.45), radius: size,
                   startAngle: .pi * 0.2, endAngle: .pi * 0.8, clockwise: false)
        fan.closeSubpath()
        context.addPath(fan)
        context.setFillColor(color(tone, shade: 0.5, alpha: 0.3))
        context.translateBy(x: 0.8, y: -1)
        context.fillPath()
        context.translateBy(x: -0.8, y: 1)
        context.addPath(fan)
        context.setFillColor(color(tone))
        context.fillPath()
        context.setStrokeColor(color(tone, shade: 0.72, alpha: 0.8))
        context.setLineWidth(0.6)
        for rib in 0..<6 {
            let a = CGFloat.pi * (0.26 + 0.48 * CGFloat(rib) / 5)
            context.move(to: CGPoint(x: 0, y: -size * 0.45))
            context.addLine(to: CGPoint(x: cos(a) * size * 0.95, y: -size * 0.45 + sin(a) * size * 0.95))
        }
        context.strokePath()
        context.restoreGState()
    }

    /// Five plump, slightly curled arms, with a row of bumps along each.
    private static func drawStarfish(at center: CGPoint, random: inout SeededRandom, in context: CGContext) {
        let size = CGFloat.random(in: 15...24, using: &random)
        let tone = Palette.starfish.randomElement(using: &random)!
        let curl = CGFloat.random(in: -0.25...0.25, using: &random)
        let star = CGMutablePath()
        let points = 60
        for step in 0...points {
            let a = CGFloat(step) / CGFloat(points) * 2 * .pi
            // Arms are a raised cosine: wide at the body, rounded at the tips.
            let arm = pow(0.5 + 0.5 * cos(a * 5), 1.6)
            let r = size * (0.32 + 0.68 * arm)
            let bent = a + curl * arm
            let point = CGPoint(x: cos(bent) * r, y: sin(bent) * r)
            step == 0 ? star.move(to: point) : star.addLine(to: point)
        }
        star.closeSubpath()
        context.saveGState()
        context.translateBy(x: center.x, y: center.y)
        context.rotate(by: .random(in: 0...(2 * .pi), using: &random))
        context.saveGState()
        context.translateBy(x: 1.2, y: -1.6)
        context.addPath(star)
        context.setFillColor(color(tone, shade: 0.3, alpha: 0.35))
        context.fillPath()
        context.restoreGState()
        context.addPath(star)
        context.setFillColor(color(tone))
        context.fillPath()
        context.setFillColor(color(tone, shade: 1.25, alpha: 0.8))
        for arm in 0..<5 {
            let a = CGFloat(arm) / 5 * 2 * .pi
            for bump in 1...3 {
                let r = size * CGFloat(bump) * 0.22
                let bent = a + curl * (CGFloat(bump) / 4)
                context.fillEllipse(in: CGRect(x: cos(bent) * r - 1, y: sin(bent) * r - 1, width: 2.6, height: 2.6))
            }
        }
        context.restoreGState()
    }

    /// A coral head: a lumpy cluster of round polyps, darker underneath.
    private static func drawCoral(at center: CGPoint, random: inout SeededRandom, in context: CGContext) {
        let tone = Palette.corals.randomElement(using: &random)!
        let radius = CGFloat.random(in: 20...36, using: &random)
        let lumps = Int(radius * 1.6)
        var placed: [(CGPoint, CGFloat)] = []
        for _ in 0..<lumps {
            let a = CGFloat.random(in: 0...(2 * .pi), using: &random)
            let d = radius * sqrt(.random(in: 0...1, using: &random))
            let r = CGFloat.random(in: 3...7.5, using: &random) * (1.1 - d / radius * 0.5)
            placed.append((CGPoint(x: center.x + cos(a) * d, y: center.y + sin(a) * d * 0.85), r))
        }
        context.setFillColor(color(tone, shade: 0.35, alpha: 0.35))
        for (p, r) in placed {
            context.fillEllipse(in: CGRect(x: p.x - r + 1.5, y: p.y - r - 2, width: r * 2, height: r * 2))
        }
        for (p, r) in placed {
            let shade = CGFloat.random(in: 0.75...1.05, using: &random)
            context.setFillColor(color(tone, shade: shade))
            context.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
            context.setFillColor(color(tone, shade: shade * 1.3, alpha: 0.6))
            context.fillEllipse(in: CGRect(x: p.x - r * 0.45, y: p.y - r * 0.1, width: r * 0.7, height: r * 0.7))
        }
    }
}
