import Foundation

/// The Aurora theme's shader: the whole picture in one pass.
///
/// Above the waterline: a night sky (a gradient, a faint Milky Way,
/// twinkling stars), curtains of aurora waving over it, low hills and a
/// shore of firs in silhouette. Below it, the lake mirrors all that, its
/// reflection broken by small waves that crowd towards the far shore and
/// by the rings the mouse leaves.
///
/// Positions are in units of the screen's height, from its bottom-left,
/// y up.
enum AuroraSky {
    /// The waterline, in screen heights. Must match `WATER`.
    static let waterline: CGFloat = 0.30
    /// Ripple slots, `u_r0` … Must match the `RIPPLE` lines in `main`.
    static let rippleSlots = 6

    /// u_size: the screen, in points. u_t: seconds, wrapped every day.
    /// u_r0 … u_r5: the mouse's ripples, each its centre (xy, in screen
    /// heights), its age in seconds (z) and its strength (w, 0 for none).
    static let source = """
    #define WATER 0.30
        #define RIPPLE_SPEED 0.075
    #define RIPPLE_LIFE 4.0

    float hash1(float n) {
        n = fract(n * 0.1031);
        n *= n + 33.33;
        n *= n + n;
        return fract(n);
    }

    float hash2(vec2 p) {
        vec3 q = fract(vec3(p.xyx) * 0.1031);
        q += dot(q, q.yzx + 33.33);
        return fract((q.x + q.y) * q.z);
    }

    float noise1(float x) {
        float i = floor(x);
        float f = fract(x);
        return mix(hash1(i), hash1(i + 1.0), f * f * (3.0 - 2.0 * f));
    }

    float vnoise(vec2 p) {
        vec2 i = floor(p);
        vec2 f = fract(p);
        vec2 u = f * f * (3.0 - 2.0 * f);
        float a = hash2(i);
        float b = hash2(i + vec2(1.0, 0.0));
        float c = hash2(i + vec2(0.0, 1.0));
        float d = hash2(i + vec2(1.0, 1.0));
        return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
    }

    // One curtain of aurora: a wavy lower edge with light rising from it
    // in rays, green at the foot turning violet up high. k: which one, 0 the
    // lowest and faintest. A function called once per curtain, not a loop:
    // the loop cost about a millisecond more a curtain.
    vec3 curtain(float k, float strength, vec2 p, float t) {
        float x = p.x;
        // Where a curtain is out (about a third of the sky), skip it: it is
        // out over wide areas, so neighbouring pixels agree.
        float present = smoothstep(0.25, 0.7, noise1(x * 1.1 - t * 0.02 + k * 13.0));
        vec3 light = vec3(0.0);
        if (present > 0.0) {
            float base = 0.50 + k * 0.085
                + 0.14 * (noise1(x * 0.9 + t * 0.03 + k * 7.3) - 0.5)
                + 0.03 * sin(x * 5.0 + t * 0.15 + k * 2.1 + 2.0 * noise1(x * 2.0 - t * 0.05))
                + 0.01 * sin(x * 13.0 - t * 0.3 + k * 4.0);
            float tall = 0.08 + k * 0.05;
            float d = p.y - base;
            float up = max(d, 0.0);
            float below = exp(-max(-d, 0.0) / 0.012);
            float glow = exp(-up / tall) * below;
            float rim = exp(-up / (tall * 0.12)) * below * below;
            float lean = x + d * 0.12;
            float rays = 0.6 * noise1(lean * 70.0 + t * 0.6 + k * 31.0)
                + 0.4 * noise1(lean * 23.0 - t * 0.25 + k * 11.0);
            rays = 0.12 + 0.88 * rays * rays;
            vec3 green = vec3(0.20, 1.0, 0.58);
            vec3 violet = vec3(0.62, 0.30, 1.0);
            vec3 tone = mix(green, violet, smoothstep(tall * 0.3, tall * 1.6, d));
            tone = mix(tone, vec3(1.0, 0.35, 0.6), smoothstep(0.0, -0.012, d) * 0.7);
            light = tone * (glow + rim * 0.8) * rays * strength * present
                + mix(green, violet, 0.4) * exp(-abs(d) / 0.15) * present * 0.03;
        }
        return light;
    }

    // The aurora's light at p, its curtains breathing together.
    vec3 aurora(vec2 p, float t) {
        float breath = 0.6 + 0.4 * noise1(t * 0.015 + 3.0);
        vec3 light = curtain(0.0, 0.8, p, t) + curtain(1.0, 1.1, p, t) + curtain(2.0, 1.4, p, t);
        return 1.0 - exp(-light * breath * 0.9);
    }

    // Stars, one at most per cell of a grid, twinkling; and a faint band of
    // the Milky Way across the sky.
    vec3 stars(vec2 p, float t, float pix, float aspect) {
        vec2 g = p * 85.0;
        vec2 cell = floor(g);
        float h = hash2(cell);
        vec2 at = cell + 0.2 + 0.6 * fract(h * vec2(17.31, 31.77));
        float r = length(g - at) / 85.0;
        float size = mix(0.5, 1.4, h * h) * pix;
        float twinkle = 0.65 + 0.35 * sin(t * (0.8 + 2.5 * fract(h * 53.9)) + h * 40.0);
        float star = step(0.68, h) * exp(-r * r / (size * size)) * twinkle * (0.35 + 0.65 * h * h);
        float band = exp(-pow((p.y - 0.62 - 0.35 * (p.x / aspect - 0.5)) / 0.11, 2.0));
        float milky = 0.0;
        if (band > 0.02) { milky = band * (0.4 + 0.6 * vnoise(p * 7.0)) * vnoise(p * 2.5 + 4.0); }
        return vec3(0.85, 0.9, 1.0) * star + vec3(0.30, 0.35, 0.55) * milky * 0.10;
    }

    // How much of fir cc covers p. A function called once per fir, not a
    // loop, which costs more.
    float fir(float cc, vec2 p, float pix, float frame) {
        float cw = 0.011;
        float cx = (cc + 0.2 + 0.6 * hash1(cc * 1.7 + 0.3)) * cw;
        float clump = 0.45 + 0.9 * noise1(cc * 0.09 + 5.0);
        float tall = mix(0.035, 0.085, hash1(cc * 3.1 + 1.0)) * clump * frame;
        float u = (p.y - WATER + 0.002) / tall;
        float tier = fract(u * 6.0 + hash1(cc * 5.3));
        float wide = min(tall * 0.2 * (1.0 - u) * (0.55 + 0.45 * (1.0 - tier)), cw * 2.0);
        float side = clamp(0.5 - (abs(p.x - cx) - wide) / pix, 0.0, 1.0);
        return side * step(0.0, u) * clamp((1.0 - u) * tall / pix, 0.0, 1.0);
    }

    // How much of the hills and of the firs covers p.
    vec2 shore(vec2 p, float pix, float aspect) {
        float x = p.x;
        float hill = WATER + 0.03 + 0.05 * noise1(x * 2.2 + 3.0) + 0.02 * noise1(x * 6.1 + 9.0);
        float hills = clamp((hill - p.y) / pix + 0.5, 0.0, 1.0);
        float xn = x / aspect;
        float frame = 1.0 + 1.4 * (smoothstep(0.18, 0.0, xn) + smoothstep(0.82, 1.0, xn));
        // Above the tallest fir there can be (whole areas agree): nothing more.
        if (p.y > WATER + 0.12 * frame) { return vec2(hills, 0.0); }
        float cw = 0.011;
        float c = floor(x / cw);
        // A dark strip of undergrowth along the shore the firs stand on.
        float bank = WATER + 0.006 + 0.012 * noise1(x * 9.0 + 1.0);
        float firs = clamp((bank - p.y) / pix + 0.5, 0.0, 1.0);
        firs = max(firs, max(fir(c - 2.0, p, pix, frame), fir(c - 1.0, p, pix, frame)));
        firs = max(firs, max(fir(c, p, pix, frame), fir(c + 1.0, p, pix, frame)));
        firs = max(firs, fir(c + 2.0, p, pix, frame));
        return vec2(hills, firs);
    }

    // Everything above the water at p.
    vec3 scene(vec2 p, float t, float pix, float aspect) {
        float above = smoothstep(WATER, 1.0, p.y);
        vec3 sky = mix(vec3(0.035, 0.075, 0.105), vec3(0.008, 0.016, 0.045), sqrt(above));
        vec3 light = aurora(p, t);
        vec3 col = sky + stars(p, t, pix, aspect) * (1.0 - light.g * 0.6) + light;
        vec2 cover = shore(p, pix, aspect);
        vec3 hills = vec3(0.025, 0.045, 0.07) + light * 0.06;
        col = mix(col, hills, cover.x);
        return mix(col, vec3(0.008, 0.014, 0.022), cover.y);
    }

    void main() {
        vec2 p = v_tex_coord * u_size / u_size.y;
        float aspect = u_size.x / u_size.y;
        float pix = fwidth(p.y);
        float t = u_t;
        vec2 at = p;
        float fresnel = 1.0;
        vec3 shine = vec3(0.0);
        if (p.y < WATER) {
            // The lake: the scene mirrored about the waterline, broken by
            // waves crowding towards the far shore and by the mouse's rings.
            float deep = WATER - p.y;
            float glint = 0.0;
            vec2 push = vec2(0.0);
            #define RIPPLE(r) if (r.w > 0.0) { \\
                vec2 v = (p - r.xy) * vec2(1.0, 3.2); \\
                float dist = length(v); \\
                float off = dist - r.z * RIPPLE_SPEED; \\
                float wave = sin(off * 140.0) * exp(-off * off / 0.0006) \\
                    * r.w * (1.0 - r.z / RIPPLE_LIFE) * step(0.0001, dist); \\
                push += v / max(dist, 0.0001) * wave; \\
                glint += wave; \\
            }
            RIPPLE(u_r0)
            RIPPLE(u_r1)
            RIPPLE(u_r2)
            RIPPLE(u_r3)
            RIPPLE(u_r4)
            RIPPLE(u_r5)
            float far = 1.0 / (deep + 0.03);
            float swell = vnoise(vec2(p.x * 5.0 + t * 0.05, far * 1.6 + t * 0.35)) - 0.5;
            at = vec2(p.x + swell * 0.006 * (0.2 + deep * 5.0) + push.x * 0.006,
                          WATER + deep + swell * 0.004 * deep + push.y * 0.004);
            fresnel = mix(0.82, 0.42, smoothstep(0.0, WATER, deep));
            shine = vec3(0.006, 0.012, 0.02) + vec3(0.25, 0.4, 0.45) * max(glint, 0.0) * 0.12;
        }
        vec3 col = scene(at, t, pix, aspect) * fresnel + shine;
        gl_FragColor = vec4(col, 1.0);
    }
    """
}
