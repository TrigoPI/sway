import AppKit
import SpriteKit

/// What grows under the Pond theme's water: reddish stems winding out from
/// under the lily pads, with a few small leaves along them.
///
/// It is drawn once, in screen space and mostly transparent, into the water
/// sprite's texture; the water shader lays it under its own shades. Stems are
/// laid out on the water plane and projected, so they lie flat, but stroked in
/// screen space, so a stem keeps its width whichever way it runs and stays at
/// least one art pixel wide. A fixed seed keeps it the same between launches.
enum PondFloor {
    enum Tuning {
        static let seed: UInt64 = 0x9_0ED5
        /// Stems per cluster, and loose stems per million square points.
        static let stemsPerCluster = 3...5
        static let looseStems = 3.0
        /// Length of a stem on the plane, and of each of its bends.
        static let stemLength: ClosedRange<CGFloat> = 220...520
        static let segment: CGFloat = 26
        /// Width on screen; over one art pixel, so pixelation never breaks it up.
        static let width: CGFloat = 5
        static let leafChance = 0.22
    }

    private enum Palette {
        static let stems = [
            NSColor(calibratedRed: 0.36, green: 0.16, blue: 0.14, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.29, green: 0.15, blue: 0.15, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.42, green: 0.22, blue: 0.16, alpha: 1).cgColor,
        ]
        static let leaves = [
            NSColor(calibratedRed: 0.45, green: 0.12, blue: 0.12, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.50, green: 0.25, blue: 0.16, alpha: 1).cgColor,
        ]
    }

    /// - Parameter clusters: where lily pads gather, in unit screen coordinates;
    ///   most stems start under them.
    static func texture(size: CGSize, clusters: [CGPoint]) -> SKTexture {
        let width = max(Int(size.width.rounded(.up)), 1)
        let height = max(Int(size.height.rounded(.up)), 1)
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        // Hard edges, so the pixelation picks only the palette's colours.
        context.setShouldAntialias(false)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        var random = SeededRandom(seed: Tuning.seed)
        let plane = CGSize(width: size.width, height: size.height / PondTheme.Perspective.squash)

        var roots: [CGPoint] = []
        for cluster in clusters {
            let center = CGPoint(x: cluster.x * plane.width, y: cluster.y * plane.height)
            for _ in 0..<Int.random(in: Tuning.stemsPerCluster, using: &random) {
                roots.append(CGPoint(x: center.x + .random(in: -120...120, using: &random),
                                     y: center.y + .random(in: -120...120, using: &random)))
            }
        }
        let loose = max(Int((Tuning.looseStems * Double(width * height) / 1_000_000).rounded()), 1)
        for _ in 0..<loose {
            roots.append(CGPoint(x: .random(in: 0...plane.width, using: &random),
                                 y: .random(in: 0...plane.height, using: &random)))
        }
        for root in roots { drawStem(from: root, random: &random, in: context) }

        let texture = SKTexture(cgImage: context.makeImage()!)
        texture.filteringMode = .nearest
        return texture
    }

    /// A stem wandering on the plane: its heading drifts a little at every bend.
    private static func drawStem(from root: CGPoint, random: inout SeededRandom, in context: CGContext) {
        let length = CGFloat.random(in: Tuning.stemLength, using: &random)
        var heading = CGFloat.random(in: 0...(2 * .pi), using: &random)
        var turn = CGFloat.random(in: -0.1...0.1, using: &random)
        var point = root
        var leaves: [(CGPoint, CGFloat)] = []
        let path = CGMutablePath()
        path.move(to: PondTheme.Perspective.toScreen(point))
        var travelled: CGFloat = 0
        while travelled < length {
            turn = max(-0.22, min(0.22, turn + .random(in: -0.09...0.09, using: &random)))
            heading += turn
            let next = CGPoint(x: point.x + cos(heading) * Tuning.segment, y: point.y + sin(heading) * Tuning.segment)
            let control = CGPoint(x: (point.x + next.x) / 2 + cos(heading + .pi / 2) * turn * 12,
                                  y: (point.y + next.y) / 2 + sin(heading + .pi / 2) * turn * 12)
            path.addQuadCurve(to: PondTheme.Perspective.toScreen(next), control: PondTheme.Perspective.toScreen(control))
            if Double.random(in: 0...1, using: &random) < Tuning.leafChance {
                leaves.append((next, heading + (Bool.random(using: &random) ? 0.9 : -0.9)))
            }
            point = next
            travelled += Tuning.segment
        }
        context.addPath(path)
        context.setStrokeColor(Palette.stems.randomElement(using: &random)!)
        context.setLineWidth(Tuning.width)
        context.strokePath()

        for (base, angle) in leaves {
            drawLeaf(at: base, angle: angle, size: .random(in: 16...26, using: &random),
                     color: Palette.leaves.randomElement(using: &random)!, in: context)
        }
    }

    /// A small pointed leaf lying on the plane, its base on the stem.
    private static func drawLeaf(at base: CGPoint, angle: CGFloat, size: CGFloat, color: CGColor, in context: CGContext) {
        func at(_ along: CGFloat, _ across: CGFloat) -> CGPoint {
            PondTheme.Perspective.toScreen(CGPoint(
                x: base.x + cos(angle) * along - sin(angle) * across,
                y: base.y + sin(angle) * along + cos(angle) * across
            ))
        }
        let leaf = CGMutablePath()
        leaf.move(to: at(0, 0))
        leaf.addQuadCurve(to: at(size, 0), control: at(size * 0.5, size * 0.45))
        leaf.addQuadCurve(to: at(0, 0), control: at(size * 0.5, -size * 0.45))
        context.addPath(leaf)
        context.setFillColor(color)
        context.fillPath()
    }
}
