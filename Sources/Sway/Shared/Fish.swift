import AppKit
import SpriteKit

/// A small school of fish seen from above: they wander slowly over the
/// lagoon, steer around the icons and dart away from the mouse when it moves.
///
/// Cruising is slow enough for the idle frame rate; only fleeing fish ask for
/// the full rate. A mouse at rest is steered around like an icon, so a fish
/// wandering past the parked pointer does not wake the frame rate. The shore
/// is a wall: a fish driven onto it, by the mouse or anything else, slides
/// along it instead. Each fish is a body and a tail drawn once, with an
/// optional shadow on the floor below it; how they look comes from a `Look`.
final class FishSchool {
    /// What the fish look like; the way they swim is the same for every look.
    struct Look {
        let count: Int
        let length: ClosedRange<CGFloat>
        /// The body and tail of the fish at an index, laid out as `bodyAspect`,
        /// `pivot`, `tailLength` and `tailSpan` say.
        let textures: (Int) -> (body: SKTexture, tail: SKTexture)
        let bodyAlpha: CGFloat
        /// How dark the shadow on the floor is; 0 for no shadow.
        let shadowAlpha: CGFloat
        let seed: UInt64

        /// Dark lagoon fish with a touch of colour along the back, for the Water theme.
        static let lagoon = Look(
            count: 7, length: 48...80,
            textures: { index in
                let accent = Palette.accents[index % Palette.accents.count]
                return (bodyTexture(accent: accent), tailTexture(accent: accent))
            },
            bodyAlpha: 0.9, shadowAlpha: 0.2, seed: 0xF15_4F15
        )
    }

    enum Tuning {
        /// Cruising speed, in points per second, before each fish's own factor.
        static let cruiseSpeed: CGFloat = 26
        static let fleeSpeed: CGFloat = 300
        /// How close the mouse comes before a fish flees.
        static let fleeRadius: CGFloat = 170
        /// How fast a frightened fish calms down, per second.
        static let calming: CGFloat = 0.9
        /// Panic under which a fish only cruises.
        static let calm: CGFloat = 0.04
        /// Turn rates, in radians per second, while cruising and while fleeing.
        static let cruiseTurn: CGFloat = 0.9
        static let fleeTurn: CGFloat = 7
        /// Distance from the screen edge at which a fish turns back.
        static let edgeMargin: CGFloat = 110
        /// Distance under which two fish move apart.
        static let personalSpace: CGFloat = 70
        /// How far from the shore a fish's centre stays, over its length, so
        /// its flanks stay in the water.
        static let shoreClearance: CGFloat = 0.3
        /// Tail beats per second at rest, and extra beats per point per second.
        static let tailBeat: CGFloat = 1.1
        static let tailBeatPerSpeed: CGFloat = 0.02
        static let tailSwing: CGFloat = 0.3
        /// Where the shadow falls, as an offset from the fish, and how dark it is.
        static let shadowOffset = CGVector(dx: 14, dy: -18)
    }

    private struct Fish {
        let node: SKNode
        let body: SKSpriteNode
        let tail: SKSpriteNode
        let shadow: (node: SKNode, body: SKSpriteNode, tail: SKSpriteNode)?
        let length: CGFloat
        /// This fish's share of the cruising speed, so the school spreads out.
        let pace: CGFloat
        let wanderPhase: CGFloat
        var position: CGPoint
        var heading: CGFloat
        var speed: CGFloat
        var panic: CGFloat = 0
        var tailPhase: CGFloat
    }

    private let look: Look
    private var fish: [Fish] = []
    private var bounds: CGRect = .zero
    private var lastMouse: CGPoint?

    init(look: Look) {
        self.look = look
    }

    /// - Parameters:
    ///   - parent: the node the fish swim in; positions are in its coordinates.
    ///   - size: the area they keep to, from the parent's origin.
    func build(in parent: SKNode, size: CGSize, zPosition: CGFloat) {
        bounds = CGRect(origin: .zero, size: size)
        var random = SeededRandom(seed: look.seed)
        for index in 0..<look.count {
            let length = CGFloat.random(in: look.length, using: &random)
            let (bodyTexture, tailTexture) = look.textures(index)

            func makeFish(shadow: Bool) -> (SKNode, SKSpriteNode, SKSpriteNode) {
                let node = SKNode()
                let body = SKSpriteNode(texture: bodyTexture)
                body.size = CGSize(width: length, height: length * Self.bodyAspect)
                body.anchorPoint = CGPoint(x: Self.pivot, y: 0.5)
                let tail = SKSpriteNode(texture: tailTexture)
                tail.size = CGSize(width: length * Self.tailLength, height: length * Self.tailSpan)
                tail.anchorPoint = CGPoint(x: 1, y: 0.5)
                tail.position = CGPoint(x: -length * Self.pivot, y: 0)
                for part in [tail, body] {
                    if shadow {
                        part.color = .black
                        part.colorBlendFactor = 1
                    }
                    node.addChild(part)
                }
                node.alpha = shadow ? look.shadowAlpha : look.bodyAlpha
                node.zPosition = zPosition + (shadow ? 0 : 1) + CGFloat(index) * 0.01
                parent.addChild(node)
                return (node, body, tail)
            }

            let shadow = look.shadowAlpha > 0 ? makeFish(shadow: true) : nil
            let (node, body, tail) = makeFish(shadow: false)
            let position = CGPoint(
                x: CGFloat.random(in: 0.25...0.75, using: &random) * bounds.width,
                y: CGFloat.random(in: 0.25...0.75, using: &random) * bounds.height
            )
            fish.append(Fish(
                node: node, body: body, tail: tail,
                shadow: shadow,
                length: length,
                pace: CGFloat.random(in: 0.8...1.25, using: &random),
                wanderPhase: CGFloat.random(in: 0...100, using: &random),
                position: position,
                heading: CGFloat.random(in: 0...(2 * .pi), using: &random),
                speed: Tuning.cruiseSpeed,
                tailPhase: CGFloat.random(in: 0...(2 * .pi), using: &random)
            ))
        }
    }

    /// - Parameter shore: signed distance to the shore, negative on the sand;
    ///   by default there is none.
    /// - Returns: whether a fish is fleeing.
    func update(dt: CGFloat, time: CGFloat, mouse: CGPoint?, obstacles: [ObstacleField],
                shore: (CGPoint) -> CGFloat = { _ in .infinity }) -> Bool {
        var isActive = false
        let mouseMoves = mouse != nil && lastMouse != nil && mouse != lastMouse
        lastMouse = mouse
        for index in fish.indices {
            var one = fish[index]
            let forward = CGVector(dx: cos(one.heading), dy: sin(one.heading))
            var desire = forward
            desire += edgePush(at: one.position)
            // A frightened fish steers harder off the sand, or the mouse would drive it ashore.
            let islandStrength = 2.5 + 4 * one.panic
            for field in obstacles where field.mayReach(one.position, padding: one.length) {
                desire += repulsion(from: field.center, at: one.position, radius: field.radius + one.length,
                                    strength: islandStrength)
            }
            for other in fish.indices where other != index {
                desire += repulsion(from: fish[other].position, at: one.position,
                                    radius: Tuning.personalSpace, strength: 0.8)
            }
            if let mouse {
                let distance = hypot(one.position.x - mouse.x, one.position.y - mouse.y)
                if distance < Tuning.fleeRadius {
                    if mouseMoves { one.panic = max(one.panic, 1 - distance / Tuning.fleeRadius * 0.6) }
                    desire += repulsion(from: mouse, at: one.position, radius: Tuning.fleeRadius,
                                        strength: mouseMoves || one.panic > Tuning.calm ? 6 : 2.5)
                }
            }
            one.panic = max(one.panic - Tuning.calming * dt, 0)
            if one.panic > Tuning.calm { isActive = true }

            // Turn towards what it wants, plus a slow meander of its own.
            let wander = 0.35 * sin(time * 0.31 + one.wanderPhase) + 0.25 * sin(time * 0.73 + one.wanderPhase * 1.9)
            let wanted = atan2(desire.dy, desire.dx)
            let error = remainder(wanted - one.heading, 2 * .pi)
            let turnRate = Tuning.cruiseTurn + (Tuning.fleeTurn - Tuning.cruiseTurn) * one.panic
            one.heading += max(-turnRate * dt, min(turnRate * dt, error)) + wander * dt
            one.heading = remainder(one.heading, 2 * .pi)

            let targetSpeed = Tuning.cruiseSpeed * one.pace + (Tuning.fleeSpeed - Tuning.cruiseSpeed) * one.panic
            // Bursts off quickly, glides back down slowly.
            let rate: CGFloat = targetSpeed > one.speed ? 8 : 1.2
            one.speed += (targetSpeed - one.speed) * min(rate * dt, 1)
            let start = one.position
            one.position.x += cos(one.heading) * one.speed * dt
            one.position.y += sin(one.heading) * one.speed * dt
            keepOffShore(&one, from: start, shore: shore)
            one.position.x = min(max(one.position.x, -one.length), bounds.width + one.length)
            one.position.y = min(max(one.position.y, -one.length), bounds.height + one.length)

            one.tailPhase += 2 * .pi * dt * (Tuning.tailBeat + Tuning.tailBeatPerSpeed * one.speed)
            one.tailPhase = one.tailPhase.truncatingRemainder(dividingBy: 2 * .pi)
            draw(one)
            fish[index] = one
        }
        return isActive
    }

    /// Stops a fish at the shore and turns it along the coast. A fish already
    /// too close, because an icon moved onto it, is only kept from going
    /// further in, so it swims out instead of jumping.
    private func keepOffShore(_ one: inout Fish, from start: CGPoint, shore: (CGPoint) -> CGFloat) {
        let distance = shore(one.position)
        let clearance = min(Tuning.shoreClearance * one.length, shore(start))
        guard distance < clearance else { return }
        // The way out of the sand, from the slope of the distance.
        let step: CGFloat = 2
        let p = one.position
        var normal = CGVector(
            dx: shore(CGPoint(x: p.x + step, y: p.y)) - shore(CGPoint(x: p.x - step, y: p.y)),
            dy: shore(CGPoint(x: p.x, y: p.y + step)) - shore(CGPoint(x: p.x, y: p.y - step))
        )
        let length = hypot(normal.dx, normal.dy)
        guard length > 0.0001 else {
            one.position = start
            return
        }
        normal.dx /= length
        normal.dy /= length
        one.position.x += normal.dx * (clearance - distance)
        one.position.y += normal.dy * (clearance - distance)
        // Keep only the part of the heading that runs along the coast.
        let forward = CGVector(dx: cos(one.heading), dy: sin(one.heading))
        let into = forward.dx * normal.dx + forward.dy * normal.dy
        if into < 0 {
            let along = CGVector(dx: forward.dx - into * normal.dx, dy: forward.dy - into * normal.dy)
            if hypot(along.dx, along.dy) > 0.0001 { one.heading = atan2(along.dy, along.dx) }
        }
    }

    /// Steers back towards the middle near the screen edges.
    private func edgePush(at point: CGPoint) -> CGVector {
        let margin = Tuning.edgeMargin
        func push(_ distance: CGFloat) -> CGFloat { max(margin - distance, 0) / margin * 2 }
        return CGVector(
            dx: push(point.x - bounds.minX) - push(bounds.maxX - point.x),
            dy: push(point.y - bounds.minY) - push(bounds.maxY - point.y)
        )
    }

    /// The fish moves every frame it is drawn, so there is nothing to skip.
    private func draw(_ one: Fish) {
        let swing = Tuning.tailSwing * (1 + 0.6 * one.panic) * sin(one.tailPhase)
        // The head swings a little against the tail, and the tail hangs off the body's back.
        let bodyAngle = -0.25 * swing
        let back = CGPoint(x: -one.length * Self.pivot * cos(bodyAngle), y: -one.length * Self.pivot * sin(bodyAngle))
        var parts = [(one.node, one.body, one.tail, CGVector.zero)]
        if let shadow = one.shadow { parts.append((shadow.node, shadow.body, shadow.tail, Tuning.shadowOffset)) }
        for (node, body, tail, offset) in parts {
            node.position = CGPoint(x: one.position.x + offset.dx, y: one.position.y + offset.dy)
            node.zRotation = one.heading
            body.zRotation = bodyAngle
            tail.position = back
            tail.zRotation = bodyAngle + swing
        }
    }

    // MARK: - Drawing

    /// Body height over length; where the body pivots, from its back end; tail size over body length.
    static let bodyAspect: CGFloat = 0.42
    static let pivot: CGFloat = 0.55
    static let tailLength: CGFloat = 0.34
    static let tailSpan: CGFloat = 0.42

    private enum Palette {
        static let body = NSColor(calibratedRed: 0.07, green: 0.20, blue: 0.27, alpha: 1)
        static let belly = NSColor(calibratedRed: 0.16, green: 0.34, blue: 0.40, alpha: 1)
        /// A touch of colour along each fish's back.
        static let accents = [
            NSColor(calibratedRed: 0.98, green: 0.58, blue: 0.26, alpha: 1),
            NSColor(calibratedRed: 0.98, green: 0.84, blue: 0.36, alpha: 1),
            NSColor(calibratedRed: 0.45, green: 0.80, blue: 0.98, alpha: 1),
            NSColor(calibratedRed: 0.98, green: 0.50, blue: 0.48, alpha: 1),
        ]
    }

    private static func context(width: Int, height: Int) -> CGContext {
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
    }

    /// The body from above, nose along +x, back end at the left edge.
    private static func bodyTexture(accent: NSColor) -> SKTexture {
        let width = 240
        let height = Int(CGFloat(width) * bodyAspect)
        let context = context(width: width, height: height)
        let w = CGFloat(width), h = CGFloat(height), mid = h / 2

        // Pectoral fins, under the body.
        let fins = CGMutablePath()
        for side in [-1, 1] as [CGFloat] {
            fins.move(to: CGPoint(x: w * 0.66, y: mid + side * h * 0.12))
            fins.addQuadCurve(to: CGPoint(x: w * 0.46, y: mid + side * h * 0.47),
                              control: CGPoint(x: w * 0.66, y: mid + side * h * 0.42))
            fins.addQuadCurve(to: CGPoint(x: w * 0.54, y: mid + side * h * 0.1),
                              control: CGPoint(x: w * 0.52, y: mid + side * h * 0.22))
        }
        context.addPath(fins)
        context.setFillColor(Palette.body.withAlphaComponent(0.55).cgColor)
        context.fillPath()

        let outline = CGMutablePath()
        outline.move(to: CGPoint(x: w * 0.99, y: mid))
        outline.addCurve(to: CGPoint(x: 0, y: mid + h * 0.07),
                         control1: CGPoint(x: w * 1.0, y: mid + h * 0.5),
                         control2: CGPoint(x: w * 0.45, y: mid + h * 0.56))
        outline.addLine(to: CGPoint(x: 0, y: mid - h * 0.07))
        outline.addCurve(to: CGPoint(x: w * 0.99, y: mid),
                         control1: CGPoint(x: w * 0.45, y: mid - h * 0.56),
                         control2: CGPoint(x: w * 1.0, y: mid - h * 0.5))
        outline.closeSubpath()

        context.saveGState()
        context.addPath(outline)
        context.clip()
        // Darker along the back, lighter at the flanks.
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let shading = CGGradient(colorsSpace: space,
                                 colors: [Palette.belly.cgColor, Palette.body.cgColor, Palette.belly.cgColor] as CFArray,
                                 locations: [0, 0.5, 1])!
        context.drawLinearGradient(shading, start: CGPoint(x: 0, y: mid - h * 0.42),
                                   end: CGPoint(x: 0, y: mid + h * 0.42), options: [])
        // A soft wash of colour down the back, strongest behind the head.
        let wash = CGGradient(colorsSpace: space,
                              colors: [accent.withAlphaComponent(0).cgColor,
                                       accent.withAlphaComponent(0.5).cgColor,
                                       accent.withAlphaComponent(0).cgColor] as CFArray,
                              locations: [0, 0.5, 1])!
        context.drawLinearGradient(wash, start: CGPoint(x: 0, y: mid - h * 0.2),
                                   end: CGPoint(x: 0, y: mid + h * 0.2), options: [])
        let fade = CGGradient(colorsSpace: space,
                              colors: [Palette.body.withAlphaComponent(0.7).cgColor,
                                       Palette.body.withAlphaComponent(0).cgColor] as CFArray,
                              locations: [0, 1])!
        context.drawLinearGradient(fade, start: .zero, end: CGPoint(x: w * 0.6, y: 0), options: [])
        context.restoreGState()

        // Eyes on either side of the head.
        context.setFillColor(NSColor(calibratedWhite: 0.02, alpha: 0.9).cgColor)
        for side in [-1, 1] as [CGFloat] {
            context.fillEllipse(in: CGRect(x: w * 0.82, y: mid + side * h * 0.24 - h * 0.05,
                                           width: h * 0.1, height: h * 0.1))
        }
        return SKTexture(cgImage: context.makeImage()!)
    }

    /// A forked tail, root at the right edge.
    private static func tailTexture(accent: NSColor) -> SKTexture {
        let width = 90
        let height = Int(CGFloat(width) * tailSpan / tailLength)
        let context = context(width: width, height: height)
        let w = CGFloat(width), h = CGFloat(height), mid = h / 2

        let fin = CGMutablePath()
        fin.move(to: CGPoint(x: w, y: mid + h * 0.08))
        fin.addQuadCurve(to: CGPoint(x: 0, y: h * 0.98), control: CGPoint(x: w * 0.5, y: mid + h * 0.12))
        fin.addQuadCurve(to: CGPoint(x: w * 0.35, y: mid), control: CGPoint(x: w * 0.12, y: mid + h * 0.2))
        fin.addQuadCurve(to: CGPoint(x: 0, y: h * 0.02), control: CGPoint(x: w * 0.12, y: mid - h * 0.2))
        fin.addQuadCurve(to: CGPoint(x: w, y: mid - h * 0.08), control: CGPoint(x: w * 0.5, y: mid - h * 0.12))
        fin.closeSubpath()

        context.saveGState()
        context.addPath(fin)
        context.clip()
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let gradient = CGGradient(colorsSpace: space,
                                  colors: [accent.withAlphaComponent(0.45).cgColor,
                                           Palette.body.withAlphaComponent(0.85).cgColor] as CFArray,
                                  locations: [0, 1])!
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: w, y: 0), options: [])
        context.restoreGState()
        return SKTexture(cgImage: context.makeImage()!)
    }
}
