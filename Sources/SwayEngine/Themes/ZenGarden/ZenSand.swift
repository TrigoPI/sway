/// The zen garden's fragment shader: raked sand seen from above, lit from
/// the top left so its furrows read in relief, rings raked around the
/// stones, the stones in their beds of moss, and the shade of leaves
/// drifting over a corner, and the stream's clear water over its bed.
///
/// The sprite's texture is the stones' field (`ZenStones.field`): the
/// distance to the nearest stone and the direction away from it.
/// Uniforms: `u_size` (points), `u_t` (seconds, wrapping every day),
/// `u_water` (the distance to the water's edge and the way it flows), and
/// the mouse's groove (`ZenRake`): `u_rake`, its size in points
/// (`u_rake_extent`) and one texel (`u_rake_texel`, in texture coordinates).
/// Functions get no uniforms (SpriteKit's translation only lets `main` see
/// them): pass them as arguments.
enum ZenSand {
    /// The furrows' spacing, in points.
    static let spacing = 14.0
    /// Rings raked around the stones before the straight lines take over.
    static let rings = 4.0
    /// The moss's width around a stone, in points.
    static let moss = 13.0

    static let source = """
    #define S \(spacing)
    #define MOSS \(moss)
    #define ZONE (MOSS + \(rings) * S)
    #define LOW \(Double(ZenStones.range.lowerBound))
    #define HIGH \(Double(ZenStones.range.upperBound))
    #define WATER_LOW \(Double(ZenStones.waterRange.lowerBound))
    #define WATER_HIGH \(Double(ZenStones.waterRange.upperBound))
    // The stream's speed, in points per second, and the seconds its
    // ripples are carried before they start over.
    #define FLOW \(Double(ZenStream.Tuning.speed))
    #define CARRY 3.0
    #define TAU 6.2831853
    // The furrows' depth against their spacing, for the light.
    #define DEPTH 0.14
    #define RAKE_WIDTH \(ZenRake.Tuning.halfWidth)
    #define RAKE_FLOOR \(ZenRake.floor)
    // Furrows from the groove's edge to its middle: 2.5 puts a groove in the middle.
    #define TINES 2.5

    float hash1(vec2 p) {
        vec3 q = fract(vec3(p.xyx) * 0.1031);
        q += dot(q, q.yzx + 33.33);
        return fract((q.x + q.y) * q.z);
    }

    float noise1(vec2 p) {
        vec2 i = floor(p);
        vec2 f = fract(p);
        vec2 u = f * f * (3.0 - 2.0 * f);
        float a = hash1(i);
        float b = hash1(i + vec2(1.0, 0.0));
        float c = hash1(i + vec2(0.0, 1.0));
        float d = hash1(i + vec2(1.0, 1.0));
        return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
    }

    // A furrow's height (0 in the groove, 1 on the crest) and its slope
    // against the phase, raked with a rounded crest and a narrower groove.
    vec2 furrow(float phase) {
        float c = cos(TAU * phase);
        float s = sin(TAU * phase);
        float h = 0.5 + 0.5 * c;
        return vec2(sqrt(h), -0.5 * TAU * s * 0.5 / max(sqrt(h), 0.15));
    }

    // Smooth noise in -1…1 and its slopes in x and y.
    vec3 noiseSlope(vec2 p) {
        vec2 i = floor(p);
        vec2 f = fract(p);
        vec2 u = f * f * (3.0 - 2.0 * f);
        vec2 du = 6.0 * f * (1.0 - f);
        float a = hash1(i);
        float b = hash1(i + vec2(1.0, 0.0));
        float c = hash1(i + vec2(0.0, 1.0));
        float d = hash1(i + vec2(1.0, 1.0));
        float k = a - b - c + d;
        float v = a + (b - a) * u.x + (c - a) * u.y + k * u.x * u.y;
        vec2 g = du * vec2(b - a + k * u.y, c - a + k * u.x);
        return vec3(v * 2.0 - 1.0, g * 2.0);
    }

    // One scale of a raked line's wander: amp points over cells of `cell` points.
    vec3 sweep(vec2 p, float amp, vec2 cell, vec2 at) {
        vec3 n = noiseSlope(p / cell + at);
        return amp * vec3(n.x, n.yz / cell);
    }

    // How far a line wanders up or down, in points, and its slopes: long
    // sweeps, shorter bends and a hand's tremor, never twice the same; it
    // varies with y too, so lines come closer and part a little.
    vec3 wander(vec2 p) {
        return sweep(p, 16.0, vec2(460.0, 320.0), vec2(3.1, 7.7))
            + sweep(p, 5.0, vec2(150.0, 120.0), vec2(-4.3, 1.9))
            + sweep(p, 1.2, vec2(48.0, 60.0), vec2(9.2, -2.6));
    }

    // How a surface tilted by `slope` (height per point) catches the light
    // from the top left: 1 when flat.
    float light(vec2 slope) {
        vec3 n = normalize(vec3(-slope, 1.0));
        vec3 l = normalize(vec3(-0.55, 0.62, 0.56));
        return dot(n, l) / l.z;
    }

    // The sand: furrows lit, a fine grain, darker in the grooves.
    vec3 sand(float h, vec2 slope, vec2 p) {
        // The sand's own relief, lit like the furrows: coarse grains and
        // small clumps.
        vec3 grains = noiseSlope(p / 2.2);
        vec3 clumps = noiseSlope(p / 7.0 + 13.0);
        slope += grains.yz * (0.09 / 2.2) + clumps.yz * (0.16 / 7.0);
        // A grain a device pixel, some paler or darker, a few rusty.
        vec2 cell = floor(p * 2.0);
        float grain = hash1(cell) - 0.5;
        float kind = hash1(cell + 71.3);
        float mottle = noise1(p / 90.0) - 0.5;
        float patches = noise1(p / 22.0 + 4.0) - 0.5;
        vec3 base = vec3(0.76, 0.72, 0.65) * (1.0 + mottle * 0.08 + patches * 0.06 + grain * 0.16);
        base = mix(base, vec3(0.40, 0.37, 0.33), step(0.965, kind) * 0.55);
        base = mix(base, vec3(0.62, 0.49, 0.38), step(0.94, kind) * step(kind, 0.965) * 0.45);
        base = mix(base, vec3(0.94, 0.92, 0.87), step(kind, 0.035) * 0.6);
        float lit = clamp(light(slope), 0.5, 1.4);
        vec3 col = base * mix(0.91, 1.0, h) * lit;
        // The shaded sides lean cool, the lit ones warm.
        col *= mix(vec3(0.94, 0.97, 1.04), vec3(1.03, 1.0, 0.96), smoothstep(0.85, 1.15, lit));
        return col;
    }

    // A stone: granite, rounded, lit from the top left, with lichen.
    vec3 stone(float d, vec2 away, vec2 p) {
        float inside = max(-d, 0.0);
        // A dome: its height falls away towards the edge.
        vec2 slope = -away * 1.4 * exp(-inside / 12.0);
        float lit = clamp(light(slope), 0.45, 1.45);
        // Darker where it meets the moss.
        lit *= mix(0.7, 1.0, smoothstep(0.0, 6.0, inside));
        float n = noise1(p / 16.0) * 0.6 + noise1(p / 5.0) * 0.4;
        float speck = noise1(p * 0.8) * 0.75 + noise1(p * 1.9 + 3.1) * 0.25;
        vec3 granite = vec3(0.52, 0.51, 0.49) * (0.8 + 0.35 * n);
        granite = mix(granite, vec3(0.80, 0.79, 0.76), smoothstep(0.78, 0.86, speck) * 0.5);
        granite = mix(granite, vec3(0.20, 0.20, 0.21), (1.0 - smoothstep(0.14, 0.22, speck)) * 0.45);
        float lichen = smoothstep(0.6, 0.8, noise1(p / 11.0 + 7.0) * 0.8 + noise1(p / 3.0) * 0.2);
        granite = mix(granite, vec3(0.62, 0.64, 0.50), lichen * 0.4);
        return granite * lit;
    }

    // Short grass: around the stones, and in a patch under each icon.
    vec3 moss(vec2 p) {
        float n = noise1(p / 6.0) * 0.6 + noise1(p / 2.2) * 0.4;
        float tuft = hash1(floor(p * 2.0));
        // Blades: noise drawn out along y, bent a little by clumps.
        float bend = (noise1(p / 12.0 + 5.0) - 0.5) * 9.0;
        float blade = noise1(vec2((p.x + bend) * 0.95, p.y * 0.24) + 40.0);
        float fine = noise1(vec2((p.x - bend) * 1.6, p.y * 0.4) + 90.0);
        float up = smoothstep(0.2, 0.85, blade * 0.6 + fine * 0.4);
        vec3 col = mix(vec3(0.20, 0.32, 0.10), vec3(0.54, 0.67, 0.29), n * 0.45 + up * 0.55);
        return col * (0.92 + 0.12 * tuft);
    }

    // Two scales of ripples carried `by` points along the flow: a height
    // and its slopes.
    vec3 ripples(vec2 p, vec2 flow, float by, vec2 at) {
        vec2 q = p - flow * by;
        vec3 wide = noiseSlope(q / 13.0 + at);
        vec3 fine = noiseSlope(q / 5.5 - at);
        return vec3(wide.x * 0.6 + fine.x * 0.4, wide.yz * 0.55 + fine.yz * 0.45);
    }

    // The stream's bed: pale sand, scattered with pebbles, each within its
    // own cell so one look finds it.
    vec3 bed(vec2 p) {
        vec3 col = vec3(0.90, 0.84, 0.68) * (0.86 + 0.24 * noise1(p / 6.0));
        vec2 cell = floor(p / 8.0);
        vec2 at = fract(p / 8.0) - 0.5 - 0.3 * (vec2(hash1(cell + 3.7), hash1(cell - 8.3)) - 0.5);
        float kind = hash1(cell + 21.9);
        float r = 0.15 + 0.18 * hash1(cell + 5.1);
        float cover = smoothstep(r, r - 0.09, length(at * vec2(1.0, 1.25))) * step(0.42, kind);
        vec3 pebble = mix(vec3(0.52, 0.50, 0.46), vec3(0.96, 0.94, 0.88), smoothstep(0.55, 0.75, kind));
        pebble = mix(pebble, vec3(0.88, 0.52, 0.40), step(0.90, kind));
        pebble *= 1.0 + dot(at, vec2(-0.8, 0.9));
        return mix(col, pebble, cover * 0.85);
    }

    // The stream: `depth` points in from its edge.
    vec3 stream(float depth, vec2 flow, vec2 p, float t) {
        // Ripples drift with the flow; two takes a half turn apart, each
        // faded out as it starts over, hide the seam.
        float a = fract(t / CARRY);
        float b = fract(t / CARRY + 0.5);
        vec3 one = ripples(p, flow, (a - 0.5) * CARRY * FLOW, vec2(3.7, 8.1) + floor(t / CARRY) * 1.37);
        vec3 two = ripples(p, flow, (b - 0.5) * CARRY * FLOW, vec2(-6.2, 2.4) + floor(t / CARRY + 0.5) * 1.91);
        float w = abs(1.0 - 2.0 * a);
        // Two unlike takes average out: keep their strength, or it pulses.
        vec3 r = mix(one, two, w) / sqrt(w * w + (1.0 - w) * (1.0 - w));
        // Clear water: the bed shows through to the middle, bent by the
        // ripples, the light's net dancing over it.
        vec2 seen = p + r.yz * 2.4;
        vec3 col = bed(seen);
        float net = noise1(seen / 9.0 + vec2(t * 0.22, t * 0.13)) - noise1(seen / 7.5 - vec2(t * 0.17, t * 0.21));
        net = max(1.0 - abs(net) * 5.5, 0.0);
        col += vec3(0.32, 0.31, 0.25) * net * net * smoothstep(1.0, 9.0, depth);
        // It turns from pale aqua to turquoise as it deepens.
        float deep = smoothstep(0.0, 26.0, depth);
        col *= mix(vec3(0.84, 1.0, 0.95), vec3(0.34, 0.92, 0.92), deep);
        col = mix(col, vec3(0.04, 0.68, 0.72), 0.04 + 0.24 * deep);
        // The sky on the ripples: soft on their lit sides, bright on a few.
        float lit = dot(r.yz, vec2(-0.66, 0.75));
        col += vec3(0.24, 0.30, 0.30) * smoothstep(0.1, 1.5, lit) * 0.5;
        col += vec3(0.85, 0.92, 0.92) * smoothstep(1.25, 1.9, lit) * 0.45;
        // The bank's shade on the water, and a pale line where it laps.
        col *= mix(0.72, 1.0, smoothstep(0.0, 5.0, depth));
        float lap = noise1(p / 11.0 + vec2(0.0, t * 0.25)) * smoothstep(2.6, 0.4, abs(depth - 2.2 - r.x * 1.8));
        col += vec3(0.26, 0.30, 0.28) * lap;
        return col;
    }

    // Shade of leaves over the top right corner, drifting in a breeze.
    float dapple(vec2 p, vec2 size, float t) {
        vec2 corner = vec2(size.x, size.y);
        float reach = 1.0 - smoothstep(0.15, 0.8, length((p - corner) / size.y));
        if (reach <= 0.0) { return 0.0; }
        vec2 sway = vec2(sin(t * 0.31) * 3.0 + sin(t * 0.73) * 1.5, cos(t * 0.27) * 2.0);
        vec2 q = (p + sway) / 34.0;
        float leaves = noise1(q) * 0.5 + noise1(q * 2.1 + 5.1 + t * 0.01) * 0.3 + noise1(q * 4.3 - 2.7) * 0.2;
        return reach * smoothstep(0.40, 0.62, leaves);
    }

    void main() {
        vec2 p = v_tex_coord * u_size;
        float pix = max(fwidth(p.x), 0.25);
        vec4 f = texture2D(u_texture, v_tex_coord);
        float d = mix(LOW, HIGH, f.r);
        vec2 away = f.gb * 2.0 - 1.0;

        // Lines across, wandering as a hand rakes them.
        vec3 wob = wander(p);
        vec2 line = furrow((p.y + wob.x) / S);
        // Raked deeper here, shallower there.
        float press = 0.7 + 0.6 * noise1(p / 170.0 + 11.0);
        vec2 lineSlope = line.y * vec2(wob.y, 1.0 + wob.z) / S * press;
        // Rings around the stones, from the moss out; the lines stop at the last.
        vec2 ring = furrow((d - MOSS) / S);
        vec2 ringSlope = ring.y * away / S;
        float rings = 1.0 - smoothstep(ZONE - pix, ZONE + pix, d);
        float h = mix(line.x, ring.x, rings);
        vec2 slope = mix(lineSlope, ringSlope, rings) * DEPTH * S;

        // The mouse's groove: tines along its path, wiping the furrows
        // under it, narrowing as it fills in; never over the moss.
        vec2 rakeAt = p / u_rake_extent;
        float v = mix(RAKE_FLOOR, 1.0, texture2D(u_rake, rakeAt).r);
        if (v > 0.0) {
            float w = smoothstep(0.0, 0.08, v) * smoothstep(MOSS, MOSS + 4.0, d);
            vec2 dx = vec2(u_rake_texel.x, 0.0);
            vec2 dy = vec2(0.0, u_rake_texel.y);
            vec2 dv = vec2(texture2D(u_rake, rakeAt + dx).r - texture2D(u_rake, rakeAt - dx).r,
                           texture2D(u_rake, rakeAt + dy).r - texture2D(u_rake, rakeAt - dy).r)
                * (1.0 - RAKE_FLOOR) / (2.0 * u_rake_texel * u_rake_extent);
            // Where two strokes nearly touch, the nearness turns back
            // between texels: flatten the tines there, or they break up.
            float even = smoothstep(0.25, 0.7, length(dv) * RAKE_WIDTH);
            vec2 tine = furrow((1.0 - v) * TINES);
            tine.y *= even;
            vec2 tineSlope = tine.y * -dv * TINES * DEPTH * S;
            h = mix(h, tine.x, w);
            slope = mix(slope, tineSlope, w);
        }
        vec3 col = sand(h, slope, p);

        if (d < MOSS + 14.0) {
            // Grass, its edge ragged.
            float edge = MOSS - 2.0 + 2.0 * (noise1(p / 7.0) - 0.5) * 2.0;
            float mossCover = 1.0 - smoothstep(edge - pix, edge + pix, d);
            col = mix(col, moss(p), mossCover);
            // The stream between its banks.
            vec4 water = texture2D(u_water, v_tex_coord);
            float shore = mix(WATER_LOW, WATER_HIGH, water.r);
            if (shore < 1.0) {
                vec3 wet = stream(max(-shore, 0.0), water.gb * 2.0 - 1.0, p, u_t);
                col = mix(col, wet, 1.0 - smoothstep(-pix, pix, shore));
            }
            // A stone's shadow falls to the bottom right.
            vec2 towardLight = vec2(-7.0, 7.0) / u_size;
            float shadowAt = mix(LOW, HIGH, texture2D(u_texture, v_tex_coord + towardLight).r);
            float shadow = 1.0 - smoothstep(-6.0, 8.0, shadowAt);
            col *= 1.0 - 0.28 * shadow;
            float rock = 1.0 - smoothstep(-pix, pix, d);
            col = mix(col, stone(d, away, p), rock);
        }

        col *= 1.0 - 0.16 * dapple(p, u_size, u_t) * vec3(1.0, 0.96, 0.88);
        // A faint vignette.
        vec2 c = v_tex_coord - 0.5;
        col *= 1.0 - 0.18 * dot(c, c);
        gl_FragColor = vec4(col, 1.0);
    }
    """
}
