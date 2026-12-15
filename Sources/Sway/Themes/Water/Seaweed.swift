import AppKit
import SpriteKit

/// Clumps of seaweed on the lagoon floor, seen from above: fronds fanned out
/// from a root near the screen edges, swaying in a slow swell and bending
/// away from the mouse.
///
/// Each frond is one sprite pivoting at its root. The swell turns it along a
/// fixed curve; the mouse only drives a damped spring on top, so the bed can
/// tell when it has settled and let the frame rate drop.
final class SeaweedBed {
    enum Tuning {
        /// Root of each clump, as a fraction of the screen, and the direction it grows in (radians).
        static let clumps: [(x: CGFloat, y: CGFloat, heading: CGFloat)] = [
            (-0.01, -0.01, .pi * 0.28),
            (0.36, -0.01, .pi * 0.52),
            (0.68, -0.01, .pi * 0.46),
            (-0.01, 0.52, .pi * 0.03),
            (0.22, 1.01, -.pi * 0.52),
            (0.52, 1.01, -.pi * 0.46),
        ]
        static let frondsPerClump = 8...11
        static let frondLength: ClosedRange<CGFloat> = 130...240
        /// How far a clump fans out on each side of its heading.
        static let spread: CGFloat = 0.95
        /// Swell: amplitude (radians) and periods (seconds) of the drift.
        static let swell: CGFloat = 0.10
        static let swellPeriods: (CGFloat, CGFloat) = (9, 4.3)
        static let stiffness: CGFloat = 9
        static let damping: CGFloat = 3.2
        static let mouseRadius: CGFloat = 150
        static let mouseStrength: CGFloat = 9
        /// Furthest the mouse can bend a frond, in radians.
        static let maximumBend: CGFloat = 0.9
        /// Swing speed, in radians per second, above which a frond counts as moving.
        /// The swell alone never counts: it is slow enough for the idle frame rate.
        static let moving: CGFloat = 0.03
        /// Smallest movement of a frond's tip worth sending to SpriteKit, in points.
        static let minimumTipShift: CGFloat = 0.5
        static let alpha: CGFloat = 0.9
    }

    private struct Frond {
        let node: SKSpriteNode
        let root: CGPoint
        let length: CGFloat
        let rest: CGFloat
        let phase: CGFloat
        var bend: CGFloat = 0
        var velocity: CGFloat = 0
        var drawnAngle: CGFloat
    }

    private var fronds: [Frond] = []

    func build(in scene: SKScene, zPosition: CGFloat) {
        let size = scene.size
        var random = SeededRandom(seed: 0x5EA_3EED)
        let textures = (0..<4).map { Self.texture(seed: UInt64($0) &+ 11) }
        for clump in Tuning.clumps {
            let root = CGPoint(x: clump.x * size.width, y: clump.y * size.height)
            let count = Int.random(in: Tuning.frondsPerClump, using: &random)
            for index in 0..<count {
                let fan = count > 1 ? CGFloat(index) / CGFloat(count - 1) * 2 - 1 : 0
                let rest = clump.heading + fan * Tuning.spread + CGFloat.random(in: -0.12...0.12, using: &random)
                let length = CGFloat.random(in: Tuning.frondLength, using: &random) * (1 - 0.25 * abs(fan))
                let node = SKSpriteNode(texture: textures.randomElement(using: &random))
                node.size = CGSize(width: length * Self.aspectRatio, height: length)
                node.anchorPoint = CGPoint(x: 0.5, y: 0)
                node.position = root
                // The texture grows along +y; SpriteKit angles start from +x.
                node.zRotation = rest - .pi / 2
                node.alpha = Tuning.alpha
                node.zPosition = zPosition + CGFloat(index) * 0.001
                scene.addChild(node)
                fronds.append(Frond(node: node, root: root, length: length, rest: rest,
                                    phase: CGFloat.random(in: 0...(2 * .pi), using: &random),
                                    drawnAngle: node.zRotation))
            }
        }
    }

    /// - Returns: whether a frond is swinging under the mouse or back from it.
    func update(dt: CGFloat, time: CGFloat, mouse: CGPoint?) -> Bool {
        var isActive = false
        let decay = exp(-Tuning.damping * dt)
        for index in fronds.indices {
            var frond = fronds[index]
            let swell = Tuning.swell * (
                sin(time * 2 * .pi / Tuning.swellPeriods.0 + frond.phase)
                    + 0.4 * sin(time * 2 * .pi / Tuning.swellPeriods.1 + frond.phase * 1.7)
            )
            var push: CGFloat = 0
            if let mouse {
                // Push the middle of the frond; its sideways part turns it.
                let angle = frond.rest + swell + frond.bend
                let direction = CGVector(dx: cos(angle), dy: sin(angle))
                let middle = CGPoint(x: frond.root.x + direction.dx * frond.length * 0.6,
                                     y: frond.root.y + direction.dy * frond.length * 0.6)
                if abs(middle.x - mouse.x) < Tuning.mouseRadius + frond.length * 0.4,
                   abs(middle.y - mouse.y) < Tuning.mouseRadius + frond.length * 0.4 {
                    let force = repulsion(from: mouse, at: middle, radius: Tuning.mouseRadius,
                                          strength: Tuning.mouseStrength, padding: frond.length * 0.3)
                    push = direction.dx * force.dy - direction.dy * force.dx
                }
            }
            frond.velocity += (push - Tuning.stiffness * frond.bend) * dt
            frond.velocity *= decay
            frond.bend = min(max(frond.bend + frond.velocity * dt, -Tuning.maximumBend), Tuning.maximumBend)
            if abs(frond.velocity) > Tuning.moving { isActive = true }

            let angle = frond.rest + swell + frond.bend - .pi / 2
            if abs(angle - frond.drawnAngle) * frond.length >= Tuning.minimumTipShift {
                frond.node.zRotation = angle
                frond.drawnAngle = angle
            }
            fronds[index] = frond
        }
        return isActive
    }

    // MARK: - Drawing

    /// Texture width over height.
    private static let aspectRatio: CGFloat = 0.42

    private enum Palette {
        // Seen through the water: greens pulled towards the lagoon's teal,
        // fading out towards the tip.
        static let root = NSColor(calibratedRed: 0.05, green: 0.30, blue: 0.24, alpha: 0.95).cgColor
        static let middle = NSColor(calibratedRed: 0.20, green: 0.50, blue: 0.30, alpha: 0.85).cgColor
        static let tip = NSColor(calibratedRed: 0.42, green: 0.66, blue: 0.36, alpha: 0.35).cgColor
        static let rib = NSColor(calibratedRed: 0.62, green: 0.82, blue: 0.50, alpha: 0.25).cgColor
    }

    /// A ribbon that waves gently and tapers to a point, laid out for a sprite
    /// anchored at the middle of its bottom edge.
    private static func texture(seed: UInt64) -> SKTexture {
        var random = SeededRandom(seed: seed)
        let height = 360
        let width = Int(CGFloat(height) * aspectRatio)
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let h = CGFloat(height)
        let middle = CGFloat(width) / 2
        let waves = CGFloat.random(in: 1.2...2.0, using: &random)
        let sway = CGFloat(width) * CGFloat.random(in: 0.16...0.24, using: &random)
        let broad = CGFloat(width) * CGFloat.random(in: 0.22...0.30, using: &random)
        let ruffle = CGFloat.random(in: 14...22, using: &random)
        let phase = CGFloat.random(in: 0...(2 * .pi), using: &random)

        func center(_ t: CGFloat) -> CGFloat { middle + sway * t * sin(t * waves * .pi + phase) }
        // Narrow at the root, broad in the middle, pointed at the tip, with a ruffled edge.
        func halfWidth(_ t: CGFloat) -> CGFloat {
            broad * (0.3 + 0.7 * sin(min(t * 1.6, 1) * .pi / 2)) * (1 - t * t) * (1 + 0.1 * sin(t * ruffle + phase))
        }

        let steps = 96
        let outline = CGMutablePath()
        let rib = CGMutablePath()
        for step in 0...steps {
            let t = CGFloat(step) / CGFloat(steps)
            let point = CGPoint(x: center(t) + halfWidth(t), y: t * h)
            step == 0 ? outline.move(to: point) : outline.addLine(to: point)
            let midrib = CGPoint(x: center(t), y: t * h)
            step == 0 ? rib.move(to: midrib) : rib.addLine(to: midrib)
        }
        for step in stride(from: steps, through: 0, by: -1) {
            let t = CGFloat(step) / CGFloat(steps)
            outline.addLine(to: CGPoint(x: center(t) - halfWidth(t), y: t * h))
        }
        outline.closeSubpath()

        context.saveGState()
        context.addPath(outline)
        context.clip()
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  colors: [Palette.root, Palette.middle, Palette.tip] as CFArray,
                                  locations: [0, 0.45, 1])!
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: h), options: [])
        context.restoreGState()

        context.addPath(rib)
        context.setStrokeColor(Palette.rib)
        context.setLineWidth(2)
        context.strokePath()
        return SKTexture(cgImage: context.makeImage()!)
    }
}
