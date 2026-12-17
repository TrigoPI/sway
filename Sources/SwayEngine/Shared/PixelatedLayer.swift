import SpriteKit
import simd

/// A layer whose content is pixelated as a whole, at one block per art pixel.
///
/// The content is shrunk by the art pixel's size inside an effect node, which
/// grows it back: the effect renders at about one texel per art pixel instead
/// of the screen's full resolution, and a shader draws each texel back as one
/// crisp block. Moving and rotating things stay on the same pixel grid, and
/// the extra pass stays small.
///
/// The effect node's render covers its children's frame, and is made again
/// whenever that frame changes, which costs several points of CPU; a clear
/// sprite past the screen's edges (`bleed`) holds it still. The shader needs
/// it too, to keep its grid fixed to the screen.
final class PixelatedLayer {
    /// Side of one art pixel, in points.
    let pixel: CGFloat
    /// How far past the screen edges the render reaches, in points: more than
    /// anything inside it ever sticks out, so its frame never changes. A whole
    /// number of art pixels, so the render's texels line up with them.
    let bleed: CGSize
    /// Holds everything pixelated, laid out in scene points.
    let content = SKNode()

    private let pixelator = SKEffectNode()
    private var renderFrame: CGRect = .null
    private let frameUniform = SKUniform(name: "u_frame", vectorFloat4: vector_float4(0, 0, 1, 1))
    /// One texel of the render, in scene points: the art pixel over the screen's scale.
    private let texelUniform: SKUniform
    private var screenScale: CGFloat?

    init(pixel: CGFloat, bleed: CGSize) {
        self.pixel = pixel
        self.bleed = bleed
        texelUniform = SKUniform(name: "u_texel", float: Float(pixel / 2))
    }

    /// - Parameter backZ: where the clear frame holder sits, behind everything in `content`.
    func build(in parent: SKNode, size: CGSize, backZ: CGFloat) {
        pixelator.shouldEnableEffects = true
        pixelator.shouldRasterize = false
        pixelator.shader = SKShader(
            source: Self.shaderSource,
            uniforms: [SKUniform(name: "u_pixel", float: Float(pixel)), frameUniform, texelUniform]
        )
        parent.addChild(pixelator)
        pixelator.setScale(pixel)
        content.setScale(1 / pixel)
        pixelator.addChild(content)
        let extent = CGRect(origin: .zero, size: size).insetBy(dx: -bleed.width, dy: -bleed.height)
        let frameHolder = SKSpriteNode(color: .clear, size: extent.size)
        frameHolder.anchorPoint = .zero
        frameHolder.position = extent.origin
        frameHolder.zPosition = backZ
        content.addChild(frameHolder)
        refresh()
    }

    /// Hands the shader the frame it renders and the size of its texels, when
    /// they change; with the frame held still, that is only once. Call it each
    /// frame: the screen's scale is only known once the scene is in a window.
    func refresh() {
        if let scale = pixelator.scene?.view?.window?.backingScaleFactor, scale != screenScale {
            screenScale = scale
            texelUniform.floatValue = Float(pixel / scale)
        }
        let frame = pixelator.calculateAccumulatedFrame()
        guard frame != renderFrame, frame.width > 0, frame.height > 0 else { return }
        renderFrame = frame
        frameUniform.vectorFloat4Value = vector_float4(Float(frame.minX), Float(frame.minY),
                                                       Float(frame.width), Float(frame.height))
    }

    /// Reads the render back in blocks of u_pixel points, each taking the
    /// colour of one texel inside it, sampled at that texel's centre so the
    /// filtering mixes in no neighbour. u_frame is the render's origin and size
    /// in scene points, so the blocks line up with the screen; u_texel is one
    /// texel, in scene points.
    private static let shaderSource = """
    void main() {
        vec2 p = u_frame.xy + v_tex_coord * u_frame.zw;
        vec2 sample = floor(p / u_pixel) * u_pixel + u_texel * 0.5;
        gl_FragColor = texture2D(u_texture, (sample - u_frame.xy) / u_frame.zw);
    }
    """
}
