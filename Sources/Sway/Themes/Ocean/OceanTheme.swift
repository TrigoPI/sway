import AppKit
import SpriteKit
import simd

/// The open sea in pixel art, seen from the side and from well under the
/// surface, which never shows: water darkening with depth in a few flat bands,
/// light shimmering in the shallower water at the top.
///
/// Everything is pixelated as a whole by a `PixelatedLayer`, as in the Pond,
/// so the water's shader runs once per art pixel and what swims in it stays
/// on the same grid.
final class OceanTheme: Theme {
    let backgroundColor = NSColor(calibratedRed: 0.02, green: 0.07, blue: 0.15, alpha: 1)

    enum Tuning {
        /// Side of one art pixel, in points.
        static let pixel: CGFloat = 4
        /// How far past the screen edges the pixelated layer's render reaches,
        /// in points: more than anything inside it ever sticks out, so its
        /// frame never changes. A whole number of art pixels.
        static let bleed = CGSize(width: 220, height: 140)
    }

    /// Drawing order inside the pixelated layer.
    private enum Layer {
        static let water: CGFloat = -1
    }

    private let pixelated = PixelatedLayer(pixel: Tuning.pixel, bleed: Tuning.bleed)
    private let timeUniform = SKUniform(name: "u_t", float: 0)

    func build(in scene: SKScene) {
        let size = scene.size
        pixelated.build(in: scene, size: size, backZ: Layer.water - 1)

        let water = SKSpriteNode(color: .black, size: size)
        water.anchorPoint = .zero
        water.position = .zero
        water.zPosition = Layer.water
        water.shader = SKShader(
            source: Self.waterShaderSource,
            uniforms: [
                SKUniform(name: "u_size", vectorFloat2: vector_float2(Float(size.width), Float(size.height))),
                timeUniform,
            ]
        )
        pixelated.content.addChild(water)
        pixelated.refresh()
    }

    func update(dt: CGFloat, time: CGFloat, mouse: CGPoint?, obstacles: [CGRect]) -> Bool {
        // The water's frequencies are multiples of 2π/120, so wrapping keeps
        // the shader's float precise for days.
        timeUniform.floatValue = Float(time.truncatingRemainder(dividingBy: 120))
        pixelated.refresh()
        return false
    }

    // MARK: - Shaders

    /// The water: bands of colour from the top of the screen down to the
    /// depths, their edges broken by an ordered dither on the art pixel grid,
    /// and streaks of light shimmering in the top band, fading with depth.
    private static let waterShaderSource = """
    // Frequencies are multiples of W = 2π/120, so the pattern loops when u_t wraps.
    #define W 0.0523599
    #define PIXEL \(Double(Tuning.pixel))
    #define BANDS 7.0

    // Ordered dither, 0…1, on a 4×4 cell grid.
    float bayer2(vec2 a) {
        a = floor(a);
        return fract(a.x / 2.0 + a.y * a.y * 0.75);
    }
    float bayer4(vec2 a) {
        return bayer2(0.5 * a) * 0.25 + bayer2(a);
    }

    void main() {
        vec2 p = v_tex_coord * u_size;
        vec2 cell = floor(p / PIXEL);

        // 0 at the top of the screen, 1 at the bottom.
        float depth = clamp(1.0 - p.y / u_size.y, 0.0, 1.0);

        vec3 shallow = vec3(0.13, 0.42, 0.52);
        vec3 middle = vec3(0.05, 0.22, 0.36);
        vec3 deep = vec3(0.02, 0.07, 0.15);
        // Depth falls into flat bands; the dither picks between two bands near an edge.
        float level = floor(pow(depth, 0.8) * BANDS + bayer4(cell));
        float shade = clamp(level / BANDS, 0.0, 1.0);
        vec3 color = shade < 0.5
            ? mix(shallow, middle, shade * 2.0)
            : mix(middle, deep, shade * 2.0 - 1.0);

        // Light from the surface far above, shimmering in slanted streaks.
        float streak = sin(p.x * 0.02 + p.y * 0.008 + u_t * 3.0 * W)
                     * sin(p.x * 0.047 - p.y * 0.011 - u_t * 5.0 * W);
        float shimmer = step(0.55, streak) * step(bayer4(cell) * 0.6, 1.0 - depth * 4.0);
        color = mix(color, shallow * 1.35, shimmer * 0.5);

        gl_FragColor = vec4(color, 1.0);
    }
    """
}
