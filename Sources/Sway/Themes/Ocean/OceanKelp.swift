import SpriteKit
import simd

/// The Ocean's kelp and seaweed, growing up from the bottom of the screen on
/// three layers of depth: a far forest faded into the water behind every
/// fish, a middle one among the schools, and a few short clumps in front of
/// everything.
///
/// Each layer is drawn once, at one texel per art pixel in an exact palette,
/// into one texture, and swayed by one shader: rows shift sideways by whole
/// art pixels, more the higher they reach, in a slow swell on loops of
/// `u_t`. A moving mouse bends them like a hand through water: along
/// the screen, a row of springs per layer (`Tuning.buckets`) is dragged the
/// way the mouse goes and pushed away from it, then swings back past rest
/// and settles; the shader bends each plant from its foot by the spring
/// under it, more towards its tip. The water's caustics play over the
/// plants (the same net, `OceanTheme.causticSource`), so they catch the
/// light the water shows. The CPU only integrates those springs,
/// while one is moving, and sets the tint the time of day picks.
///
/// Three kinds, each with its own variations of height, curve and colour:
/// giant kelp (a wavy stalk with blades and gas bladders all the way up),
/// bull kelp (a thin stalk, a bulb at the top and long streamers trailing
/// from it) and tufts of sea grass.
final class OceanKelp {
    struct Layer {
        /// Its depth among the schools' layers (0 the farthest school).
        let layer: CGFloat
        /// 0 in front … 1 lost in the water.
        let fog: Double
        /// The tallest plants' height, as shares of the screen's height.
        let height: ClosedRange<Double>
        /// Art pixels between one plant and the next.
        let spacing: ClosedRange<Int>
        /// How far the tallest plants sway, in art pixels.
        let sway: Float
        let seed: UInt64
    }

    enum Tuning {
        /// Back to front.
        static let layers: [Layer] = [
            Layer(layer: -0.5, fog: 0.55, height: 0.30...0.62, spacing: 10...30, sway: 3, seed: 0xCE1_0001),
            Layer(layer: 2.75, fog: 0.22, height: 0.32...0.78, spacing: 26...70, sway: 4, seed: 0xCE1_0002),
            Layer(layer: 4.75, fog: 0, height: 0.14...0.42, spacing: 70...170, sway: 5, seed: 0xCE1_0003),
        ]
        /// Springs along the screen's width, per layer, for the mouse's bend.
        static let buckets = 24
        /// How far around the mouse the water it moves reaches, in points.
        static let mouseRadius: Float = 160
        /// Mouse speed, in points per second, that bends the most.
        static let fullSpeed: Float = 1200
        /// How hard the mouse drags the kelp its way and pushes it aside,
        /// per second squared, in art pixels at the tip of the tallest.
        static let drag: Float = 55
        static let push: Float = 35
        /// The springs: about a 2.5 s swing, damped slowly like in water.
        static let stiffness: Float = 6.3
        static let damping: Float = 1.4
        /// The most a tip bends, in art pixels, and what counts as at rest.
        static let maximumBend: Float = 12
        static let rest: Float = 0.02
        /// Art pixels left clear on each side of a texture, for the sway.
        static let margin = 12
    }

    /// One palette: stalk, blade, highlight and shade.
    private struct Palette {
        let stalk: UInt32, blade: UInt32, light: UInt32, dark: UInt32
    }

    private static let kelpPalettes = [
        Palette(stalk: 0x6B4A1E, blade: 0x9A7428, light: 0xC8A040, dark: 0x58401A),
        Palette(stalk: 0x3E5420, blade: 0x5E7A2C, light: 0x8CA442, dark: 0x2E4018),
        Palette(stalk: 0x5A2A20, blade: 0x86422C, light: 0xB4643C, dark: 0x40201A),
    ]
    private static let grassPalettes = [
        Palette(stalk: 0x2E7040, blade: 0x3A8A4A, light: 0x6AB860, dark: 0x24603A),
        Palette(stalk: 0x4A7A2A, blade: 0x5C9434, light: 0x94C454, dark: 0x3A6022),
    ]

    let tintUniform = SKUniform(name: "u_tint", vectorFloat3: SIMD3(1, 1, 1))

    /// One layer's springs: tip bend in art pixels and its speed, per
    /// bucket, and the uniforms the shader reads them from (4 per vec4).
    private struct Springs {
        let scale: Float
        /// The plants' height that the mouse must be under to reach them, in points.
        let height: Float
        var bend: [Float]
        var speed: [Float]
        let uniforms: [SKUniform]
    }

    private var springs: [Springs] = []
    private var width: Float = 1
    private var lastMouse: CGPoint?
    private var velocity = SIMD2<Float>.zero
    /// Whether a spring is away from rest, so the scene keeps the full rate.
    private(set) var isMoving = false

    /// - Parameters:
    ///   - fishZ: the farthest school's z; a layer sits at `fishZ + layer`.
    ///   - water: the water's colour at a height (share of the screen's), for the fog.
    ///   - timeUniform: the theme's `u_t`, wrapped at 120 s.
    ///   - lightUniform: the theme's `u_rays`, the light's colour and strength.
    func build(in parent: SKNode, size: CGSize, pixel: CGFloat, fishZ: CGFloat,
               water: (CGFloat) -> (r: Double, g: Double, b: Double),
               timeUniform: SKUniform, lightUniform: SKUniform) {
        self.width = Float(size.width)
        let columns = Int((size.width / pixel).rounded(.up))
        let screenRows = Int((size.height / pixel).rounded(.up))
        for layer in Tuning.layers {
            let rows = Int(Double(screenRows) * layer.height.upperBound) + 8
            let width = columns + 2 * Tuning.margin
            var canvas = PixelCanvas(width: width, height: rows)
            var random = SeededRandom(seed: layer.seed)
            let fogColour = water(CGFloat(layer.height.lowerBound + layer.height.upperBound) / 4)
            func faded(_ hex: UInt32) -> Pixel {
                func channel(_ shift: UInt32, _ target: Double) -> UInt32 {
                    let value = Double(hex >> shift & 0xFF) / 255
                    return UInt32(((value + (target - value) * layer.fog) * 255).rounded())
                }
                return Pixel(channel(16, fogColour.r) << 16 | channel(8, fogColour.g) << 8 | channel(0, fogColour.b))
            }
            var x = Tuning.margin + Int.random(in: 0...layer.spacing.upperBound / 2, using: &random)
            while x < width - Tuning.margin {
                let tallest = Double(screenRows) * Double.random(in: layer.height, using: &random)
                let pick = Double.random(in: 0..<1, using: &random)
                if pick < 0.45 {
                    let palette = Self.kelpPalettes[Int.random(in: 0..<3, using: &random)]
                    drawGiantKelp(at: x, height: Int(tallest), palette: palette, faded: faded, on: &canvas, random: &random)
                } else if pick < 0.7 {
                    let palette = Self.kelpPalettes[Int.random(in: 0..<3, using: &random)]
                    drawBullKelp(at: x, height: Int(tallest * 0.9), palette: palette, faded: faded, on: &canvas, random: &random)
                } else {
                    let palette = Self.grassPalettes[Int.random(in: 0..<2, using: &random)]
                    drawSeaGrass(at: x, height: Int(tallest * Double.random(in: 0.25...0.45, using: &random)),
                                 palette: palette, faded: faded, on: &canvas, random: &random)
                }
                x += Int.random(in: layer.spacing, using: &random)
            }

            let texture = SKTexture(cgImage: canvas.image())
            texture.filteringMode = .nearest
            let sprite = SKSpriteNode(texture: texture,
                                      size: CGSize(width: CGFloat(width) * pixel, height: CGFloat(rows) * pixel))
            sprite.anchorPoint = .zero
            sprite.position = CGPoint(x: -CGFloat(Tuning.margin) * pixel, y: 0)
            sprite.zPosition = fishZ + layer.layer
            let bendUniforms = (0..<Tuning.buckets / 4).map { SKUniform(name: "u_bend\($0)", vectorFloat4: .zero) }
            springs.append(Springs(scale: layer.sway / 5,
                                   height: Float(size.height) * Float(layer.height.upperBound),
                                   bend: Array(repeating: 0, count: Tuning.buckets),
                                   speed: Array(repeating: 0, count: Tuning.buckets),
                                   uniforms: bendUniforms))
            sprite.shader = SKShader(source: Self.shaderSource, uniforms: [
                SKUniform(name: "u_grid", vectorFloat2: SIMD2(Float(width), Float(rows))),
                SKUniform(name: "u_origin", vectorFloat2: SIMD2(Float(sprite.position.x), Float(size.width))),
                SKUniform(name: "u_sway", vectorFloat2: SIMD2(layer.sway, Float(Double(screenRows) * layer.height.upperBound))),
                SKUniform(name: "u_height", float: Float(size.height)),
                timeUniform, tintUniform, lightUniform,
            ] + bendUniforms)
            parent.addChild(sprite)
        }
    }

    /// Moves the springs: the mouse drags the kelp near it its way and
    /// pushes it aside; each spring swings back and settles. Cheap, and
    /// skipped entirely once every spring is at rest and the mouse still.
    /// - Parameter mouse: the pointer, or nil when it is on another screen.
    func update(mouse: CGPoint?, dt: CGFloat) {
        guard dt > 0 else { return }
        let dt = Float(min(dt, 0.1))
        var raw = SIMD2<Float>.zero
        if let mouse, let lastMouse {
            raw = SIMD2(Float(mouse.x - lastMouse.x), Float(mouse.y - lastMouse.y)) / dt
        }
        lastMouse = mouse
        velocity += (raw - velocity) * min(dt * 12, 1)
        if simd_length(velocity) < 1 { velocity = .zero }
        let stirring = velocity != .zero && mouse != nil
        guard stirring || isMoving else { return }

        let center = mouse.map { SIMD2(Float($0.x), Float($0.y)) } ?? .zero
        let speed = min(simd_length(velocity) / Tuning.fullSpeed, 1.5)
        let along = max(min(velocity.x / Tuning.fullSpeed, 1.5), -1.5)
        // Substeps keep the spring stable at a low frame rate.
        let substeps = max(Int((dt / (1 / 60)).rounded(.up)), 1)
        let h = dt / Float(substeps)
        var moving = false
        for l in springs.indices {
            var layer = springs[l]
            let reach = stirring
                ? 1 - smoothstep(layer.height * 0.8, layer.height + Tuning.mouseRadius, center.y)
                : 0
            for i in 0..<Tuning.buckets {
                var drive: Float = 0
                if reach > 0 {
                    let x = Float(i) / Float(Tuning.buckets - 1) * width
                    let d = (x - center.x) / Tuning.mouseRadius
                    let near = exp(-d * d) * reach * layer.scale
                    drive = near * (Tuning.drag * along + Tuning.push * speed * d)
                }
                var bend = layer.bend[i], speed = layer.speed[i]
                for _ in 0..<substeps {
                    speed += (drive - Tuning.stiffness * bend - Tuning.damping * speed) * h
                    bend = max(min(bend + speed * h, Tuning.maximumBend), -Tuning.maximumBend)
                }
                if !stirring && abs(bend) < Tuning.rest && abs(speed) < Tuning.rest { bend = 0; speed = 0 }
                moving = moving || bend != 0 || speed != 0
                layer.bend[i] = bend
                layer.speed[i] = speed
            }
            for (j, uniform) in layer.uniforms.enumerated() {
                uniform.vectorFloat4Value = SIMD4(layer.bend[j * 4], layer.bend[j * 4 + 1],
                                                  layer.bend[j * 4 + 2], layer.bend[j * 4 + 3])
            }
            springs[l] = layer
        }
        isMoving = moving
    }

    private func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t = max(min((x - edge0) / (edge1 - edge0), 1), 0)
        return t * t * (3 - 2 * t)
    }

    // MARK: - Drawing

    /// A wavy stalk with blades on alternate sides all the way up, a gas
    /// bladder at each blade's foot, and a fan of young blades at the top.
    private func drawGiantKelp(at base: Int, height: Int, palette: Palette, faded: (UInt32) -> Pixel,
                               on canvas: inout PixelCanvas, random: inout SeededRandom) {
        let stalk = faded(palette.stalk), blade = faded(palette.blade)
        let light = faded(palette.light), dark = faded(palette.dark)
        let phase = Double.random(in: 0...(2 * .pi), using: &random)
        let wave = Double.random(in: 0.04...0.08, using: &random)
        let amplitude = Double.random(in: 0.8...2.2, using: &random)
        func stalkX(_ y: Int) -> Int { base + Int((sin(Double(y) * wave + phase) * amplitude).rounded()) }
        for y in 0..<height {
            canvas.set(stalkX(y), y, stalk)
            if y < height / 6 { canvas.set(stalkX(y) + 1, y, dark) }
        }
        var side = Bool.random(using: &random) ? 1 : -1
        var y = Int.random(in: 4...8, using: &random)
        while y < height - 3 {
            let x = stalkX(y)
            let taper = 1 - Double(y) / Double(height) * 0.6
            let length = max(Int((Double(Int.random(in: 4...7, using: &random)) * taper).rounded()), 2)
            for i in 1...length {
                let by = y + i / 2
                canvas.set(x + side * i, by, blade)
                if i >= 2 && i < length { canvas.set(x + side * i, by + 1, light) }
                if i >= 3 && i < length - 1 { canvas.set(x + side * i, by - 1, dark) }
            }
            canvas.set(x + side, y, light)
            side = -side
            y += Int.random(in: 3...5, using: &random)
        }
        let top = stalkX(height - 1)
        for (dx, length) in [(-1, 4), (0, 5), (1, 4)] {
            for i in 1...length { canvas.set(top + dx * (i + 1) / 2, height - 1 + i, i == length ? light : blade) }
        }
    }

    /// A thin stalk rising in one long curve, a round bulb at its top and
    /// streamers trailing from the bulb, mostly to one side.
    private func drawBullKelp(at base: Int, height: Int, palette: Palette, faded: (UInt32) -> Pixel,
                              on canvas: inout PixelCanvas, random: inout SeededRandom) {
        let stalk = faded(palette.stalk), blade = faded(palette.blade)
        let light = faded(palette.light), dark = faded(palette.dark)
        let lean = Double.random(in: -6...6, using: &random)
        func stalkX(_ y: Int) -> Int {
            let t = Double(y) / Double(max(height, 1))
            return base + Int((lean * t * t).rounded())
        }
        for y in 0..<height { canvas.set(stalkX(y), y, stalk) }
        let bx = stalkX(height - 1), by = height
        for (dx, dy) in [(-1, 0), (0, 0), (1, 0), (-1, 1), (0, 1), (1, 1), (0, 2), (0, -1)] {
            canvas.set(bx + dx, by + dy, dy <= 0 ? dark : light)
        }
        canvas.set(bx - 1, by + 2, light)
        canvas.set(bx + 1, by + 2, blade)
        let drift = lean >= 0 ? 1 : -1
        let streamers = Int.random(in: 4...6, using: &random)
        for k in 0..<streamers {
            let side = k == 0 ? -drift : drift
            let length = Int.random(in: 8...18, using: &random)
            let droop = Double.random(in: 0.1...0.55, using: &random)
            let ripple = Double.random(in: 0...(2 * .pi), using: &random)
            let colour = k.isMultiple(of: 2) ? blade : dark
            for i in 1...length {
                let wy = Int((Double(i) * (0.6 - droop) + sin(Double(i) * 0.45 + ripple) * 0.8).rounded())
                canvas.set(bx + side * (i + 1), by + 1 + wy, i == length ? light : colour)
            }
        }
    }

    /// A tuft of grass blades fanning out from one foot.
    private func drawSeaGrass(at base: Int, height: Int, palette: Palette, faded: (UInt32) -> Pixel,
                              on canvas: inout PixelCanvas, random: inout SeededRandom) {
        let colours = [faded(palette.blade), faded(palette.light), faded(palette.stalk), faded(palette.dark)]
        let blades = Int.random(in: 3...6, using: &random)
        for k in 0..<blades {
            let tall = max(Int(Double(height) * Double.random(in: 0.5...1, using: &random)), 4)
            let lean = Double.random(in: -0.45...0.45, using: &random)
            let phase = Double.random(in: 0...(2 * .pi), using: &random)
            let colour = colours[k % colours.count]
            let foot = base + Int.random(in: -2...2, using: &random)
            for y in 0..<tall {
                let x = foot + Int((lean * Double(y) + sin(Double(y) * 0.18 + phase) * 0.7).rounded())
                canvas.set(x, y, colour)
                if y < tall / 3 { canvas.set(x + 1, y, colour) }
            }
        }
    }

    // MARK: - Shader

    /// u_texture is the layer's plants, u_grid texels; u_origin where the
    /// sprite starts and the screen's width, in points; u_sway how far the
    /// tallest sway (art pixels) and how tall they are (art pixels);
    /// u_bend0…5 the mouse's springs along the screen (tip bend, art
    /// pixels); u_tint the time of day; u_rays the light's colour and
    /// strength and u_height the screen's height, for the caustics.
    private static let shaderSource = """
    #define PIXEL \(Double(OceanTheme.Tuning.pixel))
    #define LAST_BUCKET \(Double(Tuning.buckets - 1))
    // Frequencies are multiples of W = 2π/120, so the swell loops when u_t wraps.
    #define W 0.0523599

    \(OceanTheme.causticSource)

    void main() {
        vec2 cell = floor(v_tex_coord * u_grid);

        // The swell: a row sways more the higher it reaches, in a slow wave
        // rolling along the forest, by whole art pixels.
        float reach = pow(clamp(cell.y / u_sway.y, 0.0, 1.2), 1.4);
        float swell = 0.8 * sin(u_t * W * 5.0 + cell.y * 0.035 + cell.x * 0.02)
                    + 0.35 * sin(u_t * W * 13.0 + cell.y * 0.08 + cell.x * 0.05);
        float shift = u_sway.x * reach * swell;

        // The mouse's springs, read between buckets: each plant bends from
        // its foot, little low down and most at its tip.
        float f = clamp((u_origin.x + (cell.x + 0.5) * PIXEL) / u_origin.y, 0.0, 1.0) * LAST_BUCKET;
        float bend = dot(u_bend0, max(1.0 - abs(f - vec4(0.0, 1.0, 2.0, 3.0)), 0.0))
                   + dot(u_bend1, max(1.0 - abs(f - vec4(4.0, 5.0, 6.0, 7.0)), 0.0))
                   + dot(u_bend2, max(1.0 - abs(f - vec4(8.0, 9.0, 10.0, 11.0)), 0.0))
                   + dot(u_bend3, max(1.0 - abs(f - vec4(12.0, 13.0, 14.0, 15.0)), 0.0))
                   + dot(u_bend4, max(1.0 - abs(f - vec4(16.0, 17.0, 18.0, 19.0)), 0.0))
                   + dot(u_bend5, max(1.0 - abs(f - vec4(20.0, 21.0, 22.0, 23.0)), 0.0));
        float lever = clamp(cell.y / u_sway.y, 0.0, 1.15);
        shift += bend * lever * lever;

        vec2 source = vec2(cell.x - floor(shift + 0.5), cell.y);
        float inside = step(0.0, source.x) * step(source.x, u_grid.x - 1.0);
        vec4 c = texture2D(u_texture, (source + 0.5) / u_grid) * inside;

        // The caustics catch the plants, art pixel by art pixel, fainter
        // deeper down.
        vec2 at = vec2(u_origin.x, 0.0) + (cell + 0.5) * PIXEL;
        float light = caustic(at, u_t * W) * (0.35 + 0.65 * clamp(at.y / u_height, 0.0, 1.0)) * u_rays.w;
        float lit = step(0.45, light);
        c.rgb = mix(c.rgb, min(c.rgb * 1.45 + u_rays.rgb * 0.08, vec3(1.0)) * c.a, lit * 0.7);
        gl_FragColor = vec4(c.rgb * u_tint, c.a);
    }
    """
}
