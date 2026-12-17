import AppKit
import SpriteKit

/// The Pond theme's reeds: clumps of tall blades and stalks of blue flowers
/// standing out of the water, swaying in the breeze and bending away from the
/// mouse.
///
/// They stand upright, so they are laid out in screen space; their feet are
/// spread over an ellipse, the clump's footprint on the water plane, and a
/// blade lower on screen is drawn in front. The breeze is a fixed curve of
/// time, cheap enough for the idle frame rate; only the spring the mouse sets
/// off asks for the full rate. A clump an icon area overlaps fades out.
final class ReedBed {
    enum Tuning {
        static let seed: UInt64 = 0x2EED
        /// Clump centres in unit screen coordinates, with their width in points.
        static let clumps: [(x: CGFloat, y: CGFloat, width: CGFloat)] = [
            (0.72, 0.10, 230), (0.20, 0.50, 150),
        ]
        static let bladesPerPoint: CGFloat = 0.22
        static let bladeHeight: ClosedRange<CGFloat> = 90...190
        static let flowerShare = 0.3
        static let sway = SwayingBlade.Tuning(
            breeze: 0.06, breezePeriods: (7, 3.1), stiffness: 14, damping: 3.5,
            maximumBend: 0.7, moving: 0.08, mouseRadius: 110, mouseStrength: 26
        )
        /// How fast a clump fades in or out, per second.
        static let fadeRate: CGFloat = 2
    }

    private enum Palette {
        static let blades = [
            NSColor(calibratedRed: 0.13, green: 0.52, blue: 0.24, alpha: 1),
            NSColor(calibratedRed: 0.20, green: 0.66, blue: 0.30, alpha: 1),
            NSColor(calibratedRed: 0.30, green: 0.76, blue: 0.36, alpha: 1),
            NSColor(calibratedRed: 0.09, green: 0.40, blue: 0.22, alpha: 1),
        ]
        static let stalk = NSColor(calibratedRed: 0.16, green: 0.55, blue: 0.27, alpha: 1)
        static let flowers = [
            NSColor(calibratedRed: 0.16, green: 0.40, blue: 0.95, alpha: 1),
            NSColor(calibratedRed: 0.30, green: 0.58, blue: 1.00, alpha: 1),
        ]
        static let shadow = NSColor(calibratedRed: 0.02, green: 0.08, blue: 0.11, alpha: 0.55)
    }

    private struct Clump {
        let node: SKNode
        let bounds: CGRect
        var blades: [SwayingBlade]
        var alpha: CGFloat = 1
        var hidden = false
    }

    private var clumps: [Clump] = []

    func build(in parent: SKNode, size: CGSize, zPosition: CGFloat) {
        var random = SeededRandom(seed: Tuning.seed)
        for spec in Tuning.clumps {
            let center = CGPoint(x: spec.x * size.width, y: spec.y * size.height)
            let footprint = CGSize(width: spec.width, height: spec.width * 0.35 * PondTheme.Perspective.squash)
            let node = SKNode()
            parent.addChild(node)

            let shadow = SKShapeNode(ellipseOf: CGSize(width: footprint.width * 1.15, height: footprint.height * 1.6))
            shadow.fillColor = Palette.shadow
            shadow.strokeColor = .clear
            shadow.position = center
            shadow.zPosition = zPosition
            node.addChild(shadow)

            var blades: [SwayingBlade] = []
            let count = Int(spec.width * Tuning.bladesPerPoint)
            for _ in 0..<count {
                // A foot inside the footprint, denser towards the middle.
                let angle = CGFloat.random(in: 0...(2 * .pi), using: &random)
                let distance = sqrt(CGFloat.random(in: 0...1, using: &random))
                let base = CGPoint(x: center.x + cos(angle) * distance * footprint.width / 2,
                                   y: center.y + sin(angle) * distance * footprint.height / 2)
                // Taller in the middle of the clump.
                let height = CGFloat.random(in: Tuning.bladeHeight, using: &random) * (1.1 - 0.4 * distance)
                let flower = Double.random(in: 0...1, using: &random) < Tuning.flowerShare
                let texture = flower
                    ? Self.flowerTexture(height: height, random: &random)
                    : Self.bladeTexture(height: height, color: Palette.blades.randomElement(using: &random)!,
                                        curve: .random(in: -0.25...0.25, using: &random))
                let sprite = SKSpriteNode(texture: texture)
                sprite.anchorPoint = CGPoint(x: 0.5, y: 0)
                sprite.position = base
                // Lower on screen is nearer: drawn in front.
                sprite.zPosition = zPosition + 0.1 + (1 - base.y / size.height) * 0.5
                let lean = (base.x - center.x) / footprint.width * -0.5 + .random(in: -0.08...0.08, using: &random)
                sprite.zRotation = lean
                node.addChild(sprite)
                blades.append(SwayingBlade(node: sprite, base: base, height: height, lean: lean,
                                           phase: .random(in: 0...1.5, using: &random)))
            }
            let reach = Tuning.bladeHeight.upperBound
            let bounds = CGRect(x: center.x - footprint.width / 2 - reach * 0.3, y: center.y - footprint.height,
                                width: footprint.width + reach * 0.6, height: footprint.height + reach)
            clumps.append(Clump(node: node, bounds: bounds, blades: blades))
        }
    }

    /// Fades out the clumps an icon area overlaps.
    func layOut(_ obstacles: [CGRect]) {
        for index in clumps.indices {
            clumps[index].hidden = obstacles.contains { $0.intersects(clumps[index].bounds) }
        }
    }

    /// - Parameter mouse: the pointer in screen points.
    /// - Returns: whether something moves fast enough to need the full frame rate.
    func update(dt: CGFloat, time: CGFloat, mouse: CGPoint?) -> Bool {
        var isActive = false
        for c in clumps.indices {
            let target: CGFloat = clumps[c].hidden ? 0 : 1
            if clumps[c].alpha != target {
                let step = Tuning.fadeRate * dt
                clumps[c].alpha = abs(target - clumps[c].alpha) <= step
                    ? target : clumps[c].alpha + (target > clumps[c].alpha ? step : -step)
                clumps[c].node.alpha = clumps[c].alpha
                isActive = true
            }
            guard clumps[c].alpha > 0 else { continue }
            for b in clumps[c].blades.indices {
                if clumps[c].blades[b].update(dt: dt, time: time, mouse: mouse, tuning: Tuning.sway) {
                    isActive = true
                }
            }
        }
        return isActive
    }

    // MARK: - Drawing

    /// A tapering blade, its foot at the bottom middle, curving a little to one side.
    private static func bladeTexture(height: CGFloat, color: NSColor, curve: CGFloat) -> SKTexture {
        let width: CGFloat = 30
        // Hard edges, so the pixelation picks only the palette's colours.
        let context = Bitmap.context(width: width, height: height, antialiased: false)
        let foot: CGFloat = 6
        let mid = width / 2
        let tip = CGPoint(x: mid + curve * width * 1.6, y: height)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: mid - foot / 2, y: 0))
        path.addQuadCurve(to: tip, control: CGPoint(x: mid - foot / 2 + curve * width * 0.4, y: height * 0.6))
        path.addQuadCurve(to: CGPoint(x: mid + foot / 2, y: 0),
                          control: CGPoint(x: mid + foot / 2 + curve * width * 0.4, y: height * 0.6))
        path.closeSubpath()
        context.addPath(path)
        context.setFillColor(color.cgColor)
        context.fillPath()
        return Bitmap.texture(context, filtering: .nearest)
    }

    /// A thin stalk carrying a few blue flowers near its top.
    private static func flowerTexture(height: CGFloat, random: inout SeededRandom) -> SKTexture {
        let width: CGFloat = 30
        // Hard edges, so the pixelation picks only the palette's colours.
        let context = Bitmap.context(width: width, height: height, antialiased: false)
        let mid = width / 2
        context.setFillColor(Palette.stalk.cgColor)
        context.fill(CGRect(x: mid - 2.5, y: 0, width: 5, height: height * 0.85))
        for index in 0..<Int.random(in: 2...4, using: &random) {
            let y = height * (0.58 + 0.12 * CGFloat(index)) + .random(in: -3...3, using: &random)
            let x = mid + .random(in: -6...6, using: &random)
            context.setFillColor(Palette.flowers.randomElement(using: &random)!.cgColor)
            context.fillEllipse(in: CGRect(x: x - 6, y: min(y, height - 13), width: 12, height: 13))
        }
        return Bitmap.texture(context, filtering: .nearest)
    }
}
