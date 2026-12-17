import SpriteKit
import simd

/// What the weather lays in front of the whole Meadow, grass and leaves
/// included: rain, snow and fog, drawn by one full-screen sprite with a
/// fragment shader on the art grid. No node per drop or flake: the CPU only
/// passes the amounts, written when they change, and the time.
///
/// - Rain falls in streaks one art pixel wide, in three layers (near ones
///   longer, brighter and faster), slanted by the wind; a drizzle is finer,
///   shorter, paler and denser. Drops splash on the lawn.
/// - Snow falls in flakes of one or two art pixels, slower, swaying.
/// - Fog rises from the ground and lies between the trees in banks of a few
///   flat levels with crisp, billowing tops, a checker one art pixel high
///   where two meet, and drifts.
/// - A lightning flash (`u_flash`, `MeadowLightning`'s) lights the rain and
///   lifts everything behind it, the grass and the leaves included.
///
/// When the wind changes the slant, drops already falling keep theirs: only
/// those that start above the screen afterwards take the new one, a front
/// that sweeps down with the rain, so the pattern never jumps. A new slant
/// waits for the last front to have passed.
///
/// Every motion loops on `u_t` (the theme's period), so the time can wrap.
/// Hidden while none of it shows, so a clear day costs nothing.
final class MeadowVeil {
    enum Tuning {
        /// How far the wind slants the rain, in art pixels across per pixel
        /// down: in still air and in a storm. Snow drifts further.
        static let slant: (calm: Float, storm: Float) = (0.12, 1.0)
        static let snowSlant: Float = 1.3
        /// How much more a gale (wind past 0.6) slants it, per unit of wind.
        static let gale: Float = 0.8
        /// The slowest rain and snow fall, in art pixels a second. Must
        /// match the shader's layers.
        static let slowest: (rain: Float, snow: Float) = (70, 9)
    }

    private let node = SKSpriteNode(color: .clear, size: .zero)
    private let precipitationUniform = SKUniform(name: "u_precip", vectorFloat4: .zero)
    /// The slant before the last change, after it, and when it changed (in `u_t`).
    private let slantUniform = SKUniform(name: "u_slant", vectorFloat4: .zero)
    private var slant = SIMD3<Float>(-1, -1, 0)
    /// A slant waiting for the last front to pass, and how long a front takes.
    private var pendingSlant: Float?
    private var frontTime: Float = 0
    private var rows: Float = 0
    private var isVeiled = false
    /// Whether a lightning flash is on: the veil shows for it even in a dry sky.
    var isFlashing = false {
        didSet { updateHidden() }
    }
    private let fogUniform = SKUniform(name: "u_fog", vectorFloat4: .zero)
    private let rainColorUniform = SKUniform(name: "u_rain_color", vectorFloat3: .zero)
    private let snowColorUniform = SKUniform(name: "u_snow_color", vectorFloat3: .zero)

    /// - Parameters:
    ///   - time: the theme's `u_t`, shared with its backdrop.
    ///   - lawnTop: the lawn's top row, where drops splash below.
    ///   - flash: `MeadowLightning`'s.
    func build(in parent: SKNode, size: CGSize, pixel: CGFloat, lawnTop: Int, time: SKUniform,
               flash: SKUniform, zPosition: CGFloat) {
        let columns = (size.width / pixel).rounded(.up), rows = (size.height / pixel).rounded(.up)
        self.rows = Float(rows)
        slant = SIMD3(-1, -1, 0)
        pendingSlant = nil
        isVeiled = false
        isFlashing = false
        node.size = size
        node.anchorPoint = .zero
        node.position = .zero
        node.zPosition = zPosition
        node.isHidden = true
        node.shader = SKShader(source: Self.shaderSource(pixel: pixel), uniforms: [
            SKUniform(name: "u_size", vectorFloat2: vector_float2(Float(size.width), Float(size.height))),
            SKUniform(name: "u_grid", vectorFloat2: vector_float2(Float(columns), Float(rows))),
            SKUniform(name: "u_ground", float: Float(lawnTop)),
            precipitationUniform, slantUniform, fogUniform, rainColorUniform, snowColorUniform, time, flash,
        ])
        parent.addChild(node)
    }

    /// Writes what shows; meant for the weather's cadence, not every frame.
    /// - Parameter time: `u_t` now.
    func show(_ weather: MeadowWeather, palette: MeadowPalette, time: Float) {
        isVeiled = weather.isVeiled
        updateHidden()
        guard isVeiled else { return }
        let wind = min(max(weather.wind, 0), 1)
        // A strong wind slants the rain further still.
        let slant = Tuning.slant.calm + (Tuning.slant.storm - Tuning.slant.calm) * wind
            + Tuning.gale * max(wind - 0.6, 0)
        // Snapped to eighths, so the streaks' steps stay regular.
        let snapped = (slant * 8).rounded() / 8
        // Snow falls slowly: a front takes longer to sweep down through it.
        frontTime = rows / (weather.snow > 0.001 ? Tuning.slowest.snow : Tuning.slowest.rain) + 1
        change(slant: snapped, at: time)
        set(precipitationUniform, SIMD4(weather.rain, weather.snow, 0, weather.drizzle))
        set(fogUniform, SIMD4(palette.mist, weather.fog))
        // Rain catches the light of the sky, a drizzle's finer drops more of it;
        // snow is the palest thing in the scene.
        let light = simd_mix(palette.mist, SIMD3(repeating: 1), SIMD3(repeating: 0.25 + 0.2 * weather.drizzle))
        set(rainColorUniform, light)
        // Still pale at night, when the mist is dark.
        let snow = simd_min(simd_max(palette.mist * 1.25 + 0.08, SIMD3(0.34, 0.38, 0.50)), SIMD3(repeating: 1))
        set(snowColorUniform, snow)
    }

    /// Steps a pending slant in once the last front has passed; cheap enough
    /// for every frame.
    func update(time: Float) {
        guard let pending = pendingSlant else { return }
        change(slant: pending, at: time)
    }

    /// `u_t` wrapped: the last front, if any, is taken as passed.
    func settle() {
        guard slant.x != slant.y else { return }
        slant = SIMD3(slant.y, slant.y, 0)
        set(slantUniform, SIMD4(slant, 0))
    }

    private func change(slant target: Float, at time: Float) {
        guard target != slant.y else {
            pendingSlant = nil
            return
        }
        // The first slant, or one while none falls, is taken at once.
        if slant.y < 0 || !isVeiled {
            slant = SIMD3(target, target, time)
        } else if time - slant.z >= frontTime || time < slant.z {
            slant = SIMD3(slant.y, target, time)
        } else {
            pendingSlant = target
            return
        }
        pendingSlant = nil
        set(slantUniform, SIMD4(slant, 0))
    }

    private func updateHidden() {
        let isHidden = !(isVeiled || isFlashing)
        if node.isHidden != isHidden { node.isHidden = isHidden }
    }

    private func set(_ uniform: SKUniform, _ value: SIMD4<Float>) {
        if uniform.vectorFloat4Value != value { uniform.vectorFloat4Value = value }
    }

    private func set(_ uniform: SKUniform, _ value: SIMD3<Float>) {
        if uniform.vectorFloat3Value != value { uniform.vectorFloat3Value = value }
    }

    // MARK: - Shader

    /// u_precip: the rain, the snow, nothing, and how fine the rain is.
    /// u_slant: the slant before and after the last change, and when it
    /// changed. u_fog: the fog's colour and how thick it is. u_flash:
    /// `MeadowLightning`'s.
    private static func shaderSource(pixel: CGFloat) -> String {
        """
        #define PIXEL \(Double(pixel))
        #define PERIOD \(MeadowTheme.Tuning.period)
        #define W (6.2831853 / PERIOD)
        // A lane's pattern repeats every REPEAT segments of SEG art pixels; SEG
        // × REPEAT divides PERIOD, and every speed is a whole number of art
        // pixels a second, so the fall loops exactly when u_t wraps.
        #define RAIN_SEG 30.0
        #define RAIN_REPEAT 60.0
        #define SNOW_SEG 12.0
        #define SNOW_REPEAT 150.0
        #define SNOW_LANE 8.0
        #define FOG_LEVELS 4.0

        // Its low bits are coarse in single precision, so a hash can come out
        // exactly 0: odds are tested with `h < odds`, never `h <= odds`.
        float hash(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }

        #define FLASH vec3(0.86, 0.90, 1.0)

        // Helpers cannot see the uniforms, so they get what they need as arguments.

        // The slant of the drops in segment `seg` of a layer falling `speed`
        // art pixels a second: the new one (slants.y) for segments still
        // above the screen when it changed (at slants.z), else the old one.
        float slantOf(float seg, float speed, float segment, vec4 slants, float rows) {
            float front = floor((rows + floor(slants.z * speed)) / segment);
            return seg > front ? slants.y : slants.x;
        }

        // 1 where a streak of one layer of rain lies, 0 elsewhere. Lanes run
        // along the slant; along each, one streak of `len` pixels in a
        // segment, with odds `odds`, falling `speed` art pixels a second.
        float rainLayer(vec2 cell, float t, vec4 slants, float rows, float speed, float len, float odds, float salt) {
            float w = cell.y + floor(t * speed);
            float seg = floor(w / RAIN_SEG);
            float lane = cell.x + floor(cell.y * slantOf(seg, speed, RAIN_SEG, slants, rows) + 0.5);
            float h = hash(vec2(lane * 1.37 + salt, mod(seg, RAIN_REPEAT) + salt * 3.1));
            float at = w - seg * RAIN_SEG;
            float start = floor(fract(h * 157.0) * (RAIN_SEG - len));
            return (1.0 - step(odds, h)) * step(start, at) * step(at, start + len - 1.0);
        }

        // 1 where a flake of one layer of snow lies: one per lane and segment
        // at most, `size` pixels square, swaying across its lane.
        float snowLayer(vec2 cell, float t, vec4 slants, float rows, float speed, float size, float odds, float salt) {
            // Slanted by where its segment is, so a flake stays square.
            float fallen = floor(t * speed);
            float w = cell.y + fallen;
            float seg = floor(w / SNOW_SEG);
            float slant = slantOf(seg, speed, SNOW_SEG, slants, rows);
            float across = cell.x + floor((seg * SNOW_SEG - fallen) * slant + 0.5);
            float lane = floor(across / SNOW_LANE);
            float h = hash(vec2(lane * 1.31 + salt, mod(seg, SNOW_REPEAT) + salt * 2.3));
            float sway = floor(1.6 * sin(t * W * (500.0 + floor(fract(h * 71.0) * 300.0)) + h * 40.0) + 0.5);
            float x = across - lane * SNOW_LANE - 2.0 - floor(fract(h * 37.0) * (SNOW_LANE - 5.0)) - sway;
            float y = w - seg * SNOW_SEG - 1.0 - floor(fract(h * 113.0) * (SNOW_SEG - 3.0));
            return (1.0 - step(odds, h)) * step(0.0, x) * step(x, size - 1.0) * step(0.0, y) * step(y, size - 1.0);
        }

        // The fog's level at a cell, 0 to FOG_LEVELS - 1: thick on the ground, a
        // bank between the trees, a little everywhere. The levels' tops
        // billow, big rounded swells and small ones on them, and drift, by
        // whole art pixels.
        float fogLevel(vec2 cell, float rows, float t, float thick) {
            float v = (cell.y + 0.5) / rows;
            float billows = 0.05 * abs(sin(cell.x * 0.022 + t * W * 20.0))
                          + 0.022 * abs(sin(cell.x * 0.071 - t * W * 47.0))
                          + 0.01 * sin(cell.x * 0.013 + t * W * 7.0);
            float rolled = v - billows * (1.0 - 0.6 * v);
            float fog = thick * (0.82 * (1.0 - smoothstep(0.0, 0.45, rolled))
                                 + 0.22 * exp(-pow((rolled - 0.24) / 0.09, 2.0)) + 0.16);
            return floor(clamp(fog, 0.0, 1.0) * FOG_LEVELS * 0.999);
        }

        // A splash on the lawn: a drop's pixel and two thrown up beside it,
        // each lasting a tenth of a second.
        float splash(vec2 cell, float t, float odds, float ground) {
            float tick = floor(t * 10.0);
            float s = 0.0;
            for (int i = 0; i < 3; i++) {
                vec2 offset = i == 0 ? vec2(0.0) : vec2(i == 1 ? 1.0 : -1.0, -1.0);
                vec2 base = cell + offset;
                float h = hash(base * vec2(0.71, 1.93) + vec2(mod(tick, 977.0) * 0.137, mod(tick, 977.0) * 0.291));
                s = max(s, (1.0 - step(odds, h)) * step(base.y, ground - 1.0));
            }
            return s;
        }

        void main() {
            vec2 cell = floor(v_tex_coord * u_size / PIXEL);
            float rain = u_precip.x;
            float snow = u_precip.y;
            float fine = u_precip.w;

            // Fog: in FOG_LEVELS flat levels, a checker one art pixel high
            // where two meet.
            float level = fogLevel(cell, u_grid.y, u_t, u_fog.w);
            float above = fogLevel(cell + vec2(0.0, 1.0), u_grid.y, u_t, u_fog.w);
            float checker = mod(cell.x + cell.y, 2.0);
            float fogAlpha = (above != level ? mix(level, above, checker) : level) / (FOG_LEVELS - 1.0) * 0.92;

            // Rain: near streaks long and bright, far ones short and faint; a
            // drizzle's streaks are shorter, paler and many more.
            float lenScale = 1.0 - 0.45 * fine;
            float drops = 0.0;
            drops = max(drops, (0.30 + 0.2 * fine) * rainLayer(cell, u_t, u_slant, u_grid.y, 70.0, max(floor(4.0 * lenScale), 2.0),
                                                 rain * (0.10 + 0.4 * fine), 3.0));
            drops = max(drops, (0.42 + 0.2 * fine) * rainLayer(cell, u_t, u_slant, u_grid.y, 110.0, max(floor(6.0 * lenScale), 2.0),
                                                 rain * (0.07 + 0.3 * fine), 17.0));
            drops = max(drops, (0.58 + 0.1 * fine) * rainLayer(cell, u_t, u_slant, u_grid.y, 160.0, max(floor(9.0 * lenScale), 2.0),
                                                 rain * (0.05 + 0.1 * fine), 41.0));
            drops = max(drops, 0.6 * splash(cell, u_t, rain * 0.004 * (1.0 - 0.3 * fine), u_ground));

            // Snow: big near flakes, small far ones, slower the further.
            vec4 snowSlants = vec4(u_slant.xy * \(Double(Tuning.snowSlant)) - 0.1, u_slant.zw);
            float flakes = 0.0;
            flakes = max(flakes, 0.5 * snowLayer(cell, u_t, snowSlants * vec4(0.7, 0.7, 1.0, 1.0), u_grid.y, 9.0, 1.0, snow * 0.55, 5.0));
            flakes = max(flakes, 0.75 * snowLayer(cell, u_t, snowSlants * vec4(0.85, 0.85, 1.0, 1.0), u_grid.y, 14.0, 1.0, snow * 0.45, 23.0));
            flakes = max(flakes, 1.0 * snowLayer(cell, u_t, snowSlants, u_grid.y, 20.0, 2.0, snow * 0.3, 59.0));

            // Premultiplied: the drops and flakes over the fog.
            vec3 color = u_fog.rgb * fogAlpha;
            float alpha = fogAlpha;
            // A flash lights the drops.
            vec3 rainColor = mix(u_rain_color, FLASH, 0.6 * u_flash.x);
            color = rainColor * drops + color * (1.0 - drops);
            alpha = drops + alpha * (1.0 - drops);
            color = u_snow_color * flakes + color * (1.0 - flakes);
            alpha = flakes + alpha * (1.0 - flakes);
            // And lifts everything behind: added light, which brightens without veiling.
            color += FLASH * (0.07 * u_flash.y);
            gl_FragColor = vec4(color, alpha);
        }
        """
    }
}
