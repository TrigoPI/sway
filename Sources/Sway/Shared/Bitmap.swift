import CoreGraphics
import SpriteKit

/// Offscreen drawing for textures: an sRGB bitmap with premultiplied alpha,
/// and the texture made from it.
enum Bitmap {
    /// A clear bitmap to draw into. Pass `antialiased: false` for pixel art.
    static func context(width: Int, height: Int, antialiased: Bool = true) -> CGContext {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        if !antialiased { context.setShouldAntialias(false) }
        return context
    }

    /// The same, each side rounded up to whole pixels.
    static func context(width: CGFloat, height: CGFloat, antialiased: Bool = true) -> CGContext {
        context(width: Int(width.rounded(.up)), height: Int(height.rounded(.up)), antialiased: antialiased)
    }

    /// What has been drawn so far, as a texture.
    static func texture(_ context: CGContext, filtering: SKTextureFilteringMode) -> SKTexture {
        let texture = SKTexture(cgImage: context.makeImage()!)
        texture.filteringMode = filtering
        return texture
    }
}
