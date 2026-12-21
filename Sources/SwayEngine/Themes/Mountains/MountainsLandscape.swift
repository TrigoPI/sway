import Foundation
import SpriteKit

/// The Mountains theme's landscape: its ridges' profiles, worked out once,
/// and the shader that draws everything from them in one pass.
///
/// Ridges stand one behind the other, from the far ones near the horizon
/// (sharp peaks, faded towards the sky's colour) to rolling hills in front
/// (large, rounded, deep). A pixel takes the colour of the nearest ridge
/// above it. Inside a ridge, bands follow its crest down (strata), the side
/// facing the sun is lighter, and mist gathers at its foot. Sheets of mist
/// lie in the valleys in front of farther ridges; the sky behind has a
/// gradient, streaks and the sun.
///
/// Heights are in units of the screen's height, from its bottom, y up.
enum MountainsLandscape {
    /// How many ridges, far to near. Must match `RIDGES` in the shader.
    static let ridges = 9
    /// How far past each side of the screen the profiles reach, in points,
    /// so the parallax never runs off them. Must match `MARGIN`.
    static let margin: CGFloat = 80

    // MARK: - Profiles

    /// Each ridge's crest across the screen, one texel a point, one row a
    /// ridge (the farthest first): its height in 16 bits (r high, g low,
    /// over `heightRange`) and its slope (b, over ±`slopeRange`). Alpha
    /// stays opaque: SpriteKit takes the data as premultiplied, and would
    /// scale the rest by it.
    static func profiles(size: CGSize) -> SKTexture {
        let columns = Int((size.width + 2 * margin).rounded(.up))
        var bytes = [UInt8](repeating: 0, count: columns * ridges * 4)
        let height = Double(size.height)
        let span = heightRange.upperBound - heightRange.lowerBound
        for ridge in 0..<ridges {
            for column in 0..<columns {
                let x = (Double(column) + 0.5 - Double(margin)) / height
                let h = crest(ridge, x)
                let e = 0.5 / height
                let slope = (crest(ridge, x + e) - crest(ridge, x - e)) / (2 * e)
                let v = min(max((h - heightRange.lowerBound) / span, 0), 1) * 255
                let high = min(v.rounded(.down), 255)
                let i = (ridge * columns + column) * 4
                bytes[i] = UInt8(high)
                bytes[i + 1] = UInt8(min(((v - high) * 255).rounded(), 255))
                bytes[i + 2] = byte(slope / slopeRange * 0.5 + 0.5)
                bytes[i + 3] = 255
            }
        }
        let texture = SKTexture(data: Data(bytes), size: CGSize(width: columns, height: ridges))
        texture.filteringMode = .nearest
        return texture
    }

    /// The heights and slopes the profiles can hold. Must match `LOW`,
    /// `SPAN` and `SLOPES`.
    static let heightRange = -0.3...1.2
    static let slopeRange = 3.0

    private static func byte(_ unit: Double) -> UInt8 {
        UInt8((min(max(unit, 0), 1) * 255).rounded())
    }

    /// Where ridge k stands: 0 the farthest, 1 the nearest.
    static func depth(_ ridge: Int) -> Double { Double(ridge) / Double(ridges - 1) }

    /// The foot of ridge k, in screen heights. Must match `footOf`.
    static func foot(_ ridge: Int) -> Double {
        let d = depth(ridge)
        return mix(0.40, 0.02, d * (1.15 - 0.15 * d))
    }

    /// Ridge k's crest at x (in screen heights): far ridges are rows of
    /// peaks with straight sides rising and falling with a broader massif;
    /// near ones are rolling hills.
    static func crest(_ ridge: Int, _ x: Double) -> Double {
        let d = depth(ridge)
        let seed = Double(ridge) * 17.31 + 3.7
        let fx = x * mix(2.2, 1.0, d) + seed
        let detail = 0.06 * gnoise(fx * 3.7 + 5.1) + 0.025 * gnoise(fx * 8.3 + 9.7)
        let massif = 0.75 + 1.0 * gnoise(fx * 0.4 + 2.3)
        let peaks = massif * cones(fx, seed: seed) + detail
        let hills = 0.5 + 1.2 * gnoise(fx) + 0.5 * gnoise(fx * 0.45 + 2.3) + detail * 0.5
        let shape = mix(peaks, hills, smoothstep(0.45, 0.95, d))
        let height = mix(0.24, 0.30, d * d) * (0.85 + 0.3 * hash(seed))
        return foot(ridge) + height * shape
    }

    /// A row of peaks: one cone a cell, at a random place, height and
    /// steepness, its tip slightly rounded, joined to its neighbours by a
    /// soft maximum that rounds the valleys.
    static func cones(_ x: Double, seed: Double) -> Double {
        let cell = x.rounded(.down)
        var h = -4.0
        for j in -1...1 {
            let c = cell + Double(j)
            let at = c + 0.15 + 0.7 * hash(c * 1.7 + seed)
            let top = 0.3 + 0.7 * hash(c * 3.1 + seed + 1)
            let steep = 1.1 + 0.9 * hash(c * 5.3 + seed + 2)
            let v = top - ((x - at) * (x - at) + 0.0012).squareRoot() * steep
            let k = 0.12
            let m = max(k - abs(h - v), 0) / k
            h = max(h, v) + m * m * k * 0.25
        }
        return h
    }

    static func hash(_ n: Double) -> Double {
        let v = sin(n * 127.1 + 311.7) * 43758.5453
        return v - v.rounded(.down)
    }

    /// Gradient noise in 1D, about -0.5 … 0.5, smooth to the second derivative.
    static func gnoise(_ x: Double) -> Double {
        let i = x.rounded(.down)
        let f = x - i
        let u = f * f * f * (f * (f * 6 - 15) + 10)
        let g0 = hash(i) * 2 - 1
        let g1 = hash(i + 1) * 2 - 1
        return mix(g0 * f, g1 * (f - 1), u)
    }

    private static func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

    // MARK: - Shader

    /// u_texture: the profiles. u_size: the screen, in points. u_t: the
    /// scene's slow time. u_look: the parallax, in points, for the nearest
    /// ridge. u_top, u_horizon: the sky at the top and at the horizon.
    /// u_glow: the light around the sun (rgb, w its strength). u_far,
    /// u_mid, u_near: the farthest, middle and nearest ridges. u_mist: the
    /// mist. u_lit: how much the side facing the light lightens. u_sun:
    /// where the sun or the moon is (xy, in screen heights), its radius (z)
    /// and how much of it shows (w). u_moon: 1 for the moon (x), its phase
    /// as the cosine of its angle (y) and which side is lit (z). u_orb: its
    /// colour. u_stars: how many stars show, 0 … 1.
    static let source = """
    #define RIDGES 9
    #define MARGIN 80.0
    #define LOW -0.3
    #define SPAN 1.5
    #define SLOPES 3.0

    float hash1(float n) {
        return fract(sin(n * 127.1 + 311.7) * 43758.5453);
    }
    // Gradient noise in 1D, about -0.5 … 0.5.
    float gnoise1(float x) {
        float i = floor(x);
        float f = x - i;
        float u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
        return mix((hash1(i) * 2.0 - 1.0) * f, (hash1(i + 1.0) * 2.0 - 1.0) * (f - 1.0), u);
    }

    float hash2(vec2 p) {
        vec3 q = fract(vec3(p.xyx) * 0.1031);
        q += dot(q, q.yzx + 33.33);
        return fract((q.x + q.y) * q.z);
    }

    // Value noise in 2D, 0 … 1.
    float vnoise(vec2 p) {
        vec2 i = floor(p);
        vec2 f = p - i;
        vec2 u = f * f * (3.0 - 2.0 * f);
        return mix(mix(hash2(i), hash2(i + vec2(1.0, 0.0)), u.x),
                   mix(hash2(i + vec2(0.0, 1.0)), hash2(i + vec2(1.0, 1.0)), u.x), u.y);
    }

    float depthOf(float k) {
        return k / float(RIDGES - 1);
    }
    // Ridge k's foot: lower the nearer, closer together far away. A
    // polynomial, not a power: it is worked out for every sheet of mist.
    float footOf(float k) {
        float d = depthOf(k);
        return mix(0.40, 0.02, d * (1.15 - 0.15 * d));
    }
    // How far a ridge moves with the parallax, from 0 (the horizon) to 1.
    float parallaxOf(float k) {
        float d = depthOf(k);
        return d * d;
    }

    // Where to read ridge k's profile at x points from the screen's left
    // edge: the centres of the two texels around it (xy, zw).
    vec4 profileAt(float k, float x, vec2 texels) {
        float i = floor(x + MARGIN - 0.5);
        float v = (k + 0.5) / texels.y;
        return vec4((i + 0.5) / texels.x, v, (i + 1.5) / texels.x, v);
    }
    float heightOf(vec4 texel) {
        return LOW + SPAN * (texel.r * 255.0 + texel.g) / 255.0;
    }

    // The mist lying in front of ridge k, over what is behind it: a sheet
    // above its foot, thinning upwards, in puffs. The puffs come from two
    // noises read once a pixel (puffs), drifting opposite ways, and its top
    // from two waves running along the screen (waves), each sheet mixing
    // them its own way: its own noise would cost twice the GPU.
    float mistIn(float k, vec2 p, vec2 puffs, vec2 waves, float t) {
        float d = depthOf(k);
        float base = footOf(k);
        // Each sheet breathes, rising and sinking out of step, and waves
        // roll along its top.
        float top = base + mix(0.10, 0.16, d) + 0.014 * sin(t * 7.0 + k * 1.7)
                  + mix(0.012, 0.022, d) * mix(waves.x, waves.y, fract(k * 0.37));
        // Linear ramps, squared: smoothsteps here cost a tenth of the frame.
        float sheet = clamp((top - p.y) / 0.07, 0.0, 1.0) * clamp((p.y - base + 0.02) / 0.07, 0.0, 1.0);
        sheet *= sheet;
        float puff = mix(puffs.x, puffs.y, fract(k * 0.618));
        return sheet * (0.08 + 0.92 * smoothstep(0.3, 0.75, puff)) * mix(1.0, 0.45, d * d);
    }

    // Stars: one cell in a few holds one, twinkling, fading towards the
    // horizon.
    float starsAt(vec2 p, float t) {
        vec2 grid = p * 160.0;
        vec2 cell = floor(grid);
        float h = hash2(cell);
        float star = 0.0;
        if (h > 0.975) {
            vec2 at = vec2(hash2(cell + 7.1), hash2(cell + 3.3)) * 0.6 + 0.2;
            float size = 0.06 + 0.08 * hash2(cell + 1.9);
            float twinkle = 0.65 + 0.35 * sin(t * 60.0 + h * 400.0);
            star = smoothstep(size, size * 0.3, length(grid - cell - at)) * twinkle;
        }
        return star * smoothstep(0.45, 0.7, p.y);
    }

    // The sky (SpriteKit hands uniforms to main only, so they come as
    // arguments, named after them).
    vec3 sky(vec2 p, float t, float pix, vec3 top, vec3 horizon, vec4 glowColor, vec4 sun, vec4 moon, vec3 orb, float stars) {
        float y = p.y;
        vec3 c = mix(horizon, top, smoothstep(0.38, 1.0, y));
        // Long thin streaks of cloud, drifting slowly.
        if (y > 0.42) {
            float streak = vnoise(vec2(p.x * 1.4 - t * 0.25, y * 22.0))
                         * vnoise(vec2(p.x * 0.5 + t * 0.1, y * 7.0 + 3.0));
            // Lighter than the sky around them, by a share of it: faint at night.
            c += (c * 0.55 + glowColor.rgb * glowColor.w * 0.3) * smoothstep(0.25, 0.75, streak) * 0.22 * smoothstep(0.42, 0.62, y);
        }
        // The light around the sun, wider along the horizon.
        vec2 toSun = p - sun.xy;
        float glow = exp(-length(toSun * vec2(0.55, 1.6)) * 3.2);
        c += glowColor.rgb * glowColor.w * glow;
        if (stars > 0.0) {
            c += vec3(0.9, 0.92, 1.0) * starsAt(p, t) * stars * (1.0 - glow);
        }
        // The sun or the moon: a disc with an edge a pixel wide. The sun
        // burns white at its heart, its colour at its rim; the moon shows
        // its phase, its dark part faint.
        float edge = max(pix, 0.0008);
        float r = length(toSun);
        float disc = smoothstep(sun.z + edge, sun.z - edge, r);
        vec3 face = mix(vec3(1.0, 0.99, 0.95), orb * vec3(1.0, 0.94, 0.76), smoothstep(0.15, 1.0, r / sun.z));
        if (moon.x > 0.5) {
            vec2 q = toSun / sun.z;
            float across = sqrt(max(1.0 - q.y * q.y, 0.0));
            float lit = smoothstep(-0.06, 0.06, q.x * moon.z - moon.y * across);
            face = mix(c + orb * 0.06, orb, lit);
        }
        c = mix(c, face, disc * sun.w);
        return c;
    }

    // A ridge's colour at a pixel `below` its crest: three colours with
    // depth, the side facing the sun lighter, strata following the crest,
    // mist at its foot and the haze of distance.
    vec3 ridge(float k, float below, float across, float slope, vec2 p, float pix,
               vec4 sun, vec3 far, vec3 mid, vec3 near, float lit, vec3 mist, vec3 horizon) {
        float d = depthOf(k);
        // The side facing the sun is lighter, the other darker: the
        // crest's slope here, carried a little way down the face.
        float facing = clamp(slope * clamp((sun.x - p.x) * 3.0, -1.0, 1.0) * 0.9, -1.0, 1.0);
        vec3 col = d < 0.5 ? mix(far, mid, d * 2.0) : mix(mid, near, d * 2.0 - 1.0);
        col *= 1.0 + lit * facing * exp(-below * 14.0);
        // Bands following the crest down: each a little lighter at its
        // foot, with a crisp line at its top a pixel wide.
        float width = mix(0.022, 0.05, d);
        float band = below / width + 0.6 * gnoise1(across * 9.0 + k * 4.0);
        float f = fract(band);
        float line = pix / width;
        float stripe = f * smoothstep(0.0, line * 1.5, f) * smoothstep(1.0, 1.0 - line * 1.5, f);
        col *= 0.96 + 0.08 * stripe * exp(-below * 3.0);
        // Mist at its foot, and the haze of distance.
        float base = footOf(k);
        col = mix(col, mist, smoothstep(base + 0.12, base - 0.03, p.y) * mix(0.55, 0.25, d));
        return mix(col, horizon, (1.0 - d) * 0.35);
    }

    // A ridge's colour right on its crest, for the pixels its edge only
    // partly covers: as `ridge` there, without the strata a pixel would
    // not show.
    vec3 crestTone(float k, float slope, vec2 p, vec4 sun, vec3 far, vec3 mid, vec3 near,
                   float lit, vec3 mist, vec3 horizon) {
        float d = depthOf(k);
        float facing = clamp(slope * clamp((sun.x - p.x) * 3.0, -1.0, 1.0) * 0.9, -1.0, 1.0);
        vec3 col = d < 0.5 ? mix(far, mid, d * 2.0) : mix(mid, near, d * 2.0 - 1.0);
        col *= 1.0 + lit * facing;
        float base = footOf(k);
        col = mix(col, mist, smoothstep(base + 0.12, base - 0.03, p.y) * mix(0.55, 0.25, d));
        return mix(col, horizon, (1.0 - d) * 0.35);
    }

    void main() {
        vec2 points = v_tex_coord * u_size;
        vec2 p = points / u_size.y;
        float t = u_t;
        // A device pixel, in unit height: the width of every edge.
        float pix = fwidth(p.y);
        vec2 texels = vec2(floor(u_size.x + 2.0 * MARGIN + 0.999), float(RIDGES));

        // The nearest ridge whose crest is under this pixel, and the
        // nearest one whose crest passes just under it: its edge covers
        // part of the pixel.
        float owner = -1.0;
        float below = 0.0;
        float across = 0.0;
        float slope = 0.0;
        float edge = -1.0;
        float edgeGap = 0.0;
        float edgeSlope = 0.0;
        for (int i = RIDGES - 1; i >= 0; i--) {
            float k = float(i);
            if (owner < 0.0) {
                float shift = parallaxOf(k);
                float x = points.x + u_look.x * shift;
                vec4 at = profileAt(k, x, texels);
                vec4 a = texture2D(u_texture, at.xy);
                vec4 b = texture2D(u_texture, at.zw);
                float f = fract(x + MARGIN - 0.5);
                float h = mix(heightOf(a), heightOf(b), f) + u_look.y * shift / u_size.y;
                float s = mix(a.b, b.b, f);
                if (p.y < h) {
                    owner = k;
                    below = h - p.y;
                    across = x / u_size.y;
                    slope = s;
                }
                // The nearest crest passing within 3.2 pixels under it
                // (a pixel across the edge at the steepest slope it holds). Selects,
                // not a branch: one here costs a millisecond a frame.
                bool close = edge < 0.0 && p.y >= h && p.y < h + pix * 3.2;
                edge = close ? k : edge;
                edgeGap = close ? p.y - h : edgeGap;
                edgeSlope = close ? s : edgeSlope;
            }
        }

        slope = (slope * 2.0 - 1.0) * SLOPES;
        edgeSlope = (edgeSlope * 2.0 - 1.0) * SLOPES;
        vec3 col;
        if (owner < 0.0) {
            col = sky(p, t, pix, u_top, u_horizon, u_glow, u_sun, u_moon, u_orb, u_stars);
        } else {
            col = ridge(owner, below, across, slope, p, pix,
                        u_sun, u_far, u_mid, u_near, u_lit, u_mist, u_horizon);
        }
        // How much that crest covers the pixel: all of it on the crest,
        // fading to none a pixel out across the edge. Pixels inside a
        // crest are all its own, so the ramp lies outside it.
        float cover = edge < 0.0 ? 0.0 : 1.0 - edgeGap * inversesqrt(1.0 + edgeSlope * edgeSlope) / pix;
        if (cover > 0.0) {
            col = mix(col, crestTone(edge, edgeSlope, p, u_sun, u_far, u_mid, u_near,
                                     u_lit, u_mist, u_horizon), cover);
        }

        // Mist in front of farther ridges: the sheets of every nearer ridge,
        // whose crest this pixel is above.
        // The puffs drift about 12 points a second, one noise each way, and
        // rise a little, so the mist churns rather than slides.
        vec2 puffs = vec2(0.5);
        vec2 waves = vec2(0.0);
        if (p.y < footOf(owner + 1.0) + 0.2) {
            puffs = vec2(vnoise(vec2(p.x * 3.0 + t * 2.0, p.y * 9.0 - t * 1.2)),
                         vnoise(vec2(p.x * 5.0 - t * 3.0 + 7.0, p.y * 16.0 + 3.0 - t * 1.5)));
            waves = vec2(sin(p.x * 4.0 + t * 5.0), sin(p.x * 9.0 - t * 7.0 + 1.3));
        }
        // Over the same colour, the sheets add up to one mix: what each
        // lets through, multiplied. None reaches above the highest sheet.
        if (p.y < footOf(0.0) + 0.2) {
            float through = 1.0;
            for (int i = 0; i < RIDGES; i++) {
                float k = float(i);
                if (k > owner) {
                    through *= 1.0 - mistIn(k, p, puffs, waves, t) * 0.85;
                }
            }
            col = mix(u_mist, col, through);
        }

        // The sun's glare: a bright corona close around the disc, a wide
        // soft bloom, and faint rays turning slowly. A ridge in front of
        // the sun hides it, all but a glow spilling over its crest. None
        // at night.
        if (u_moon.x < 0.5 && u_sun.w > 0.0) {
            vec2 toSun = p - u_sun.xy;
            float r = length(toSun);
            // Skipped where it would not show: far from the sun, and down a
            // ridge's face past the glow on its crest.
            if (r < 0.6 && (owner < 0.0 || below < 0.08)) {
                float past = max(r - u_sun.z, 0.0);
                float corona = exp(-r * 5.0) * 0.12;
                if (past < u_sun.z * 7.0) {
                    float angle = atan(toSun.y, toSun.x);
                    float rays = 0.75 + 0.25 * sin(angle * 9.0 + u_t * 0.6) * sin(angle * 5.0 - u_t * 0.4);
                    corona += exp(-past / (u_sun.z * 0.4)) * 0.55
                            + exp(-past / (u_sun.z * 2.2)) * 0.3 * rays;
                }
                if (owner >= 0.0) {
                    corona *= 0.35 * exp(-below * 60.0);
                }
                vec3 warm = u_orb * vec3(1.0, 0.86, 0.62);
                // Screened over, so it brightens without burning to white.
                col = 1.0 - (1.0 - col) * (1.0 - clamp(warm * corona * u_sun.w, 0.0, 1.0));
            }
        }

        gl_FragColor = vec4(col, 1.0);
    }
    """
}
