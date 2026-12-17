import AppKit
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

    /// Packs images into one atlas and returns each one's texture under its
    /// name. Textures from one atlas share a sheet, so SpriteKit draws the
    /// sprites that use them in one pass instead of one per texture.
    static func atlas(_ images: [String: CGImage], filtering: SKTextureFilteringMode) -> [String: SKTexture] {
        let atlas = SKTextureAtlas(dictionary: images.mapValues {
            NSImage(cgImage: $0, size: CGSize(width: $0.width, height: $0.height))
        })
        var textures: [String: SKTexture] = [:]
        for name in images.keys {
            let texture = atlas.textureNamed(name)
            texture.filteringMode = filtering
            textures[name] = texture
        }
        return textures
    }
}
