import AppKit
import SpriteKit
import simd

/// An enchanted forest at night in pixel art: a canopy overhead, great
/// trunks at the edges, a path into a clearing lit from within, beds of
/// flowers, glowing specks in the grass. The leaves sway in a breeze and part
/// around a moving mouse; glowing things twinkle. Glowing plants stand in
/// the grass and bend away from the mouse. Fireflies and glowing moths drift
/// over it all, keeping clear of the icons and
/// scattering from the mouse, and glowing butterflies flutter around each
/// icon.
///
/// The backdrop is one full-screen sprite with a fragment shader. Its two
/// layers are drawn once at one texel per art pixel (`ForestBackdrop`): the
/// still background is the sprite's texture, the foliage a second texture the
/// shader samples shifted by whole art pixels, so the leaves move on the grid
/// and stay crisp. The sway loops on `u_t`, so it costs no CPU; the CPU only
/// hands over where the mouse stirs the leaves.
final class ForestTheme: Theme {
    let backgroundColor = NSColor(calibratedRed: 0.02, green: 0.05, blue: 0.04, alpha: 1)

    enum Tuning {
        /// Side of one art pixel, in points. Must match the shader.
        static let pixel: CGFloat = 4
        /// Reach of the parting around the mouse, in points.
        static let partRadius: CGFloat = 130
        /// How the parting follows the mouse's speed.
        static let part = MouseStir.Tuning(fullSpeed: 1100, rise: 6, fade: 0.8)
    }

    private let timeUniform = SKUniform(name: "u_t", float: 0)
    /// The parting: its centre (points), strength (0...1) and reach (points).
    private let partUniform = SKUniform(name: "u_part", vectorFloat4: vector_float4(0, 0, 0, 1))
    private var part = MouseStir(Tuning.part)
    private var obstacles: [CGRect] = []
    private let fireflies = Fireflies(look: .forest)
    private let butterflies = IconButterflies()
    private let plants = GlowingPlants()

    /// Drawing order over the backdrop.
    private enum Layer {
        /// Plants and the light they cast take up to half a step over this.
        static let plants: CGFloat = 0
        static let fliers: CGFloat = 1
        /// The icons' butterflies flutter in front of the drifting fliers.
        static let butterflies: CGFloat = 2
    }

    func build(in scene: SKScene) {
        let size = scene.size
        let columns = Int((size.width / Tuning.pixel).rounded(.up))
        let rows = Int((size.height / Tuning.pixel).rounded(.up))
        let backdrop = ForestBackdrop(width: columns, height: rows)

        let wood = SKSpriteNode(texture: backdrop.background.texture())
        wood.size = size
        wood.anchorPoint = .zero
        wood.position = .zero
        wood.zPosition = -1
        wood.shader = SKShader(
            source: Self.shaderSource,
            uniforms: [
                SKUniform(name: "u_size", vectorFloat2: vector_float2(Float(size.width), Float(size.height))),
                SKUniform(name: "u_grid", vectorFloat2: vector_float2(Float(columns), Float(rows))),
                SKUniform(name: "u_foliage", texture: backdrop.foliage.texture()),
                partUniform,
                timeUniform,
            ]
        )
        scene.addChild(wood)

        plants.build(in: scene, size: size, pixel: Tuning.pixel, zPosition: Layer.plants)
        let art = ForestArt()
        butterflies.build(in: scene, art: art, pixel: Tuning.pixel, zPosition: Layer.butterflies)
        fireflies.build(in: scene, size: size, fireflies: art.fireflies, moths: art.moths,
                        pixel: Tuning.pixel, zPosition: Layer.fliers)
    }

    func setPersonAreas(_ areas: [CGRect]) {
        fireflies.setPersonAreas(areas)
    }

    func update(dt: CGFloat, time: CGFloat, mouse: CGPoint?, obstacles: [CGRect]) -> Bool {
        // The sway's and twinkling's frequencies are multiples of 2π/120, so
        // wrapping keeps the shader's float precise for days.
        timeUniform.floatValue = Float(time.truncatingRemainder(dividingBy: 120))
        if part.update(mouse: mouse, dt: dt) {
            partUniform.vectorFloat4Value = vector_float4(Float(part.center.x), Float(part.center.y),
                                                          Float(part.strength), Float(Tuning.partRadius))
        }
        if obstacles != self.obstacles {
            self.obstacles = obstacles
            fireflies.layOut(obstacles)
            butterflies.layOut(obstacles)
            plants.layOut(obstacles)
        }
        butterflies.update(time: time)
        let bending = plants.update(dt: dt, time: time, mouse: mouse)
        let fleeing = fireflies.update(dt: dt, time: time, mouse: mouse)
        return part.strength > 0 || fleeing || bending
    }

    // MARK: - Shader

    /// u_texture is the still background, u_foliage the leaves over it, both
    /// u_grid texels; u_part the parting's centre (points), strength and reach
    /// (points).
    private static let shaderSource = """
    #define PIXEL \(Double(Tuning.pixel))
    #define GLOW \(ForestBackdrop.Tuning.glowLuminance)
    // Frequencies are multiples of W = 2π/120, so everything loops when u_t wraps.
    #define W 0.0523599

    float hash(vec2 c) { return fract(sin(dot(c, vec2(12.9898, 78.233))) * 43758.5453); }

    void main() {
        vec2 cell = floor(v_tex_coord * u_size / PIXEL);
        vec3 color = texture2D(u_texture, (cell + 0.5) / u_grid).rgb;

        // The breeze: leaves hanging from the canopy swing more the farther
        // they are from the top, plants growing from the ground the higher
        // they reach. Shifts are whole art pixels, so the leaves stay crisp.
        float v = (cell.y + 0.5) / u_grid.y;
        float weight = v > 0.45 ? clamp((1.0 - v) / 0.4, 0.15, 1.0) : clamp(v / 0.3, 0.35, 1.0);
        float sway = weight * (1.2 * sin(u_t * W * 9.0 + cell.y * 0.05 + cell.x * 0.012)
                             + 0.6 * sin(u_t * W * 23.0 + cell.x * 0.09 + cell.y * 0.03));
        vec2 shift = vec2(floor(sway + 0.5), 0.0);

        // The mouse parts the leaves: what lies near it is pushed away,
        // as much as it moves fast.
        vec2 d = (cell + 0.5) * PIXEL - u_part.xy;
        float dist = max(length(d), 1.0);
        float k = u_part.z * clamp(1.0 - dist / u_part.w, 0.0, 1.0);
        shift += floor(d / dist * k * k * 10.0 + 0.5);

        vec4 leaf = texture2D(u_foliage, (cell - shift + 0.5) / u_grid);
        color = mix(color, leaf.rgb, step(0.5, leaf.a));

        // Glowing specks and flower hearts twinkle, each at its own pace, in three steps.
        float bright = step(GLOW, dot(color, vec3(0.3, 0.5, 0.2)));
        float pace = 2.0 + floor(hash(cell) * 5.0);
        float twinkle = 0.5 + 0.5 * sin(u_t * W * pace + hash(cell + 3.0) * 6.2832);
        color *= mix(1.0, 0.45 + 0.55 * floor(twinkle * 2.0 + 0.5) / 2.0, bright);

        gl_FragColor = vec4(color, 1.0);
    }
    """
}
