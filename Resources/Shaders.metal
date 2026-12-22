// Fresco Node — Metal shaders. Loaded and compiled at launch from the app bundle.
//
// Uniforms (floats):
//  0 canvasW   1 canvasH   2 time      3 mode (0 black, 1 pattern, 2 video)
//  4 pattern   5 regions   6 selfIdx   7 blendGamma   8 blendCurve
//  9 bright   10 gamma    11 r 12 g 13 b
// 14 identify 15 warpGrid 16 cols 17 rows 18 selectedPoint 19 hue
// 20..23 fileRect x0 y0 x1 y1 (canvas area of the video file)
// 24 outputAspect (w/h)  25 numberAspect (w/h of the number texture)
// 26 frame blend: weight of the next video frame (0 = off)
// 32… regions as x0 y0 x1 y1, in show order, max 32
#include <metal_stdlib>
using namespace metal;

struct VOut {
    float4 pos [[position]];
    float2 cuv;
    float2 ouv;
};

vertex VOut vmain(uint vid [[vertex_id]], const device float* v [[buffer(0)]]) {
    VOut o;
    uint b = vid * 6;
    o.pos = float4(v[b], v[b + 1], 0.0, 1.0);
    o.cuv = float2(v[b + 2], v[b + 3]);
    o.ouv = float2(v[b + 4], v[b + 5]);
    return o;
}

static float3 hsv2rgb(float3 c) {
    float3 p = abs(fract(c.xxx + float3(1.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0);
    return c.z * mix(float3(1.0), clamp(p - 1.0, 0.0, 1.0), c.y);
}

static float gridLine(float coord, float spacing, float fwc, float widthPx) {
    float d = abs(fract(coord / spacing + 0.5) - 0.5) * spacing;
    float hw = widthPx * 0.5 * fwc;
    return 1.0 - smoothstep(hw, hw + fwc, d);
}

static float3 yuv709(float y, float2 c) {
    y = (y - 16.0 / 255.0) * (255.0 / 219.0);
    c = (c - 128.0 / 255.0) * (255.0 / 224.0);
    return float3(y + 1.5748 * c.y, y - 0.1873 * c.x - 0.4681 * c.y, y + 1.8556 * c.x);
}

static float3 pattern(int id, float2 p, float2 S, float t, float2 fw) {
    if (id == 2) {
        return float3(1.0);
    }
    if (id == 3) {
        const float3 bars[8] = {
            float3(0.75, 0.75, 0.75), float3(0.75, 0.75, 0.0), float3(0.0, 0.75, 0.75), float3(0.0, 0.75, 0.0),
            float3(0.75, 0.0, 0.75), float3(0.75, 0.0, 0.0), float3(0.0, 0.0, 0.75), float3(0.0, 0.0, 0.0)
        };
        int i = clamp(int(p.x / S.x * 8.0), 0, 7);
        return bars[i];
    }
    if (id == 1) {
        float f = max(fw.x, fw.y);
        float fine = max(gridLine(p.x, 100.0, fw.x, 1.0), gridLine(p.y, 100.0, fw.y, 1.0));
        float coarse = max(gridLine(p.x, 500.0, fw.x, 3.0), gridLine(p.y, 500.0, fw.y, 3.0));
        float3 col = float3(0.35) * fine;
        col = max(col, float3(1.0) * coarse);
        float r = length(p - S * 0.5);
        float ring1 = 1.0 - smoothstep(1.5 * f, 2.5 * f, abs(r - S.y * 0.45));
        float ring2 = 1.0 - smoothstep(1.5 * f, 2.5 * f, abs(r - S.y * 0.2));
        col = max(col, float3(1.0, 0.75, 0.1) * max(ring1, ring2));
        float len = length(S);
        float dd = min(abs(S.y * p.x - S.x * p.y), abs(S.y * p.x + S.x * p.y - S.x * S.y)) / len;
        col = max(col, float3(0.2, 0.6, 1.0) * (1.0 - smoothstep(1.0 * f, 2.0 * f, dd)));
        float bd = min(min(p.x, S.x - p.x) / fw.x, min(p.y, S.y - p.y) / fw.y);
        if (bd < 4.0) {
            col = float3(1.0, 0.2, 0.2);
        }
        return col;
    }
    // id 0: sync test. Bars sweep across the whole canvas; red flash every second.
    float3 col = float3(0.03) + float3(0.12) * max(gridLine(p.x, 250.0, fw.x, 1.0), gridLine(p.y, 250.0, fw.y, 1.0));
    float bw = S.x / 150.0;
    float bx = fract(t / 6.0) * S.x;
    float vb = 1.0 - smoothstep(bw * 0.5, bw * 0.5 + fw.x, abs(p.x - bx));
    float by = fract(t / 4.0) * S.y;
    float hb = 1.0 - smoothstep(bw * 0.5, bw * 0.5 + fw.y, abs(p.y - by));
    col = max(col, float3(1.0) * vb);
    col = max(col, float3(0.0, 0.9, 1.0) * hb);
    if (fract(t) < 0.06) {
        col = max(col, float3(0.7, 0.0, 0.0));
    }
    return col;
}

// Keep in step with BlendMath.weight in Geometry.swift.
static float blendWeight(float2 p, float2 S, constant float* u) {
    int n = int(u[5]);
    int me = int(u[6]);
    if (n <= 0 || me < 0 || me >= n) {
        return 1.0;
    }
    float wm = 0.0;
    float sum = 0.0;
    for (int i = 0; i < n; i++) {
        float4 r = float4(u[32 + i * 4], u[33 + i * 4], u[34 + i * 4], u[35 + i * 4]);
        if (p.x < r.x || p.x > r.z || p.y < r.y || p.y > r.w) {
            continue;
        }
        // Edges on the canvas border never fade.
        float big = 1.0e9;
        float dl = r.x <= 0.5 ? big : p.x - r.x;
        float dr = r.z >= S.x - 0.5 ? big : r.z - p.x;
        float dt = r.y <= 0.5 ? big : p.y - r.y;
        float db = r.w >= S.y - 0.5 ? big : r.w - p.y;
        float d = max(min(min(dl, dr), min(dt, db)), 0.0);
        if (i == me) {
            wm = d;
        }
        sum += d;
    }
    if (sum <= 0.0) {
        return 0.0;
    }
    float w = clamp(wm / sum, 0.0, 1.0);
    float s = w * w * (3.0 - 2.0 * w);
    w = mix(w, s, u[8]);
    return pow(w, 1.0 / max(u[7], 0.1));
}

fragment float4 fmain(VOut in [[stage_in]],
                      constant float* u [[buffer(0)]],
                      texture2d<float> texY [[texture(0)]],
                      texture2d<float> texC [[texture(1)]],
                      texture2d<float> texNumber [[texture(2)]],
                      texture2d<float> texY2 [[texture(3)]],
                      texture2d<float> texC2 [[texture(4)]],
                      sampler smp [[sampler(0)]]) {
    float2 S = float2(u[0], u[1]);
    float2 p = in.cuv;
    float2 fw = max(fwidth(p), float2(1.0e-4));
    int mode = int(u[3]);
    int me = int(u[6]);
    float3 col = float3(0.0);

    if (mode == 1) {
        col = pattern(int(u[4]), p, S, u[2], fw);
    } else if (mode == 2) {
        float4 fr = float4(u[20], u[21], u[22], u[23]);
        float2 uv = (p - fr.xy) / max(fr.zw - fr.xy, float2(1.0));
        col = yuv709(texY.sample(smp, uv).r, texC.sample(smp, uv).rg);
        if (u[26] > 0.001) {
            float3 next = yuv709(texY2.sample(smp, uv).r, texC2.sample(smp, uv).rg);
            col = mix(col, next, u[26]);
        }
    }

    col = clamp(col * float3(u[11], u[12], u[13]) * u[9], 0.0, 1.0);
    col = pow(col, float3(max(u[10], 0.05)));
    col *= blendWeight(p, S, u);

    if (u[14] > 0.5) {
        float3 hc = hsv2rgb(float3(u[19], 0.75, 1.0));
        col = mix(col, hc, 0.35);
        float2 o = in.ouv;
        float2 ofw = max(fwidth(o), float2(1.0e-6));
        float bd = min(min(o.x, 1.0 - o.x) / ofw.x, min(o.y, 1.0 - o.y) / ofw.y);
        if (bd < 16.0) {
            col = hc;
        }
        // Node number in the centre of the projector output.
        float h = 0.45;
        float w = h * u[25] / max(u[24], 0.01);
        float2 nuv = (o - float2(0.5)) / float2(w, h) + float2(0.5);
        if (nuv.x >= 0.0 && nuv.x <= 1.0 && nuv.y >= 0.0 && nuv.y <= 1.0) {
            float a = texNumber.sample(smp, nuv).r;
            col = mix(col * 0.35, float3(1.0), a);
        }
    }

    if (u[15] > 0.5 && me >= 0) {
        float4 r = float4(u[32 + me * 4], u[33 + me * 4], u[34 + me * 4], u[35 + me * 4]);
        float2 n = float2(u[16] - 1.0, u[17] - 1.0);
        float2 g = (p - r.xy) / max(r.zw - r.xy, float2(1.0)) * n;
        float2 gfw = max(fwidth(g), float2(1.0e-5));
        float2 gr = round(g);
        float2 gd = abs(g - gr) / gfw;
        float line = 1.0 - smoothstep(0.5, 1.5, min(gd.x, gd.y));
        col = mix(col, float3(0.1, 1.0, 0.35), line * 0.85);
        int idx = int(gr.y) * int(u[16]) + int(gr.x);
        bool sel = idx == int(u[18]);
        float dp = length(gd);
        if (dp < (sel ? 12.0 : 6.0)) {
            col = sel ? float3(1.0, 0.15, 0.15) : float3(1.0);
        }
    }
    return float4(col, 1.0);
}
