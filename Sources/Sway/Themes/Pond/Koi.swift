import AppKit
import SpriteKit

extension FishSchool.Look {
    /// Koi seen from above for the Pond theme: white with red patches, gold,
    /// red with a white head, white with red patches and black spots. Flat
    /// colours, no shading, so they pixelate cleanly; pale fins and tail.
    static let koi = FishSchool.Look(
        count: 5, length: 92...128,
        textures: { index in
            let variety = Koi.varieties[index % Koi.varieties.count]
            var random = SeededRandom(seed: 0x6011 &+ UInt64(index) &* 0x9E37)
            return (Koi.bodyTexture(variety, random: &random), Koi.tailTexture(variety))
        },
        bodyAlpha: 1, shadowAlpha: 0, seed: 0x6011_F15
    )
}

/// The koi's drawings, in the layout `FishSchool` expects.
enum Koi {
    struct Variety {
        let base: NSColor
        /// Patches over the base, if any.
        let patch: NSColor?
        let patches: ClosedRange<Int>
        /// Small spots, if any.
        let spot: NSColor?
        /// A head of another colour, if any.
        let head: NSColor?
    }

    private enum Palette {
        static let white = NSColor(calibratedRed: 0.93, green: 0.92, blue: 0.88, alpha: 1)
        static let red = NSColor(calibratedRed: 0.86, green: 0.24, blue: 0.20, alpha: 1)
        static let gold = NSColor(calibratedRed: 0.93, green: 0.66, blue: 0.22, alpha: 1)
        static let paleGold = NSColor(calibratedRed: 0.99, green: 0.82, blue: 0.40, alpha: 1)
        static let black = NSColor(calibratedRed: 0.10, green: 0.10, blue: 0.12, alpha: 1)
        static let fin = NSColor(calibratedRed: 0.80, green: 0.84, blue: 0.86, alpha: 0.85)
        static let eye = NSColor(calibratedRed: 0.08, green: 0.08, blue: 0.10, alpha: 1)
    }

    static let varieties = [
        Variety(base: Palette.white, patch: Palette.red, patches: 2...3, spot: nil, head: nil),
        Variety(base: Palette.gold, patch: Palette.paleGold, patches: 1...1, spot: nil, head: nil),
        Variety(base: Palette.red, patch: nil, patches: 0...0, spot: nil, head: Palette.white),
        Variety(base: Palette.white, patch: Palette.red, patches: 2...3, spot: Palette.black, head: nil),
        Variety(base: Palette.white, patch: Palette.red, patches: 3...4, spot: nil, head: nil),
    ]

    /// Hard edges, so the pixelation picks only the palette's colours.
    private static func context(width: Int, height: Int) -> CGContext {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setShouldAntialias(false)
        return context
    }

    private static func texture(_ context: CGContext) -> SKTexture {
        let texture = SKTexture(cgImage: context.makeImage()!)
        texture.filteringMode = .nearest
        return texture
    }

    /// The body from above, nose along +x, back end at the left edge, with
    /// its pectoral fins.
    static func bodyTexture(_ variety: Variety, random: inout SeededRandom) -> SKTexture {
        let width = 240
        let height = Int(CGFloat(width) * FishSchool.bodyAspect)
        let context = context(width: width, height: height)
        let w = CGFloat(width), h = CGFloat(height), mid = h / 2

        // Pectoral fins, broad and pale, just behind the head.
        let fins = CGMutablePath()
        for side in [-1, 1] as [CGFloat] {
            fins.move(to: CGPoint(x: w * 0.70, y: mid + side * h * 0.14))
            fins.addQuadCurve(to: CGPoint(x: w * 0.50, y: mid + side * h * 0.49),
                              control: CGPoint(x: w * 0.68, y: mid + side * h * 0.46))
            fins.addQuadCurve(to: CGPoint(x: w * 0.56, y: mid + side * h * 0.12),
                              control: CGPoint(x: w * 0.50, y: mid + side * h * 0.26))
        }
        context.addPath(fins)
        context.setFillColor(Palette.fin.cgColor)
        context.fillPath()

        // A long, round-nosed body, widest behind the head.
        let outline = CGMutablePath()
        outline.move(to: CGPoint(x: w, y: mid))
        outline.addCurve(to: CGPoint(x: 0, y: mid + h * 0.06),
                         control1: CGPoint(x: w * 1.0, y: mid + h * 0.48),
                         control2: CGPoint(x: w * 0.36, y: mid + h * 0.50))
        outline.addLine(to: CGPoint(x: 0, y: mid - h * 0.06))
        outline.addCurve(to: CGPoint(x: w, y: mid),
                         control1: CGPoint(x: w * 0.36, y: mid - h * 0.50),
                         control2: CGPoint(x: w * 1.0, y: mid - h * 0.48))
        outline.closeSubpath()

        context.saveGState()
        context.addPath(outline)
        context.clip()
        context.setFillColor(variety.base.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        if let patch = variety.patch {
            context.setFillColor(patch.cgColor)
            for _ in 0..<Int.random(in: variety.patches, using: &random) {
                let length = CGFloat.random(in: 0.18...0.32, using: &random) * w
                context.fillEllipse(in: CGRect(
                    x: .random(in: 0.12...0.78, using: &random) * w - length / 2,
                    y: mid + .random(in: -0.16...0.16, using: &random) * h - h * 0.2,
                    width: length, height: h * .random(in: 0.3...0.45, using: &random)
                ))
            }
        }
        if let spot = variety.spot {
            context.setFillColor(spot.cgColor)
            for _ in 0..<4 {
                let size = CGFloat.random(in: 0.06...0.1, using: &random) * h
                context.fillEllipse(in: CGRect(x: .random(in: 0.2...0.7, using: &random) * w,
                                               y: mid + .random(in: -0.2...0.2, using: &random) * h,
                                               width: size * 1.4, height: size))
            }
        }
        if let head = variety.head {
            context.setFillColor(head.cgColor)
            context.fillEllipse(in: CGRect(x: w * 0.76, y: mid - h * 0.3, width: w * 0.4, height: h * 0.6))
        }
        context.restoreGState()

        context.setFillColor(Palette.eye.cgColor)
        for side in [-1, 1] as [CGFloat] {
            context.fillEllipse(in: CGRect(x: w * 0.88, y: mid + side * h * 0.17 - h * 0.05,
                                           width: h * 0.1, height: h * 0.1))
        }
        return texture(context)
    }

    /// A broad, flowing tail, root at the right edge: pale, tinted by the body
    /// at its root.
    static func tailTexture(_ variety: Variety) -> SKTexture {
        let width = 90
        let height = Int(CGFloat(width) * FishSchool.tailSpan / FishSchool.tailLength)
        let context = context(width: width, height: height)
        let w = CGFloat(width), h = CGFloat(height), mid = h / 2

        let fin = CGMutablePath()
        fin.move(to: CGPoint(x: w, y: mid + h * 0.08))
        fin.addQuadCurve(to: CGPoint(x: 0, y: h * 0.96), control: CGPoint(x: w * 0.45, y: mid + h * 0.2))
        fin.addQuadCurve(to: CGPoint(x: w * 0.25, y: mid), control: CGPoint(x: w * 0.05, y: mid + h * 0.22))
        fin.addQuadCurve(to: CGPoint(x: 0, y: h * 0.04), control: CGPoint(x: w * 0.05, y: mid - h * 0.22))
        fin.addQuadCurve(to: CGPoint(x: w, y: mid - h * 0.08), control: CGPoint(x: w * 0.45, y: mid - h * 0.2))
        fin.closeSubpath()
        context.addPath(fin)
        context.setFillColor(Palette.fin.cgColor)
        context.fillPath()

        context.setFillColor(variety.base.cgColor)
        context.fillEllipse(in: CGRect(x: w * 0.7, y: mid - h * 0.1, width: w * 0.5, height: h * 0.2))
        return texture(context)
    }
}
