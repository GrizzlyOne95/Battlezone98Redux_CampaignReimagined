// Live cockpit instruments: one draw call over a finished kit cabin. SM4 for DX11, SM3=1 for DX9.
// Each corner carries: uv0 atlas place, uv1 = (x mm, y mm, mode, phase 0..1), uv2 = mode parameters, uv3 = atlas uv per mm, then for rows of cells: height of the first row, half a cell's height + 10 for each row.
// KIT: 1 NSDF, 2 CCA, 3 CRA, 4 Black Dog; it only leaves out the instruments a kit does not have.
// shipState.w = 0: everything moves for show. Above 0 a script feeds the ship's real state (Campaign Reimagined: Scripts/CRCockpitLive.lua).
// HURT=1 (SM4 only) adds what hull damage does to the cabin around them.
// Output is premultiplied: alpha covers what the cabin has painted there, colour is added on top.
#ifdef SM3
#define POS POSITION
#define OUT COLOR
#define TEX uniform sampler2D atlas : register(s0)
#define TB(q) tex2D(atlas, q).rgb
#else
#define POS SV_POSITION
#define OUT SV_TARGET
#define TEX uniform Texture2D atlas : register(t0), uniform SamplerState atlasSampler : register(s0)
#define TB(q) atlas.Sample(atlasSampler, q).rgb
#endif
#ifdef SM3
#define T(q) tex2Dgrad(atlas, q, gx, gy).rgb
#else
#define T(q) atlas.SampleGrad(atlasSampler, q, gx, gy).rgb
#endif
#ifndef KIT
#define KIT 1
#endif
static const float TAU = 6.2831853;
struct V { float4 pos : POS; float2 uv : TEXCOORD0; float4 at : TEXCOORD1; float4 arg : TEXCOORD2; float4 mm : TEXCOORD3; float4 ship : TEXCOORD4; };

V live_vs(float4 position : POSITION, float3 normal : NORMAL, float2 uv0 : TEXCOORD0, float4 uv1 : TEXCOORD1, float4 uv2 : TEXCOORD2, float4 uv3 : TEXCOORD3,
          uniform float4x4 wvpMat, uniform float4x4 viewMat)
{
    V o; o.pos = mul(wvpMat, position); o.uv = uv0; o.at = uv1; o.arg = uv2; o.mm = uv3;
    float3 up = mul((float3x3)viewMat, float3(0, 1, 0));      // the world's up as the pilot sees it: the ship's true roll and pitch
    float3 ahead = -float3(viewMat[2][0], viewMat[2][1], viewMat[2][2]);
    float2 r = up.xy / max(length(up.xy), .01);
    o.ship = float4(r.x, r.y, asin(clamp(up.z, -1, 1)) * 57.29578, atan2(ahead.x, ahead.z) / TAU);
    return o;
}
float hash(float n) { return frac(sin(n * 12.9898 + 4.1) * 43758.5453); }
float noise(float t, float s) { float i = floor(t), f = t - i; f = f * f * (3 - 2 * f); return lerp(hash(i + s * 57), hash(i + 1 + s * 57), f); }
float around(float t, float s, float n) { float i = floor(t), f = t - i; f = f * f * (3 - 2 * f); return lerp(hash(fmod(i + n * 8, n) + s * 57), hash(fmod(i + 1 + n * 8, n) + s * 57), f); }      // noise that closes after n steps: no jump when the ship turns past north
float swing(float t) { return .5 - .5 * cos(TAU * t); }      // 0 .. 1 .. 0 for each whole t
float wrap(float a) { return abs(frac(a + .5) - .5); }      // turns between two bearings
float cover(float d, float aa) { return saturate(.5 - d / max(aa, 1e-4)); }

#ifndef SM3
Texture2D<float> crHdrLinearFlag : register(t30);      // OpenShim's HDR pipeline wants linear output, see CR_cockpit_damage-sm4.hlsl
float4 hdr(float4 c)
{
    float flag = crHdrLinearFlag.Load(int3(0, 0, 0)); float3 v = max(c.rgb, 0);
    if (abs(flag - 8193.5) < .01 || abs(flag - 8195.5) < .01) c.rgb = lerp(v / 12.92, pow((v + .055) / 1.055, 2.4), step(.04045, v));
    return c;
}
#else
#define hdr(c) c
#endif
#ifdef HURT
// What damage does to the cabin around the instruments, done to them as well (Scripts/CRSurfaceEffects.lua, DX11 Enhanced only):
// lights pulse and brown out as in ose_surface_emissive_scale, the glow blacks out and flashes red as in CR_textured-sm4.hlsl,
// soot and arcs lie on the same atlas place as in CR_cockpit_damage-sm4.hlsl.
float segment(float2 p, float2 a, float2 b) { float2 ab = b - a; return distance(p, a + ab * saturate(dot(p - a, ab) / max(dot(ab, ab), 1e-5))); }
float4 finish(float4 c, float2 uv, float2 gx, float2 gy, bool light, float glow, float4 hurt, float4 spark, Texture2D soot, SamplerState sootSampler)
{   // hurt = damage 0..1, critical, warning clock, brownout; spark = strength, cell across, cell down, seed
    float damage = saturate(hurt.x), critical = saturate(hurt.y);
    if (glow > .5)
    {
        float pulse = .5 + .5 * sin(hurt.z * lerp(7., 12., critical)), peak = max(c.r, max(c.g, c.b));
        c.rgb *= (1 - saturate(hurt.w)) * (1 - smoothstep(.5, .8, damage) * (.12 + pulse * .58)) * (1 - critical * (1 - smoothstep(.30, .52, pulse)));
        c.rgb = lerp(c.rgb, peak * float3(1.25, .08, .025), critical * smoothstep(.75, .95, pulse));
    }
    else
    {
        if (light) c.rgb *= (1 - saturate(hurt.w)) * (1 - damage * (.12 + (.5 + .5 * sin(hurt.z * 7)) * .58));
        float k = smoothstep(.5, .9, damage) * .78; float4 s = soot.SampleGrad(sootSampler, uv, gx, gy); s.a *= k;
        c.rgb = lerp(c.rgb, s.rgb * c.a, s.a);
        if (spark.x > .001)
        {
            float2 at = uv * float2(12, 8), cell = floor(at), l = frac(at); float n = frac(spark.w); if (n > .5) l = l.yx;
            float2 q0 = float2(.18 + frac(n * 13.37) * .64, .08), q1 = float2(.12 + frac(n * 37.11 + .31) * .76, .36), q2 = float2(.15 + frac(n * 71.93 + .17) * .70, .64), q3 = float2(.24 + frac(n * 19.73 + .59) * .58, .92);
            float d = min(segment(l, q0, q1), min(segment(l, q1, q2), segment(l, q2, q3)));
            float arc = max(1 - smoothstep(.006, .024, d), (1 - smoothstep(.02, .13, d)) * .28) * step(abs(cell.x - spark.y), .1) * step(abs(cell.y - spark.z), .1) * saturate(spark.x);
            c = lerp(c, float4(.55, .82, 1.15, 1), saturate(arc * .94));
        }
    }
    return c;
}
#define DAMAGE , uniform float4 shipDamage, uniform float4 shipSpark, uniform Texture2D soot : register(t1), uniform SamplerState sootSampler : register(s1)
#define FINISH(c, light) hdr(finish(c, i.uv, gx, gy, light, glow, shipDamage, shipSpark, soot, sootSampler))
#else
#define DAMAGE
#define FINISH(c, light) hdr(c)
#endif

float4 live_ps(V i, TEX, uniform float clock, uniform float3 hot, uniform float3 amber, uniform float3 ambient, uniform float glow, uniform float3 foe,
    uniform float4 shipState,        // hull, ammo, speed (all 0..1), 1 = real
    uniform float4 shipDials,        // TEMP, PRESS, OIL, VOLTS as fractions of the scale
    uniform float4 shipSystems,      // cooling, fourth row, radio, turn rate -1..1
    uniform float4 shipTiles,        // each number holds six captions of two bits: 0 off, 1 on, 2 blinking
    uniform float4 shipRadar0, uniform float4 shipRadar1, uniform float4 shipRadar2, uniform float4 shipRadar3 DAMAGE) : OUT      // two contacts each: right, ahead as parts of the range; right + 4 = enemy; 90 = none
{
    float2 gx = ddx(i.uv), gy = ddy(i.uv), p = i.at.xy; float mode = floor(i.at.z + .5), ph = i.at.w, aa = max(length(ddx(p)), length(ddy(p))); float4 arg = i.arg, c = 0; bool real = shipState.w > .5;
    float roll = 1 - .10 * smoothstep(.0, .06, frac(p.y / 66 - clock * .23 + ph)) * smoothstep(.16, .06, frac(p.y / 66 - clock * .23 + ph)) * 2;      // a faint dark band creeping up every tube
    if (mode < 1.5)
    {   // radar: arg.x seconds a turn. The rings are sampled from the quadrant without the painted trace
        float2 q = p.y > 0 ? float2(-abs(p.x), -p.y) : p; q = clamp(q, -41.2, 41.2);
        float d = length(p), b = atan2(p.x, p.y) / TAU, turn = clock / arg.x + ph, lag = frac(turn - b), in_ = saturate((36.4 - d) / max(aa, .2));
        float g = exp(-lag * 11) * .40 + exp(-min(lag, 1 - lag) * TAU * d / max(.42, aa * .6)) * 1.0;
        float3 more = 0;
        if (real)
        {
            float4 four[4] = { shipRadar0, shipRadar1, shipRadar2, shipRadar3 };
            [unroll] for (int k = 0; k < 8; k++)
            {
                float2 e = k % 2 ? four[k / 2].zw : four[k / 2].xy; float hostile = step(2, e.x); e.x -= hostile * 4; float2 u = p - e * 36.4;
                float bright = exp(-frac(turn - atan2(e.x, e.y + 1e-4) / TAU) * 2.2) * step(dot(e, e), 1);
                more += (hostile > .5 ? foe : hot) * 1.7 * bright * exp(-dot(u, u) / 2.2);
            }
        }
        else
        {
            static const float3 echo[5] = { float3(.06, 27, 1), float3(.87, 17, .7), float3(.89, 20, .6), float3(.40, 30, .8), float3(.63, 11, .5) };      // bearing (world), range, strength
            [unroll] for (int k = 0; k < 5; k++)
            {
                float a = echo[k].x - i.ship.w, r = echo[k].y + 1.5 * sin(clock * .05 + k * 2.1); float2 e = float2(sin(a * TAU), cos(a * TAU)), u = p - e * r; float x = dot(u, float2(e.y, -e.x)), y = dot(u, e);
                g += echo[k].z * 1.5 * exp(-x * x / 3.6 - y * y / .9) * exp(-frac(turn - a) * 3.2);
            }
        }
        g *= in_; c = float4(T(i.uv + (q - p) * i.mm.xy) * roll + hot * g + max(g - .8, 0) * .6 + more * in_, 1);
    }
    else if (mode < 2.5)
    {   // needle: arg = first angle, last angle (degrees clockwise from 12), seconds there and back, length mm
        float t = clock / arg.z + ph, v = (real ? (i.mm.w < .5 ? shipDials.x : i.mm.w < 1.5 ? shipDials.y : i.mm.w < 2.5 ? shipDials.z : shipDials.w) : swing(t)) + (noise(clock * 5, ph) - .5) * .012; float a = radians(lerp(arg.x, arg.y, saturate(v))); float2 e = float2(sin(a), cos(a)), s = p + float2(-1.1, 1.5);
        float x = abs(dot(p, float2(e.y, -e.x))), y = dot(p, e), w = lerp(1.75, .42, saturate((y + 8) / (arg.w + 8))); float n = cover(max(x - w, max(y - arg.w, -8 - y)), aa);
        float sx = abs(dot(s, float2(e.y, -e.x))), sy = dot(s, e), sh = saturate(1 - max(sx - 1.2, 0) / 1.6) * step(sy, arg.w) * step(-8, sy) * .55;
        float3 paint = float3(1., .36, .05); float ridge = .8 + .35 * saturate(1 - x / max(w, .1));
        c = float4(paint * ridge * (glow > .5 ? .10 : .42 + .45 * ambient) * n, max(n, sh));
    }
#if KIT == 1 || KIT == 3
    else if (mode < 3.5)
    {   // rows of cells: arg = first cell's left edge, pitch, cells, row pitch. Each row fills and empties on its own
        float q = (p.x - arg.x) / arg.y, cell = floor(q), row = floor((i.mm.z - p.y) / arg.w + .5), y = i.mm.z - row * arg.w; float3 own = T(i.uv);
        if (q > -.1 && cell < arg.z && row > -.5 && row < floor(fmod(i.mm.w, 100) / 10) - .5)
        {
            float s = frac(ph + row * .381), v = lerp(.12, 1.0, swing(clock / (7 + 6 * s) + s)) + (noise(clock * 3.2, s) - .5) * .08, src = floor(i.mm.w / 100); bool low = false;
            if (real)
            {
                v = src < 1.5 ? (row < .5 ? shipState.x : row < 1.5 ? shipState.y : row < 2.5 ? shipSystems.x : row < 3.5 ? shipSystems.y : shipSystems.z) : src < 2.5 ? shipState.z + (row < .5 ? .25 : -.25) * shipSystems.w : shipSystems.x - row * .06;
                low = src < 1.5 && row < 1.5 && v < .3; v += (noise(clock * 3.2, s) - .5) * .02;
            }
            float lit = saturate(v * arg.z - cell), x = arg.x + (cell + .38) * arg.y;
            float3 mid = T(i.uv + (float2(x, y) - p) * i.mm.xy), tone = mid.r > mid.g || low ? amber : hot; tone *= low ? .35 + .65 * step(frac(clock * 1.6), .55) : 1; float box = cover(max(abs(p.x - x) - arg.y * .38, abs(p.y - y) - fmod(i.mm.w, 10)), aa);
            own = lerp(hot * (arg.w > 8 ? .05 : .004), tone * lerp(.09, .86, lit), box);
        }
        c = float4(own * roll, 1);
    }
#endif
#if KIT == 1
    else if (mode < 4.5)
    {   // artificial horizon from the ship's own attitude: arg = painted roll (degrees), painted horizon height mm, mm a degree, highest ladder mm
        float2 o = float2(0, arg.y), r = p - o; float pitch = clamp(i.ship.z, -24, 24), a = radians(arg.x);
        float2 l = float2(r.x * i.ship.y - r.y * i.ship.x, r.x * i.ship.x + r.y * i.ship.y); l.y -= pitch * arg.z;      // where this point lies on the level ladder
        float2 q = float2(l.x * cos(a) - l.y * sin(a), l.x * sin(a) + l.y * cos(a)); float ok = step(abs(l.x), 37.5) * step(abs(l.y), arg.w);
        float3 lad = T(i.uv + (q + o - p) * i.mm.xy), own = T(i.uv); float arc_ = step(28.6, length(p)) * step(18, p.y), mark = step(abs(p.x), 7.6) * step(-5.8, r.y) * step(r.y, .9);
        lad = lad.r > lad.b ? hot * .05 : lad; float under = l.y < 0 ? .10 : 0; float3 field = hot * (.05 + under * saturate(1 + l.y / 40));
        c = float4((mark > .5 && own.r > .3 ? own : max(arc_ > .5 ? own : ok * lad, field)) * roll, 1);
        float2 tip = float2(i.ship.x, i.ship.y) * 28; float m = max(abs(dot(p - tip, float2(i.ship.y, -i.ship.x))) - max(0, dot(p, i.ship.xy) - 25.4) * .0 - (28.6 - dot(p, i.ship.xy)) * .55, max(dot(p, i.ship.xy) - 28.6, 25.6 - dot(p, i.ship.xy)));
        c.rgb += amber * cover(m, aa);      // the bank pointer under the arc
    }
#endif
    else if (mode < 5.5)
    {   // lamps: arg.x 0 steady with a slow breath, 1 blink, 2 data twinkle; arg.y = seconds
        float t = clock / arg.y + ph, b = arg.x < .5 ? .80 + .30 * swing(t) : arg.x < 1.5 ? smoothstep(.0, .06, frac(t)) * smoothstep(.56, .46, frac(t)) * 1.35 : step(.38, hash(floor(t) + ph * 91)) * 1.15;
        if (real && arg.z > 1.5) b = arg.z < 2.5 ? (shipState.y < .25 ? b : .85) : (shipState.x < .3 ? b : .12);      // amber blinks when ammunition runs low, red only when the hull is failing
        float3 e = TB(i.uv); c = float4(e * max(b - .0, 0) , saturate(max(max(e.r, e.g), e.b) * 3) * (b < 1 ? 1 : 1));
    }
    else if (mode < 6.5)
    {   // caption tile, only with real data: arg picks one of the four numbers, mm.w the two bits in it, mm.z 1 = painted unlit, so the light is added
        if (real)
        {
            float v = fmod(floor(dot(shipTiles, arg) / i.mm.w + .001), 4), on = v < .5 ? 0 : v < 1.5 ? 1 : smoothstep(.0, .05, frac(clock * 1.5)) * smoothstep(.60, .52, frac(clock * 1.5));
            float2 q = abs(p) - float2(11.4, 5.4); float in_ = saturate(.5 - max(q.x, q.y) / 1.2);
            c = i.mm.z > .5 ? float4((i.mm.z > 1.5 ? float3(1, .10, .05) : amber) * on * in_ * (.55 + .25 * saturate(1 - dot(p, p) / 90)), 0) : float4(TB(i.uv) * lerp(.07, 1.05, on), 1);
        }
        clip(real ? 1 : -1); return FINISH(c, true);
    }
#if KIT == 3
    else if (mode < 7.5)
    {   // six circuits, red lamp left and green lamp right: with real data they trip one by one as the hull goes
        float k = clamp(floor((31.2 - p.y) / 10.35), 0, 5), y = 26 - k * 10.35, side = p.x < -4 ? 0 : 1; float2 u = p - float2(side < .5 ? -16.6 : 8.4, y);
        float s = hash(k * 3.7 + ph * 11), bad = real ? step(shipState.x, .93 - k * .165) : step(hash(floor(clock / (5 + 4 * s) + s * 9) + k * 17), .22), lit = side < .5 ? bad : 1 - bad, d = length(u);
        lit *= bad > .5 ? .35 + .65 * step(frac(clock * 1.1 + s), .6) : .85 + .15 * noise(clock * 6, k);
        float3 own = T(i.uv) * step(3.4, d); float3 l = side < .5 ? float3(1, .10, .06) : hot;
        c = float4(own + l * (lerp(.05, .95, lit) * cover(d - 1.75, aa) + lit * .22 * exp(-d * d / 7)), 1);
    }
    else if (mode < 8.5)
    {   // ground profile ahead: ridges slide by with the true heading; compass ticks and three figures are true
        float head = frac(-i.ship.w + 1), deg = floor(head * 360 + .5); deg = deg > 359.5 ? 0 : deg; float3 own = T(i.uv), field = hot * .035; float g = 0;
        if (p.y < 10)
        {
            float hide = 0;
            [unroll] for (int k = 0; k < 5; k++)
            {   // nearest first; a nearer ridge hides the farther ones
                float z = k, wide = 9 + 2.6 * (4 - z), full = floor(360 / wide * (1.1 + .5 * (4 - z))), x = p.x / wide + head * full; float h = -27 + z * 7.6 + (4.6 - .55 * z) * (around(x, z + 1, full) * 1.5 + around(x * 3, z + 9, full * 3) * .6 - .8), e = p.y - h;
                float line_ = cover(abs(e) - (.62 - .09 * z), aa) * (.95 - .17 * z); g += line_ * (1 - hide); hide = max(hide, step(e, 0));
            }
            own = 0;
        }
        else if (p.y > 21.2 && p.y < 23.9) { float t = p.x / 5.5 + head * 36, q = abs(frac(t + .5) - .5) * 5.5, long_ = step(abs(frac((t + .5 - frac(t + .5)) / 3 + .5) - .5), .1); g += cover(q - .22, aa) * step(lerp(22.6, 21.2, long_), p.y) * .7 * step(abs(p.x), 38); own = 0; }
        else if (p.y > 25.4 && p.x > 26)
        {   // three figures of seven strokes
            own = 0; float n = floor((p.x - 27.6) / 3.4), v = n < .5 ? floor(deg / 100) : n < 1.5 ? fmod(floor(deg / 10), 10) : fmod(deg, 10); float2 q = float2(p.x - 27.6 - n * 3.4 - 1.25, p.y - 28.2);
            float bits = v < .5 ? 119 : v < 1.5 ? 36 : v < 2.5 ? 93 : v < 3.5 ? 109 : v < 4.5 ? 46 : v < 5.5 ? 107 : v < 6.5 ? 123 : v < 7.5 ? 37 : v < 8.5 ? 127 : 111;      // top 1, upper left 2, upper right 4, middle 8, lower left 16, lower right 32, foot 64
            float2 a = abs(q); float hx = max(a.x - .95, 0), d = 9;
            float3 row = float3(q.y - 1.9, q.y, q.y + 1.9); float up = max(abs(q.y - .95) - .85, 0), dn = max(abs(q.y + .95) - .85, 0);
            #define ON(b) (fmod(floor(bits / b), 2) > .5 ? 0 : 9)
            d = min(d, max(hx, abs(row.x)) + ON(1)); d = min(d, max(hx, abs(row.y)) + ON(8)); d = min(d, max(hx, abs(row.z)) + ON(64));
            d = min(d, max(up, abs(q.x + 1)) + ON(2)); d = min(d, max(up, abs(q.x - 1)) + ON(4)); d = min(d, max(dn, abs(q.x + 1)) + ON(16)); d = min(d, max(dn, abs(q.x - 1)) + ON(32));
            g += cover(d - .26, aa) * step(n, 2.5) * step(-.5, n);
        }
        c = float4((max(own, field) + hot * g) * roll, 1);
    }
    else if (mode < 9.5)
    {   // upright column of cells: arg = lowest cell's height, pitch, cells, half width; mm.z = middle, mm.w = 1 speed, 2 ammunition
        float cell = floor((p.y - arg.x) / arg.y + .5), y = arg.x + cell * arg.y; float3 own = T(i.uv);
        if (abs(p.x - i.mm.z) < arg.w + .8 && cell > -.5)
        {
            float v = real ? (i.mm.w < 1.5 ? shipState.z : shipState.y) + (noise(clock * 3, ph) - .5) * .02 : lerp(.12, 1, swing(clock / (8 + 5 * ph) + ph)) + (noise(clock * 3.2, ph) - .5) * .06, lit = saturate(v * arg.z - cell), box = cover(max(abs(p.x - i.mm.z) - arg.w, abs(p.y - y) - 1.15), aa);
            own = cell > arg.z - .5 ? 0 : lerp(0, (cell > arg.z - 3.5 ? foe : cell > arg.z - 5.5 ? amber : hot) * lerp(.07, .86, lit), box);
        }
        c = float4(own, 1);
    }
#endif
    clip(c.a - .004); return FINISH(c, mode < 1.5 || mode > 2.5);      // a needle is paint, not a light
}
