#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <simd/simd.h>
#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>
#include <string.h>
#include <stdlib.h>
#include <stdatomic.h>

typedef struct {
    float px, py, pz;
    float nx, ny, nz;
    float r, g, b, a;
} BleedVertex;

typedef struct {
    float sun_dir[4];
    float sun_color[4];
    float sky_color[4];
    float ground_color[4];
    float fog_color[4];
    float fog_params[4];
} BleedLight;

typedef struct {
    simd_float4x4 view_proj;
    simd_float4 cam_pos;
    BleedLight light;
} BleedFrameUniforms;

typedef struct {
    simd_float4x4 model;
    simd_float4 tint;
} BleedDrawUniforms;

typedef struct {
    float x, y, w, h;
    float u0, v0, u1, v1;
    float r, g, b, a;
    uint32_t kind, pad0, pad1, pad2;
} BleedUiQuad;

typedef struct {
    float viewport_w;
    float viewport_h;
    float clip_radius;
    float pad1;
    float clip_x;
    float clip_y;
    float clip_w;
    float clip_h;
} BleedUiUniforms;

@interface BleedGpuMesh : NSObject
@property (nonatomic, strong) id<MTLBuffer> vbuf;
@property (nonatomic, strong) id<MTLBuffer> ibuf;
@property (nonatomic, assign) NSUInteger indexCount;
@end

@implementation BleedGpuMesh
@end

static const char *kBleedShaderSource =
    "#include <metal_stdlib>\n"
    "using namespace metal;\n"
    "\n"
    "struct VertexIn {\n"
    "    float3 pos   [[attribute(0)]];\n"
    "    float3 norm  [[attribute(1)]];\n"
    "    float4 color [[attribute(2)]];\n"
    "};\n"
    "\n"
    "struct LightData {\n"
    "    float4 sun_dir;\n"
    "    float4 sun_color;\n"
    "    float4 sky_color;\n"
    "    float4 ground_color;\n"
    "    float4 fog_color;\n"
    "    float4 fog_params;\n"
    "};\n"
    "\n"
    "struct FrameUniforms {\n"
    "    float4x4 view_proj;\n"
    "    float4 cam_pos;\n"
    "    LightData light;\n"
    "};\n"
    "\n"
    "struct DrawUniforms {\n"
    "    float4x4 model;\n"
    "    float4 tint;\n"
    "};\n"
    "\n"
    "struct VertexOut {\n"
    "    float4 position [[position]];\n"
    "    float3 world_pos;\n"
    "    float3 world_norm;\n"
    "    float4 color;\n"
    "};\n"
    "\n"
    "vertex VertexOut bleed_vs(VertexIn in [[stage_in]],\n"
    "                          constant FrameUniforms &frame [[buffer(1)]],\n"
    "                          constant DrawUniforms &draw [[buffer(2)]]) {\n"
    "    float4 wp = draw.model * float4(in.pos, 1.0);\n"
    "    float3 wn = normalize((draw.model * float4(in.norm, 0.0)).xyz);\n"
    "    VertexOut out;\n"
    "    out.position = frame.view_proj * wp;\n"
    "    out.world_pos = wp.xyz;\n"
    "    out.world_norm = wn;\n"
    "    out.color = in.color * draw.tint;\n"
    "    return out;\n"
    "}\n"
    "\n"
    "fragment float4 bleed_fs(VertexOut in [[stage_in]],\n"
    "                         constant FrameUniforms &frame [[buffer(1)]]) {\n"
    "    float3 n = normalize(in.world_norm);\n"
    "    float3 l = normalize(frame.light.sun_dir.xyz);\n"
    "    float ndotl = max(dot(n, l), 0.0);\n"
    "    float hemi = n.y * 0.5 + 0.5;\n"
    "    float3 ambient = mix(frame.light.ground_color.rgb, frame.light.sky_color.rgb, hemi) * frame.light.sky_color.w;\n"
    "    float3 diffuse = frame.light.sun_color.rgb * (ndotl * frame.light.sun_dir.w);\n"
    "    float3 lit = in.color.rgb * (ambient + diffuse);\n"
    "    float dist = length(in.world_pos - frame.cam_pos.xyz);\n"
    "    float fog_start = frame.light.fog_color.w;\n"
    "    float fog_end = max(frame.light.fog_params.x, fog_start + 0.001);\n"
    "    float fog = clamp((dist - fog_start) / (fog_end - fog_start), 0.0, 1.0);\n"
    "    float3 final_rgb = mix(lit, frame.light.fog_color.rgb, fog);\n"
    "    return float4(final_rgb, in.color.a);\n"
    "}\n"
    "\n"
    "struct UiQuad {\n"
    "    float4 rect;\n"
    "    float4 uv;\n"
    "    float4 color;\n"
    "    uint4 kind;\n"
    "};\n"
    "\n"
    "struct UiUniforms {\n"
    "    float2 viewport;\n"
    "    float clip_radius;\n"
    "    float pad;\n"
    "    float4 clip_rect;\n"
    "};\n"
    "\n"
    "struct UiVertexOut {\n"
    "    float4 position [[position]];\n"
    "    float2 uv;\n"
    "    float2 local_px;\n"
    "    float2 size;\n"
    "    float2 viewport;\n"
    "    float radius;\n"
    "    float stroke_w;\n"
    "    float4 color;\n"
    "    uint kind;\n"
    "    uint img_radius_x100;\n"
    "};\n"
    "\n"
    "static float bleed_median(float r, float g, float b) {\n"
    "    return max(min(r, g), min(max(r, g), b));\n"
    "}\n"
    "\n"
    "vertex UiVertexOut bleed_ui_vs(uint vid [[vertex_id]],\n"
    "                               uint iid [[instance_id]],\n"
    "                               constant UiQuad *quads [[buffer(0)]],\n"
    "                               constant UiUniforms &uni [[buffer(1)]]) {\n"
    "    const float2 corners[6] = {\n"
    "        float2(0.0, 0.0), float2(1.0, 0.0), float2(1.0, 1.0),\n"
    "        float2(0.0, 0.0), float2(1.0, 1.0), float2(0.0, 1.0)\n"
    "    };\n"
    "    UiQuad q = quads[iid];\n"
    "    float2 c = corners[vid];\n"
    "    float2 origin = round(q.rect.xy);\n"
    "    float2 px = origin + c * q.rect.zw;\n"
    "    float2 ndc = float2((px.x / uni.viewport.x) * 2.0 - 1.0,\n"
    "                        1.0 - (px.y / uni.viewport.y) * 2.0);\n"
    "    UiVertexOut out;\n"
    "    out.position = float4(ndc, 0.0, 1.0);\n"
    "    out.uv = mix(q.uv.xy, q.uv.zw, c);\n"
    "    out.local_px = c * q.rect.zw;\n"
    "    out.size = q.rect.zw;\n"
    "    out.viewport = uni.viewport;\n"
    "    out.radius = q.uv.x;\n"
    "    out.stroke_w = q.uv.y;\n"
    "    out.color = q.color;\n"
    "    out.kind = q.kind.x;\n"
    "    out.img_radius_x100 = q.kind.y;\n"
    "    return out;\n"
    "}\n"
    "\n"
    "fragment float4 bleed_ui_fs(UiVertexOut in [[stage_in]],\n"
    "                            constant UiUniforms &uni [[buffer(1)]],\n"
    "                            texture2d<float> atlas [[texture(0)]],\n"
    "                            texture2d<float> backdrop [[texture(1)]],\n"
    "                            texture2d<float> img_tex [[texture(2)]],\n"
    "                            sampler samp [[sampler(0)]]) {\n"
    "    float clip_a = 1.0;\n"
    "    if (uni.clip_radius > 0.5) {\n"
    "        float cr = min(uni.clip_radius, min(uni.clip_rect.z, uni.clip_rect.w) * 0.5);\n"
    "        float2 cp = in.position.xy - (uni.clip_rect.xy + uni.clip_rect.zw * 0.5);\n"
    "        float2 cb = uni.clip_rect.zw * 0.5 - cr;\n"
    "        float2 cq = abs(cp) - cb;\n"
    "        float cd = length(max(cq, 0.0)) + min(max(cq.x, cq.y), 0.0) - cr;\n"
    "        clip_a = smoothstep(0.5, -0.5, cd);\n"
    "        if (clip_a <= 0.002) discard_fragment();\n"
    "    }\n"
    "    if (in.kind == 7u) {\n"
    "        float4 texel = img_tex.sample(samp, in.uv);\n"
    "        float edge_a = 1.0;\n"
    "        float r = float(in.img_radius_x100) * 0.01;\n"
    "        if (r > 0.5) {\n"
    "            r = min(r, min(in.size.x, in.size.y) * 0.5);\n"
    "            float2 p = in.local_px - in.size * 0.5;\n"
    "            float2 b = in.size * 0.5 - r;\n"
    "            float2 q = abs(p) - b;\n"
    "            float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;\n"
    "            edge_a = smoothstep(0.5, -0.5, d);\n"
    "            if (edge_a <= 0.002) discard_fragment();\n"
    "        }\n"
    "        return float4(texel.rgb * in.color.rgb, texel.a * in.color.a * edge_a * clip_a);\n"
    "    }\n"
    "    if (in.kind == 6u) {\n"
    "        float r = min(in.radius, min(in.size.x, in.size.y) * 0.5);\n"
    "        float2 p = in.local_px - in.size * 0.5;\n"
    "        float2 b = in.size * 0.5 - r;\n"
    "        float2 q = abs(p) - b;\n"
    "        float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;\n"
    "        float edge_a = smoothstep(0.5, -0.5, d);\n"
    "        if (edge_a <= 0.002) discard_fragment();\n"
    "        float2 suv = in.position.xy / max(in.viewport, float2(1.0));\n"
    "        float3 bg = backdrop.sample(samp, suv).rgb;\n"
    "        float3 rgb = mix(bg, in.color.rgb, in.color.a);\n"
    "        if (in.stroke_w < 0.999) {\n"
    "            return float4(rgb, clamp(in.stroke_w, 0.0, 1.0) * edge_a * clip_a);\n"
    "        }\n"
    "        float top_fade = clamp(1.0 - (in.local_px.y / max(in.size.y, 1.0)) * 1.4, 0.0, 1.0);\n"
    "        float rim = smoothstep(-2.0, 0.0, d) * (0.35 + 0.65 * top_fade);\n"
    "        rgb += float3(0.22) * rim;\n"
    "        return float4(rgb, edge_a * clip_a);\n"
    "    }\n"
    "    if (in.kind == 0u) {\n"
    "        if (in.radius > 0.5) {\n"
    "            float r = min(in.radius, min(in.size.x, in.size.y) * 0.5);\n"
    "            float2 p = in.local_px - in.size * 0.5;\n"
    "            float2 b = in.size * 0.5 - r;\n"
    "            float2 q = abs(p) - b;\n"
    "            float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;\n"
    "            float aa = smoothstep(0.5, -0.5, d);\n"
    "            return float4(in.color.rgb, in.color.a * aa * clip_a);\n"
    "        }\n"
    "        return float4(in.color.rgb, in.color.a * clip_a);\n"
    "    }\n"
    "    if (in.kind == 5u) {\n"
    "        float blur = max(in.stroke_w, 1.0);\n"
    "        float2 half_box = max(in.size * 0.5 - blur, float2(0.0));\n"
    "        float r = min(in.radius, min(half_box.x, half_box.y));\n"
    "        float2 p = in.local_px - in.size * 0.5;\n"
    "        float2 b = half_box - r;\n"
    "        float2 q = abs(p) - b;\n"
    "        float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;\n"
    "        float t = 1.0 - smoothstep(-blur * 0.35, blur, d);\n"
    "        float a = t * t;\n"
    "        if (a <= 0.002) discard_fragment();\n"
    "        return float4(in.color.rgb, in.color.a * a * clip_a);\n"
    "    }\n"
    "    if (in.kind == 4u) {\n"
    "        float r = min(in.radius, min(in.size.x, in.size.y) * 0.5);\n"
    "        float2 p = in.local_px - in.size * 0.5;\n"
    "        float2 b = in.size * 0.5 - r;\n"
    "        float2 q = abs(p) - b;\n"
    "        float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;\n"
    "        float outer_a = smoothstep(0.5, -0.5, d);\n"
    "        float inner_a = smoothstep(0.5, -0.5, d + in.stroke_w);\n"
    "        float a = clamp(outer_a - inner_a, 0.0, 1.0);\n"
    "        if (a <= 0.002) discard_fragment();\n"
    "        return float4(in.color.rgb, in.color.a * a * clip_a);\n"
    "    }\n"
    "    if (in.kind == 3u) {\n"
    "        float a = atlas.sample(samp, in.uv).a;\n"
    "        return float4(in.color.rgb, in.color.a * a * clip_a);\n"
    "    }\n"
    "    float4 s = atlas.sample(samp, in.uv);\n"
    "    float sd = (in.kind == 2u) ? (bleed_median(s.r, s.g, s.b) - 0.5) : (s.r - 0.5);\n"
    "    float grad = length(float2(dfdx(sd), dfdy(sd)));\n"
    "    float w = max(0.55 * grad, 0.004);\n"
    "    float alpha = smoothstep(-w, w, sd + 0.16 * grad);\n"
    "    return float4(in.color.rgb, in.color.a * alpha * clip_a);\n"
    "}\n"
    "\n"
    "struct KawaseParams {\n"
    "    float2 texel;\n"
    "    float offset;\n"
    "    float pad;\n"
    "};\n"
    "\n"
    "struct KawaseOut {\n"
    "    float4 position [[position]];\n"
    "    float2 uv;\n"
    "};\n"
    "\n"
    "vertex KawaseOut bleed_kawase_vs(uint vid [[vertex_id]]) {\n"
    "    float2 p = float2((vid == 2u) ? 3.0 : -1.0, (vid == 1u) ? 3.0 : -1.0);\n"
    "    KawaseOut out;\n"
    "    out.position = float4(p, 0.0, 1.0);\n"
    "    out.uv = float2(p.x * 0.5 + 0.5, 0.5 - p.y * 0.5);\n"
    "    return out;\n"
    "}\n"
    "\n"
    "fragment float4 bleed_kawase_down_fs(KawaseOut in [[stage_in]],\n"
    "                                     texture2d<float> src [[texture(0)]],\n"
    "                                     sampler samp [[sampler(0)]],\n"
    "                                     constant KawaseParams &kp [[buffer(0)]]) {\n"
    "    float2 hp = kp.texel * kp.offset;\n"
    "    float4 sum = src.sample(samp, in.uv) * 4.0;\n"
    "    sum += src.sample(samp, in.uv - hp);\n"
    "    sum += src.sample(samp, in.uv + hp);\n"
    "    sum += src.sample(samp, in.uv + float2(hp.x, -hp.y));\n"
    "    sum += src.sample(samp, in.uv - float2(hp.x, -hp.y));\n"
    "    return sum * 0.125;\n"
    "}\n"
    "\n"
    "fragment float4 bleed_kawase_up_fs(KawaseOut in [[stage_in]],\n"
    "                                   texture2d<float> src [[texture(0)]],\n"
    "                                   sampler samp [[sampler(0)]],\n"
    "                                   constant KawaseParams &kp [[buffer(0)]]) {\n"
    "    float2 hp = kp.texel * kp.offset;\n"
    "    float4 sum = src.sample(samp, in.uv + float2(-hp.x * 2.0, 0.0));\n"
    "    sum += src.sample(samp, in.uv + float2(-hp.x, hp.y)) * 2.0;\n"
    "    sum += src.sample(samp, in.uv + float2(0.0, hp.y * 2.0));\n"
    "    sum += src.sample(samp, in.uv + float2(hp.x, hp.y)) * 2.0;\n"
    "    sum += src.sample(samp, in.uv + float2(hp.x * 2.0, 0.0));\n"
    "    sum += src.sample(samp, in.uv + float2(hp.x, -hp.y)) * 2.0;\n"
    "    sum += src.sample(samp, in.uv + float2(0.0, -hp.y * 2.0));\n"
    "    sum += src.sample(samp, in.uv + float2(-hp.x, -hp.y)) * 2.0;\n"
    "    return sum / 12.0;\n"
    "}\n"
    "\n"
    "fragment float4 bleed_blit_fs(KawaseOut in [[stage_in]],\n"
    "                              texture2d<float> src [[texture(0)]],\n"
    "                              sampler samp [[sampler(0)]]) {\n"
    "    return src.sample(samp, in.uv);\n"
    "}\n";

static uint8_t g_keys[16] = {0};
static float g_mouse_x = 0.0f;
static float g_mouse_y = 0.0f;
static float g_mouse_dx = 0.0f;
static float g_mouse_dy = 0.0f;
static bool g_left_down = false;
static bool g_right_down = false;
static bool g_left_click_latch = false;
static bool g_right_click_latch = false;
static bool g_should_close = false;
static bool g_resized = false;
static double g_last_input_ts = 0.0;
static bool g_input_pending = false;
static float g_last_cpu_latency_ms = 0.0f;
static float g_last_gpu_latency_ms = 0.0f;

static int map_macos_keycode(unsigned short code) {
    switch (code) {
        case 13: return 0; // W
        case 0:  return 1; // A
        case 1:  return 2; // S
        case 2:  return 3; // D
        case 12: return 4; // Q
        case 14: return 5; // E
        case 56:
        case 60: return 6; // Shift
        case 49: return 7; // Space
        case 53: return 8; // Esc
        default: return -1;
    }
}

@interface BleedMetalView : NSView
@property (nonatomic, strong) CAMetalLayer *metalLayer;
@end

@implementation BleedMetalView
- (instancetype)initWithFrame:(NSRect)frame device:(id<MTLDevice>)device {
    self = [super initWithFrame:frame];
    if (self) {
        self.wantsLayer = YES;
        _metalLayer = [CAMetalLayer layer];
        _metalLayer.device = device;
        _metalLayer.pixelFormat = MTLPixelFormatBGRA8Unorm;
        _metalLayer.framebufferOnly = YES;
        self.layer = _metalLayer;
    }
    return self;
}
- (BOOL)acceptsFirstResponder { return YES; }
- (void)setFrameSize:(NSSize)newSize {
    [super setFrameSize:newSize];
    CGFloat scale = self.window ? self.window.backingScaleFactor : 1.0;
    _metalLayer.drawableSize = CGSizeMake(newSize.width * scale, newSize.height * scale);
    g_resized = true;
}
- (void)keyDown:(NSEvent *)event {
    int k = map_macos_keycode(event.keyCode);
    if (k >= 0 && k < 16) g_keys[k] = 1;
    g_last_input_ts = event.timestamp;
    g_input_pending = true;
}
- (void)keyUp:(NSEvent *)event {
    int k = map_macos_keycode(event.keyCode);
    if (k >= 0 && k < 16) g_keys[k] = 0;
}
- (void)flagsChanged:(NSEvent *)event {
    g_keys[6] = (event.modifierFlags & NSEventModifierFlagShift) ? 1 : 0;
}
- (void)updateCursorPos:(NSEvent *)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    CGFloat scale = self.window ? self.window.backingScaleFactor : 1.0;
    g_mouse_x = (float)(p.x * scale);
    g_mouse_y = (float)((self.bounds.size.height - p.y) * scale);
}
- (void)mouseMoved:(NSEvent *)event { [self updateCursorPos:event]; }
- (void)mouseDown:(NSEvent *)event {
    [self updateCursorPos:event];
    g_left_down = true;
    g_left_click_latch = true;
    g_last_input_ts = event.timestamp;
    g_input_pending = true;
}
- (void)mouseUp:(NSEvent *)event {
    [self updateCursorPos:event];
    g_left_down = false;
    g_last_input_ts = event.timestamp;
    g_input_pending = true;
}
- (void)rightMouseDown:(NSEvent *)event { [self updateCursorPos:event]; g_right_down = true; g_right_click_latch = true; }
- (void)rightMouseUp:(NSEvent *)event { [self updateCursorPos:event]; g_right_down = false; }
- (void)mouseDragged:(NSEvent *)event {
    [self updateCursorPos:event];
    g_mouse_dx += (float)event.deltaX;
    g_mouse_dy += (float)event.deltaY;
}
- (void)rightMouseDragged:(NSEvent *)event {
    [self updateCursorPos:event];
    g_mouse_dx += (float)event.deltaX;
    g_mouse_dy += (float)event.deltaY;
}
@end

@interface BleedWindowDelegate : NSObject <NSWindowDelegate>
@end

@implementation BleedWindowDelegate
- (void)windowWillClose:(NSNotification *)notification {
    (void)notification;
    g_should_close = true;
}
@end

static NSWindow *g_window = nil;
static BleedMetalView *g_view = nil;
static BleedWindowDelegate *g_delegate = nil;
static id<MTLDevice> g_device = nil;
static id<MTLCommandQueue> g_queue = nil;
static id<MTLRenderPipelineState> g_pipeline = nil;
static id<MTLDepthStencilState> g_depth_state = nil;
#define BLEED_MAX_UI_LAYERS 16

static id<MTLRenderPipelineState> g_ui_pipeline = nil;
static id<MTLRenderPipelineState> g_ui_2d_pipeline = nil;
static id<MTLRenderPipelineState> g_kawase_down_pipeline = nil;
static id<MTLRenderPipelineState> g_kawase_up_pipeline = nil;
static id<MTLRenderPipelineState> g_blit_pipeline = nil;
static id<MTLDepthStencilState> g_ui_depth_state = nil;
static id<MTLSamplerState> g_ui_sampler = nil;
static id<MTLTexture> g_ui_atlas = nil;
static id<MTLTexture> g_backdrop_fallback = nil;
static id<MTLTexture> g_scene_tex = nil;
static NSUInteger g_scene_w = 0;
static NSUInteger g_scene_h = 0;
static id<MTLTexture> g_blur_half = nil;
static id<MTLTexture> g_blur_quarter = nil;
static NSUInteger g_blur_w = 0;
static NSUInteger g_blur_h = 0;
#define BLEED_MAX_IMAGES 32

typedef struct {
    id<MTLTexture> tex;
    uint32_t width;
    uint32_t height;
    _Atomic uint32_t state; // 0=Empty, 1=Loading, 2=Ready, 3=Failed
} BleedImageSlot;

static BleedImageSlot g_images[BLEED_MAX_IMAGES];
static uint32_t g_next_image_slot = 1;
static uint32_t g_bound_ui_image = 0;

static id<MTLTexture> current_ui_image_tex(void) {
    if (g_bound_ui_image > 0 && g_bound_ui_image < BLEED_MAX_IMAGES) {
        if (atomic_load(&g_images[g_bound_ui_image].state) == 2 && g_images[g_bound_ui_image].tex) {
            return g_images[g_bound_ui_image].tex;
        }
    }
    return g_backdrop_fallback;
}

static uint32_t alloc_image_slot(void) {
    for (uint32_t i = 1; i < BLEED_MAX_IMAGES; i++) {
        uint32_t st = atomic_load(&g_images[i].state);
        if (st == 0 || st == 3) {
            return i;
        }
    }
    uint32_t id = g_next_image_slot;
    g_next_image_slot = (g_next_image_slot + 1 >= BLEED_MAX_IMAGES) ? 1 : (g_next_image_slot + 1);
    return id;
}

static id<MTLBuffer> g_ui_layer_bufs[BLEED_MAX_UI_LAYERS];
static NSUInteger g_ui_layer_counts[BLEED_MAX_UI_LAYERS];
static bool g_in_2d_frame = false;
static bool g_3d_uses_scene_tex = false;
static bool g_3d_blitted = false;
static bool g_scissor_empty = false;
static float g_clip_x = 0.0f;
static float g_clip_y = 0.0f;
static float g_clip_w = 0.0f;
static float g_clip_h = 0.0f;
static float g_clip_radius = 0.0f;

static BleedUiUniforms fill_ui_uniforms(float vw, float vh) {
    BleedUiUniforms uni;
    uni.viewport_w = vw;
    uni.viewport_h = vh;
    uni.clip_radius = g_clip_radius;
    uni.pad1 = 0.0f;
    uni.clip_x = g_clip_x;
    uni.clip_y = g_clip_y;
    uni.clip_w = g_clip_w;
    uni.clip_h = g_clip_h;
    return uni;
}
static id<MTLTexture> g_depth_tex = nil;
static NSUInteger g_depth_w = 0;
static NSUInteger g_depth_h = 0;

static id<CAMetalDrawable> g_curr_drawable = nil;
static id<MTLCommandBuffer> g_curr_cmd = nil;
static id<MTLRenderCommandEncoder> g_curr_enc = nil;

static BleedLight g_light;
static BleedFrameUniforms g_frame_uniforms;

static NSMutableArray<BleedGpuMesh *> *g_meshes = nil;

static void ensure_depth_texture(NSUInteger w, NSUInteger h) {
    if (w == 0 || h == 0) return;
    if (g_depth_tex && g_depth_w == w && g_depth_h == h) return;
    MTLTextureDescriptor *desc = [MTLTextureDescriptor
        texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float
                                     width:w
                                    height:h
                                 mipmapped:NO];
    desc.usage = MTLTextureUsageRenderTarget;
    desc.storageMode = MTLStorageModePrivate;
    g_depth_tex = [g_device newTextureWithDescriptor:desc];
    g_depth_w = w;
    g_depth_h = h;
}

bool bleed_window_init(uint32_t width, uint32_t height, const char *title) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];

        g_device = MTLCreateSystemDefaultDevice();
        if (!g_device) return false;
        g_queue = [g_device newCommandQueue];
        if (!g_queue) return false;

        NSString *src = [NSString stringWithUTF8String:kBleedShaderSource];
        NSError *err = nil;
        id<MTLLibrary> lib = [g_device newLibraryWithSource:src options:nil error:&err];
        if (!lib) {
            NSLog(@"Bleed Metal shader compile error: %@", err);
            return false;
        }

        id<MTLFunction> vs = [lib newFunctionWithName:@"bleed_vs"];
        id<MTLFunction> fs = [lib newFunctionWithName:@"bleed_fs"];

        MTLVertexDescriptor *vd = [[MTLVertexDescriptor alloc] init];
        vd.attributes[0].format = MTLVertexFormatFloat3;
        vd.attributes[0].offset = 0;
        vd.attributes[0].bufferIndex = 0;
        vd.attributes[1].format = MTLVertexFormatFloat3;
        vd.attributes[1].offset = 12;
        vd.attributes[1].bufferIndex = 0;
        vd.attributes[2].format = MTLVertexFormatFloat4;
        vd.attributes[2].offset = 24;
        vd.attributes[2].bufferIndex = 0;
        vd.layouts[0].stride = sizeof(BleedVertex);
        vd.layouts[0].stepFunction = MTLVertexStepFunctionPerVertex;

        MTLRenderPipelineDescriptor *pd = [[MTLRenderPipelineDescriptor alloc] init];
        pd.vertexFunction = vs;
        pd.fragmentFunction = fs;
        pd.vertexDescriptor = vd;
        pd.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
        pd.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;

        g_pipeline = [g_device newRenderPipelineStateWithDescriptor:pd error:&err];
        if (!g_pipeline) {
            NSLog(@"Bleed Metal pipeline error: %@", err);
            return false;
        }

        MTLDepthStencilDescriptor *dsd = [[MTLDepthStencilDescriptor alloc] init];
        dsd.depthCompareFunction = MTLCompareFunctionLess;
        dsd.depthWriteEnabled = YES;
        g_depth_state = [g_device newDepthStencilStateWithDescriptor:dsd];

        // 2D UI alpha-blended SDF/MSDF overlay pipeline
        id<MTLFunction> ui_vs = [lib newFunctionWithName:@"bleed_ui_vs"];
        id<MTLFunction> ui_fs = [lib newFunctionWithName:@"bleed_ui_fs"];
        MTLRenderPipelineDescriptor *upd = [[MTLRenderPipelineDescriptor alloc] init];
        upd.vertexFunction = ui_vs;
        upd.fragmentFunction = ui_fs;
        upd.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
        upd.colorAttachments[0].blendingEnabled = YES;
        upd.colorAttachments[0].rgbBlendOperation = MTLBlendOperationAdd;
        upd.colorAttachments[0].alphaBlendOperation = MTLBlendOperationAdd;
        upd.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
        upd.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
        upd.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne;
        upd.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
        upd.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
        g_ui_pipeline = [g_device newRenderPipelineStateWithDescriptor:upd error:&err];
        if (!g_ui_pipeline) {
            NSLog(@"Bleed Metal UI pipeline error: %@", err);
            return false;
        }

        // Pure 2D pipeline with no depth attachment for zero-overhead 2D apps.
        upd.depthAttachmentPixelFormat = MTLPixelFormatInvalid;
        g_ui_2d_pipeline = [g_device newRenderPipelineStateWithDescriptor:upd error:&err];
        if (!g_ui_2d_pipeline) {
            NSLog(@"Bleed Metal 2D UI pipeline error: %@", err);
            return false;
        }

        MTLDepthStencilDescriptor *uidsd = [[MTLDepthStencilDescriptor alloc] init];
        uidsd.depthCompareFunction = MTLCompareFunctionAlways;
        uidsd.depthWriteEnabled = NO;
        g_ui_depth_state = [g_device newDepthStencilStateWithDescriptor:uidsd];

        MTLSamplerDescriptor *sd = [[MTLSamplerDescriptor alloc] init];
        sd.minFilter = MTLSamplerMinMagFilterLinear;
        sd.magFilter = MTLSamplerMinMagFilterLinear;
        sd.sAddressMode = MTLSamplerAddressModeClampToEdge;
        sd.tAddressMode = MTLSamplerAddressModeClampToEdge;
        g_ui_sampler = [g_device newSamplerStateWithDescriptor:sd];

        // 1x1 fallback white texture until a font atlas is uploaded.
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                                                                      width:1
                                                                                     height:1
                                                                                  mipmapped:NO];
        g_ui_atlas = [g_device newTextureWithDescriptor:td];
        uint8_t white_px[4] = {255, 255, 255, 255};
        [g_ui_atlas replaceRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:0 withBytes:white_px bytesPerRow:4];

        MTLTextureDescriptor *btd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                       width:1
                                                                                      height:1
                                                                                   mipmapped:NO];
        g_backdrop_fallback = [g_device newTextureWithDescriptor:btd];
        uint8_t dark_px[4] = {24, 20, 18, 255};
        [g_backdrop_fallback replaceRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:0 withBytes:dark_px bytesPerRow:4];

        id<MTLFunction> kw_vs = [lib newFunctionWithName:@"bleed_kawase_vs"];
        id<MTLFunction> kw_down = [lib newFunctionWithName:@"bleed_kawase_down_fs"];
        id<MTLFunction> kw_up = [lib newFunctionWithName:@"bleed_kawase_up_fs"];
        MTLRenderPipelineDescriptor *kpd = [[MTLRenderPipelineDescriptor alloc] init];
        kpd.vertexFunction = kw_vs;
        kpd.fragmentFunction = kw_down;
        kpd.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
        g_kawase_down_pipeline = [g_device newRenderPipelineStateWithDescriptor:kpd error:&err];
        if (!g_kawase_down_pipeline) {
            NSLog(@"Bleed Metal Kawase down pipeline error: %@", err);
            return false;
        }
        kpd.fragmentFunction = kw_up;
        g_kawase_up_pipeline = [g_device newRenderPipelineStateWithDescriptor:kpd error:&err];
        if (!g_kawase_up_pipeline) {
            NSLog(@"Bleed Metal Kawase up pipeline error: %@", err);
            return false;
        }
        id<MTLFunction> blit_fs = [lib newFunctionWithName:@"bleed_blit_fs"];
        kpd.fragmentFunction = blit_fs;
        g_blit_pipeline = [g_device newRenderPipelineStateWithDescriptor:kpd error:&err];
        if (!g_blit_pipeline) {
            NSLog(@"Bleed Metal blit pipeline error: %@", err);
            return false;
        }

        // Default light
        memset(&g_light, 0, sizeof(g_light));
        g_light.sun_dir[0] = 0.45f; g_light.sun_dir[1] = 0.80f; g_light.sun_dir[2] = 0.35f; g_light.sun_dir[3] = 1.15f;
        g_light.sun_color[0] = 1.0f; g_light.sun_color[1] = 0.96f; g_light.sun_color[2] = 0.88f;
        g_light.sky_color[0] = 0.55f; g_light.sky_color[1] = 0.72f; g_light.sky_color[2] = 0.95f; g_light.sky_color[3] = 0.65f;
        g_light.ground_color[0] = 0.32f; g_light.ground_color[1] = 0.28f; g_light.ground_color[2] = 0.22f;
        g_light.fog_color[0] = 0.68f; g_light.fog_color[1] = 0.80f; g_light.fog_color[2] = 0.94f; g_light.fog_color[3] = 45.0f;
        g_light.fog_params[0] = 160.0f;

        NSRect rect = NSMakeRect(100, 100, width, height);
        NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                  NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable;
        g_window = [[NSWindow alloc] initWithContentRect:rect
                                               styleMask:style
                                                 backing:NSBackingStoreBuffered
                                                   defer:NO];
        g_window.releasedWhenClosed = NO;
        g_window.acceptsMouseMovedEvents = YES;
        g_meshes = [NSMutableArray array];
        g_delegate = [[BleedWindowDelegate alloc] init];
        g_window.delegate = g_delegate;
        if (title) {
            g_window.title = [NSString stringWithUTF8String:title];
        }
        g_view = [[BleedMetalView alloc] initWithFrame:rect device:g_device];
        g_window.contentView = g_view;
        [g_window makeKeyAndOrderFront:nil];
        [g_window makeFirstResponder:g_view];
        [g_view setFrameSize:g_view.frame.size];
        [NSApp activateIgnoringOtherApps:YES];
        g_should_close = false;
        g_left_down = false;
        g_right_down = false;
        g_left_click_latch = false;
        g_right_click_latch = false;
        return true;
    }
}

void bleed_window_poll(uint8_t *keys_out, size_t keys_len, float *dx_out, float *dy_out, uint8_t *buttons_out) {
    @autoreleasepool {
        NSEvent *event = nil;
        while ((event = [NSApp nextEventMatchingMask:NSEventMaskAny
                                           untilDate:nil
                                              inMode:NSDefaultRunLoopMode
                                             dequeue:YES])) {
            [NSApp sendEvent:event];
        }
        [NSApp updateWindows];
        if (keys_out) {
            size_t n = keys_len < 16 ? keys_len : 16;
            memcpy(keys_out, g_keys, n);
        }
        if (dx_out) *dx_out = g_mouse_dx;
        if (dy_out) *dy_out = g_mouse_dy;
        g_mouse_dx = 0.0f;
        g_mouse_dy = 0.0f;
        if (buttons_out) {
            *buttons_out = (uint8_t)(((g_left_down || g_left_click_latch) ? 1 : 0) | ((g_right_down || g_right_click_latch) ? 2 : 0));
        }
        g_left_click_latch = false;
        g_right_click_latch = false;
    }
}

void bleed_window_mouse_pos(float *x_out, float *y_out) {
    if (x_out) *x_out = g_mouse_x;
    if (y_out) *y_out = g_mouse_y;
}

bool bleed_window_wait_poll(double timeout_sec, uint8_t *keys_out, size_t keys_len, float *dx_out, float *dy_out, uint8_t *buttons_out) {
    @autoreleasepool {
        NSDate *limit = (timeout_sec < 0.0)
            ? [NSDate distantFuture]
            : [NSDate dateWithTimeIntervalSinceNow:timeout_sec];
        bool got_event = false;
        NSEvent *event = [NSApp nextEventMatchingMask:NSEventMaskAny
                                            untilDate:limit
                                               inMode:NSDefaultRunLoopMode
                                              dequeue:YES];
        if (event) {
            got_event = true;
            [NSApp sendEvent:event];
            while ((event = [NSApp nextEventMatchingMask:NSEventMaskAny
                                               untilDate:nil
                                                  inMode:NSDefaultRunLoopMode
                                                 dequeue:YES])) {
                [NSApp sendEvent:event];
            }
            [NSApp updateWindows];
        }
        if (keys_out) {
            size_t n = keys_len < 16 ? keys_len : 16;
            memcpy(keys_out, g_keys, n);
        }
        if (dx_out) *dx_out = g_mouse_dx;
        if (dy_out) *dy_out = g_mouse_dy;
        g_mouse_dx = 0.0f;
        g_mouse_dy = 0.0f;
        if (buttons_out) {
            *buttons_out = (uint8_t)(((g_left_down || g_left_click_latch) ? 1 : 0) | ((g_right_down || g_right_click_latch) ? 2 : 0));
        }
        g_left_click_latch = false;
        g_right_click_latch = false;
        return got_event || g_should_close || g_resized;
    }
}

bool bleed_window_take_resized(void) {
    bool was = g_resized;
    g_resized = false;
    return was;
}

uint32_t bleed_window_width(void) {
    if (!g_view) return 0;
    return (uint32_t)g_view.metalLayer.drawableSize.width;
}

uint32_t bleed_window_height(void) {
    if (!g_view) return 0;
    return (uint32_t)g_view.metalLayer.drawableSize.height;
}

bool bleed_window_should_close(void) {
    return g_should_close;
}

void bleed_window_set_title(const char *title) {
    if (!g_window || !title) return;
    @autoreleasepool {
        g_window.title = [NSString stringWithUTF8String:title];
    }
}

void bleed_window_shutdown(void) {
    @autoreleasepool {
        g_curr_enc = nil;
        g_curr_cmd = nil;
        g_curr_drawable = nil;
        if (g_meshes) {
            [g_meshes removeAllObjects];
            g_meshes = nil;
        }
        g_depth_tex = nil;
        for (int i = 0; i < BLEED_MAX_UI_LAYERS; i++) {
            g_ui_layer_bufs[i] = nil;
            g_ui_layer_counts[i] = 0;
        }
        for (int i = 0; i < BLEED_MAX_IMAGES; i++) {
            g_images[i].tex = nil;
            g_images[i].width = 0;
            g_images[i].height = 0;
            atomic_store(&g_images[i].state, 0);
        }
        g_bound_ui_image = 0;
        g_left_down = false;
        g_right_down = false;
        g_left_click_latch = false;
        g_right_click_latch = false;
        g_ui_atlas = nil;
        g_backdrop_fallback = nil;
        g_scene_tex = nil;
        g_scene_w = 0;
        g_scene_h = 0;
        g_blur_half = nil;
        g_blur_quarter = nil;
        g_blur_w = 0;
        g_blur_h = 0;
        g_kawase_down_pipeline = nil;
        g_kawase_up_pipeline = nil;
        g_blit_pipeline = nil;
        g_ui_sampler = nil;
        g_ui_2d_pipeline = nil;
        g_ui_pipeline = nil;
        g_ui_depth_state = nil;
        g_pipeline = nil;
        g_depth_state = nil;
        g_queue = nil;
        g_device = nil;
        if (g_window) {
            g_window.delegate = nil;
            if (!g_should_close) {
                [g_window orderOut:nil];
                [g_window close];
            }
            g_window = nil;
        }
        g_view = nil;
        g_delegate = nil;
    }
}

uint64_t bleed_metal_upload_mesh(const BleedVertex *verts, size_t vlen, const uint32_t *indices, size_t ilen) {
    if (!g_device || !g_meshes || !verts || !indices || vlen == 0 || ilen == 0) return 0;
    @autoreleasepool {
        id<MTLBuffer> vbuf = [g_device newBufferWithBytes:verts
                                                   length:vlen * sizeof(BleedVertex)
                                                  options:MTLResourceStorageModeShared];
        id<MTLBuffer> ibuf = [g_device newBufferWithBytes:indices
                                                   length:ilen * sizeof(uint32_t)
                                                  options:MTLResourceStorageModeShared];
        if (!vbuf || !ibuf) return 0;
        BleedGpuMesh *m = [[BleedGpuMesh alloc] init];
        m.vbuf = vbuf;
        m.ibuf = ibuf;
        m.indexCount = (NSUInteger)ilen;
        [g_meshes addObject:m];
        return (uint64_t)g_meshes.count; // 1-based ID (0 = invalid)
    }
}

void bleed_metal_set_light(const BleedLight *light) {
    if (!light) return;
    g_light = *light;
}

static void ensure_scene_texture(NSUInteger w, NSUInteger h) {
    if (w == 0 || h == 0) return;
    if (g_scene_tex && g_scene_w == w && g_scene_h == h) return;
    MTLTextureDescriptor *sd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                  width:w
                                                                                 height:h
                                                                              mipmapped:NO];
    sd.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    sd.storageMode = MTLStorageModePrivate;
    g_scene_tex = [g_device newTextureWithDescriptor:sd];
    g_scene_w = w;
    g_scene_h = h;
}

void bleed_metal_begin_frame(const float *view_proj_16, float cam_x, float cam_y, float cam_z) {
    if (!g_view || !g_queue || !g_pipeline || !view_proj_16) return;
    @autoreleasepool {
        CGSize ds = g_view.metalLayer.drawableSize;
        if (ds.width < 1 || ds.height < 1) return;
        ensure_depth_texture((NSUInteger)ds.width, (NSUInteger)ds.height);
        ensure_scene_texture((NSUInteger)ds.width, (NSUInteger)ds.height);

        g_curr_drawable = [g_view.metalLayer nextDrawable];
        if (!g_curr_drawable) return;

        g_curr_cmd = [g_queue commandBuffer];
        MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
        rpd.colorAttachments[0].texture = g_scene_tex;
        rpd.colorAttachments[0].loadAction = MTLLoadActionClear;
        rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
        rpd.colorAttachments[0].clearColor = MTLClearColorMake(
            g_light.fog_color[0], g_light.fog_color[1], g_light.fog_color[2], 1.0);
        rpd.depthAttachment.texture = g_depth_tex;
        rpd.depthAttachment.loadAction = MTLLoadActionClear;
        rpd.depthAttachment.storeAction = MTLStoreActionDontCare;
        rpd.depthAttachment.clearDepth = 1.0;

        g_curr_enc = [g_curr_cmd renderCommandEncoderWithDescriptor:rpd];
        g_in_2d_frame = false;
        g_3d_uses_scene_tex = true;
        g_3d_blitted = false;
        g_scissor_empty = false;
        g_clip_radius = 0.0f;
        [g_curr_enc setRenderPipelineState:g_pipeline];
        [g_curr_enc setDepthStencilState:g_depth_state];
        [g_curr_enc setCullMode:MTLCullModeBack];
        [g_curr_enc setFrontFacingWinding:MTLWindingCounterClockwise];

        memcpy(&g_frame_uniforms.view_proj, view_proj_16, sizeof(simd_float4x4));
        g_frame_uniforms.cam_pos = simd_make_float4(cam_x, cam_y, cam_z, 1.0f);
        g_frame_uniforms.light = g_light;
        [g_curr_enc setVertexBytes:&g_frame_uniforms length:sizeof(g_frame_uniforms) atIndex:1];
        [g_curr_enc setFragmentBytes:&g_frame_uniforms length:sizeof(g_frame_uniforms) atIndex:1];
    }
}

void bleed_metal_submit(uint64_t mesh_id, const float *model_16, float r, float g, float b, float a) {
    if (!g_curr_enc || !g_meshes || !model_16 || mesh_id == 0 || mesh_id > g_meshes.count) return;
    BleedGpuMesh *m = g_meshes[(NSUInteger)(mesh_id - 1)];
    BleedDrawUniforms du;
    memcpy(&du.model, model_16, sizeof(simd_float4x4));
    du.tint = simd_make_float4(r, g, b, a);
    [g_curr_enc setVertexBuffer:m.vbuf offset:0 atIndex:0];
    [g_curr_enc setVertexBytes:&du length:sizeof(du) atIndex:2];
    [g_curr_enc drawIndexedPrimitives:MTLPrimitiveTypeTriangle
                           indexCount:m.indexCount
                            indexType:MTLIndexTypeUInt32
                          indexBuffer:m.ibuf
                    indexBufferOffset:0];
}

void bleed_metal_end_frame(void) {
    if (!g_curr_enc || !g_curr_cmd || !g_curr_drawable) return;
    @autoreleasepool {
        [g_curr_enc endEncoding];
        if (g_3d_uses_scene_tex && !g_3d_blitted && g_scene_tex && g_blit_pipeline) {
            MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
            rpd.colorAttachments[0].texture = g_curr_drawable.texture;
            rpd.colorAttachments[0].loadAction = MTLLoadActionDontCare;
            rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
            id<MTLRenderCommandEncoder> blit = [g_curr_cmd renderCommandEncoderWithDescriptor:rpd];
            [blit setRenderPipelineState:g_blit_pipeline];
            [blit setFragmentTexture:g_scene_tex atIndex:0];
            [blit setFragmentSamplerState:g_ui_sampler atIndex:0];
            [blit drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
            [blit endEncoding];
        }
        if (g_input_pending) {
            double input_ts = g_last_input_ts;
            g_input_pending = false;
            g_last_cpu_latency_ms = (float)((CACurrentMediaTime() - input_ts) * 1000.0);
            [g_curr_cmd addCompletedHandler:^(id<MTLCommandBuffer> cb) {
                (void)cb;
                g_last_gpu_latency_ms = (float)((CACurrentMediaTime() - input_ts) * 1000.0);
            }];
        }
        [g_curr_cmd presentDrawable:g_curr_drawable];
        [g_curr_cmd commit];
        g_curr_enc = nil;
        g_curr_cmd = nil;
        g_curr_drawable = nil;
        g_in_2d_frame = false;
        g_3d_uses_scene_tex = false;
        g_3d_blitted = false;
    }
}

void bleed_metal_latency_ms(float *cpu_ms, float *gpu_ms) {
    if (cpu_ms) *cpu_ms = g_last_cpu_latency_ms;
    if (gpu_ms) *gpu_ms = g_last_gpu_latency_ms;
}

void bleed_metal_begin_2d_frame(float r, float g, float b) {
    if (!g_view || !g_queue || !g_ui_2d_pipeline || !g_ui_atlas) return;
    @autoreleasepool {
        CGSize ds = g_view.metalLayer.drawableSize;
        if (ds.width < 1 || ds.height < 1) return;

        g_curr_drawable = [g_view.metalLayer nextDrawable];
        if (!g_curr_drawable) return;

        g_curr_cmd = [g_queue commandBuffer];
        MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
        rpd.colorAttachments[0].texture = g_curr_drawable.texture;
        rpd.colorAttachments[0].loadAction = MTLLoadActionClear;
        rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
        rpd.colorAttachments[0].clearColor = MTLClearColorMake(r, g, b, 1.0);

        g_curr_enc = [g_curr_cmd renderCommandEncoderWithDescriptor:rpd];
        g_in_2d_frame = true;
        g_scissor_empty = false;
        g_clip_radius = 0.0f;

        BleedUiUniforms uni = fill_ui_uniforms((float)ds.width, (float)ds.height);

        [g_curr_enc setRenderPipelineState:g_ui_2d_pipeline];
        [g_curr_enc setCullMode:MTLCullModeNone];
        [g_curr_enc setVertexBytes:&uni length:sizeof(uni) atIndex:1];
        [g_curr_enc setFragmentBytes:&uni length:sizeof(uni) atIndex:1];
        [g_curr_enc setFragmentTexture:g_ui_atlas atIndex:0];
        [g_curr_enc setFragmentTexture:(g_blur_half ? g_blur_half : g_backdrop_fallback) atIndex:1];
        [g_curr_enc setFragmentTexture:current_ui_image_tex() atIndex:2];
        [g_curr_enc setFragmentSamplerState:g_ui_sampler atIndex:0];
    }
}

typedef struct {
    float texel_x;
    float texel_y;
    float offset;
    float pad;
} BleedKawaseParams;

static void ensure_blur_textures(NSUInteger w, NSUInteger h) {
    NSUInteger hw = w > 2 ? w / 2 : 1;
    NSUInteger hh = h > 2 ? h / 2 : 1;
    if (g_blur_half && g_blur_quarter && g_blur_w == hw && g_blur_h == hh) return;
    NSUInteger qw = hw > 2 ? hw / 2 : 1;
    NSUInteger qh = hh > 2 ? hh / 2 : 1;

    MTLTextureDescriptor *hd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                  width:hw
                                                                                 height:hh
                                                                              mipmapped:NO];
    hd.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    hd.storageMode = MTLStorageModePrivate;
    g_blur_half = [g_device newTextureWithDescriptor:hd];

    MTLTextureDescriptor *qd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                  width:qw
                                                                                 height:qh
                                                                              mipmapped:NO];
    qd.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    qd.storageMode = MTLStorageModePrivate;
    g_blur_quarter = [g_device newTextureWithDescriptor:qd];

    g_blur_w = hw;
    g_blur_h = hh;
}

static void run_kawase_pass(id<MTLTexture> src, id<MTLTexture> dst, id<MTLRenderPipelineState> pipe, float offset) {
    MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
    rpd.colorAttachments[0].texture = dst;
    rpd.colorAttachments[0].loadAction = MTLLoadActionDontCare;
    rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> enc = [g_curr_cmd renderCommandEncoderWithDescriptor:rpd];
    BleedKawaseParams kp;
    kp.texel_x = 1.0f / (float)src.width;
    kp.texel_y = 1.0f / (float)src.height;
    kp.offset = offset;
    kp.pad = 0.0f;
    [enc setRenderPipelineState:pipe];
    [enc setFragmentTexture:src atIndex:0];
    [enc setFragmentSamplerState:g_ui_sampler atIndex:0];
    [enc setFragmentBytes:&kp length:sizeof(kp) atIndex:0];
    [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [enc endEncoding];
}

void bleed_metal_bake_2d_backdrop(uint32_t slot, float r, float g, float b) {
    if (!g_view || !g_queue || !g_ui_2d_pipeline || !g_kawase_down_pipeline || !g_kawase_up_pipeline) return;
    if (slot >= BLEED_MAX_UI_LAYERS) return;
    id<MTLBuffer> buf = g_ui_layer_bufs[slot];
    NSUInteger count = g_ui_layer_counts[slot];
    if (!buf || count == 0) return;

    @autoreleasepool {
        CGSize ds = g_view.metalLayer.drawableSize;
        if (ds.width < 1 || ds.height < 1) return;
        ensure_blur_textures((NSUInteger)ds.width, (NSUInteger)ds.height);
        if (!g_blur_half || !g_blur_quarter) return;

        id<MTLCommandBuffer> cmd = [g_queue commandBuffer];
        MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
        rpd.colorAttachments[0].texture = g_blur_half;
        rpd.colorAttachments[0].loadAction = MTLLoadActionClear;
        rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
        rpd.colorAttachments[0].clearColor = MTLClearColorMake(r, g, b, 1.0);
        id<MTLRenderCommandEncoder> enc = [cmd renderCommandEncoderWithDescriptor:rpd];
        BleedUiUniforms uni = fill_ui_uniforms((float)ds.width, (float)ds.height);
        uni.clip_radius = 0.0f;
        [enc setRenderPipelineState:g_ui_2d_pipeline];
        [enc setCullMode:MTLCullModeNone];
        [enc setVertexBuffer:buf offset:0 atIndex:0];
        [enc setVertexBytes:&uni length:sizeof(uni) atIndex:1];
        [enc setFragmentBytes:&uni length:sizeof(uni) atIndex:1];
        [enc setFragmentTexture:g_ui_atlas atIndex:0];
        [enc setFragmentTexture:g_backdrop_fallback atIndex:1];
        [enc setFragmentTexture:current_ui_image_tex() atIndex:2];
        [enc setFragmentSamplerState:g_ui_sampler atIndex:0];
        [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6 instanceCount:count];
        [enc endEncoding];

        // 2-pass Kawase blur directly on half/quarter private targets (cached until backdrop changes).
        MTLRenderPassDescriptor *dp = [MTLRenderPassDescriptor renderPassDescriptor];
        dp.colorAttachments[0].texture = g_blur_quarter;
        dp.colorAttachments[0].loadAction = MTLLoadActionDontCare;
        dp.colorAttachments[0].storeAction = MTLStoreActionStore;
        id<MTLRenderCommandEncoder> denc = [cmd renderCommandEncoderWithDescriptor:dp];
        BleedKawaseParams kp1;
        kp1.texel_x = 1.0f / (float)g_blur_half.width;
        kp1.texel_y = 1.0f / (float)g_blur_half.height;
        kp1.offset = 2.0f;
        kp1.pad = 0.0f;
        [denc setRenderPipelineState:g_kawase_down_pipeline];
        [denc setFragmentTexture:g_blur_half atIndex:0];
        [denc setFragmentSamplerState:g_ui_sampler atIndex:0];
        [denc setFragmentBytes:&kp1 length:sizeof(kp1) atIndex:0];
        [denc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [denc endEncoding];

        MTLRenderPassDescriptor *up = [MTLRenderPassDescriptor renderPassDescriptor];
        up.colorAttachments[0].texture = g_blur_half;
        up.colorAttachments[0].loadAction = MTLLoadActionDontCare;
        up.colorAttachments[0].storeAction = MTLStoreActionStore;
        id<MTLRenderCommandEncoder> uenc = [cmd renderCommandEncoderWithDescriptor:up];
        BleedKawaseParams kp2;
        kp2.texel_x = 1.0f / (float)g_blur_quarter.width;
        kp2.texel_y = 1.0f / (float)g_blur_quarter.height;
        kp2.offset = 2.5f;
        kp2.pad = 0.0f;
        [uenc setRenderPipelineState:g_kawase_up_pipeline];
        [uenc setFragmentTexture:g_blur_quarter atIndex:0];
        [uenc setFragmentSamplerState:g_ui_sampler atIndex:0];
        [uenc setFragmentBytes:&kp2 length:sizeof(kp2) atIndex:0];
        [uenc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [uenc endEncoding];

        [cmd commit];
    }
}

void bleed_metal_capture_backdrop(void) {
    if (!g_curr_enc || !g_curr_cmd || !g_curr_drawable || !g_kawase_down_pipeline || !g_kawase_up_pipeline) return;
    @autoreleasepool {
        id<MTLTexture> fb = g_curr_drawable.texture;
        id<MTLTexture> src = (!g_in_2d_frame && g_scene_tex) ? g_scene_tex : fb;
        ensure_blur_textures(src.width, src.height);
        if (!g_blur_half || !g_blur_quarter) return;

        [g_curr_enc endEncoding];
        run_kawase_pass(src, g_blur_half, g_kawase_down_pipeline, 1.5f);
        run_kawase_pass(g_blur_half, g_blur_quarter, g_kawase_down_pipeline, 2.0f);
        run_kawase_pass(g_blur_quarter, g_blur_half, g_kawase_up_pipeline, 2.0f);

        if (!g_in_2d_frame && g_scene_tex && g_blit_pipeline) {
            // Blit offscreen private scene onto compressed swapchain (zero reload!)
            MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
            rpd.colorAttachments[0].texture = fb;
            rpd.colorAttachments[0].loadAction = MTLLoadActionDontCare;
            rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
            g_curr_enc = [g_curr_cmd renderCommandEncoderWithDescriptor:rpd];
            [g_curr_enc setRenderPipelineState:g_blit_pipeline];
            [g_curr_enc setFragmentTexture:g_scene_tex atIndex:0];
            [g_curr_enc setFragmentSamplerState:g_ui_sampler atIndex:0];
            [g_curr_enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
            g_3d_blitted = true;

            BleedUiUniforms uni = fill_ui_uniforms((float)fb.width, (float)fb.height);
            [g_curr_enc setRenderPipelineState:g_ui_2d_pipeline];
            [g_curr_enc setCullMode:MTLCullModeNone];
            [g_curr_enc setVertexBytes:&uni length:sizeof(uni) atIndex:1];
            [g_curr_enc setFragmentBytes:&uni length:sizeof(uni) atIndex:1];
            [g_curr_enc setFragmentTexture:g_ui_atlas atIndex:0];
            [g_curr_enc setFragmentTexture:g_blur_half atIndex:1];
            [g_curr_enc setFragmentTexture:current_ui_image_tex() atIndex:2];
            [g_curr_enc setFragmentSamplerState:g_ui_sampler atIndex:0];
            return;
        }

        MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
        rpd.colorAttachments[0].texture = fb;
        rpd.colorAttachments[0].loadAction = MTLLoadActionLoad;
        rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
        g_curr_enc = [g_curr_cmd renderCommandEncoderWithDescriptor:rpd];

        BleedUiUniforms uni = fill_ui_uniforms((float)fb.width, (float)fb.height);
        [g_curr_enc setRenderPipelineState:g_ui_2d_pipeline];
        [g_curr_enc setCullMode:MTLCullModeNone];
        [g_curr_enc setVertexBytes:&uni length:sizeof(uni) atIndex:1];
        [g_curr_enc setFragmentBytes:&uni length:sizeof(uni) atIndex:1];
        [g_curr_enc setFragmentTexture:g_ui_atlas atIndex:0];
        [g_curr_enc setFragmentTexture:g_blur_half atIndex:1];
        [g_curr_enc setFragmentTexture:current_ui_image_tex() atIndex:2];
        [g_curr_enc setFragmentSamplerState:g_ui_sampler atIndex:0];
    }
}

void bleed_metal_upload_ui_layer(uint32_t slot, const BleedUiQuad *quads, size_t count) {
    if (!g_device || slot >= BLEED_MAX_UI_LAYERS) return;
    if (!quads || count == 0) {
        g_ui_layer_bufs[slot] = nil;
        g_ui_layer_counts[slot] = 0;
        return;
    }
    @autoreleasepool {
        size_t bytes = count * sizeof(BleedUiQuad);
        id<MTLBuffer> buf = [g_device newBufferWithBytes:quads
                                                  length:bytes
                                                 options:MTLResourceStorageModeShared];
        if (!buf) return;
        g_ui_layer_bufs[slot] = buf;
        g_ui_layer_counts[slot] = (NSUInteger)count;
    }
}

void bleed_metal_set_rounded_clip(float x, float y, float w, float h, float radius) {
    if (!g_curr_enc || !g_curr_drawable) return;
    NSUInteger fb_w = g_curr_drawable.texture.width;
    NSUInteger fb_h = g_curr_drawable.texture.height;
    float x0 = x < 0.0f ? 0.0f : x;
    float y0 = y < 0.0f ? 0.0f : y;
    float x1 = x + w;
    float y1 = y + h;
    if (x1 > (float)fb_w) x1 = (float)fb_w;
    if (y1 > (float)fb_h) y1 = (float)fb_h;
    if (x1 <= x0 || y1 <= y0) {
        g_scissor_empty = true;
        return;
    }
    g_scissor_empty = false;
    g_clip_x = x;
    g_clip_y = y;
    g_clip_w = w;
    g_clip_h = h;
    g_clip_radius = radius > 0.0f ? radius : 0.0f;
    MTLScissorRect sr;
    sr.x = (NSUInteger)x0;
    sr.y = (NSUInteger)y0;
    sr.width = (NSUInteger)(x1 - x0);
    sr.height = (NSUInteger)(y1 - y0);
    if (sr.x + sr.width > fb_w) sr.width = fb_w - sr.x;
    if (sr.y + sr.height > fb_h) sr.height = fb_h - sr.y;
    if (sr.width == 0 || sr.height == 0) {
        g_scissor_empty = true;
        return;
    }
    [g_curr_enc setScissorRect:sr];
    BleedUiUniforms uni = fill_ui_uniforms((float)fb_w, (float)fb_h);
    [g_curr_enc setVertexBytes:&uni length:sizeof(uni) atIndex:1];
    [g_curr_enc setFragmentBytes:&uni length:sizeof(uni) atIndex:1];
}

void bleed_metal_set_scissor(float x, float y, float w, float h) {
    bleed_metal_set_rounded_clip(x, y, w, h, 0.0f);
}

void bleed_metal_reset_scissor(void) {
    if (!g_curr_enc || !g_curr_drawable) return;
    NSUInteger fb_w = g_curr_drawable.texture.width;
    NSUInteger fb_h = g_curr_drawable.texture.height;
    g_scissor_empty = false;
    g_clip_radius = 0.0f;
    MTLScissorRect sr;
    sr.x = 0;
    sr.y = 0;
    sr.width = fb_w;
    sr.height = fb_h;
    [g_curr_enc setScissorRect:sr];
    BleedUiUniforms uni = fill_ui_uniforms((float)fb_w, (float)fb_h);
    [g_curr_enc setVertexBytes:&uni length:sizeof(uni) atIndex:1];
    [g_curr_enc setFragmentBytes:&uni length:sizeof(uni) atIndex:1];
}

void bleed_metal_draw_ui_layer(uint32_t slot) {
    if (!g_curr_enc || g_scissor_empty || slot >= BLEED_MAX_UI_LAYERS) return;
    id<MTLBuffer> buf = g_ui_layer_bufs[slot];
    NSUInteger count = g_ui_layer_counts[slot];
    if (!buf || count == 0) return;
    if (!g_in_2d_frame) {
        CGSize ds = g_view.metalLayer.drawableSize;
        BleedUiUniforms uni = fill_ui_uniforms((float)ds.width, (float)ds.height);
        [g_curr_enc setRenderPipelineState:((g_in_2d_frame || g_3d_blitted) ? g_ui_2d_pipeline : g_ui_pipeline)];
        if (!g_in_2d_frame && !g_3d_blitted) {
            [g_curr_enc setDepthStencilState:g_ui_depth_state];
        }
        [g_curr_enc setCullMode:MTLCullModeNone];
        [g_curr_enc setVertexBytes:&uni length:sizeof(uni) atIndex:1];
        [g_curr_enc setFragmentBytes:&uni length:sizeof(uni) atIndex:1];
        [g_curr_enc setFragmentTexture:g_ui_atlas atIndex:0];
        [g_curr_enc setFragmentTexture:(g_blur_half ? g_blur_half : g_backdrop_fallback) atIndex:1];
        [g_curr_enc setFragmentTexture:current_ui_image_tex() atIndex:2];
        [g_curr_enc setFragmentSamplerState:g_ui_sampler atIndex:0];
    }
    [g_curr_enc setVertexBuffer:buf offset:0 atIndex:0];
    [g_curr_enc drawPrimitives:MTLPrimitiveTypeTriangle
                   vertexStart:0
                   vertexCount:6
                 instanceCount:count];
}

void bleed_metal_upload_ui_atlas(uint32_t w, uint32_t h, const uint8_t *rgba, size_t len) {
    if (!g_device || !rgba || w == 0 || h == 0 || len < (size_t)w * (size_t)h * 4u) return;
    @autoreleasepool {
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                                                                      width:w
                                                                                     height:h
                                                                                  mipmapped:NO];
        td.usage = MTLTextureUsageShaderRead;
        id<MTLTexture> tex = [g_device newTextureWithDescriptor:td];
        if (!tex) return;
        [tex replaceRegion:MTLRegionMake2D(0, 0, w, h)
               mipmapLevel:0
                 withBytes:rgba
               bytesPerRow:(NSUInteger)w * 4u];
        g_ui_atlas = tex;
    }
}

void bleed_metal_submit_ui(const BleedUiQuad *quads, size_t count) {
    if (!g_curr_enc || g_scissor_empty || !g_ui_pipeline || !g_ui_atlas || !quads || count == 0) return;
    CGSize ds = g_view.metalLayer.drawableSize;
    if (ds.width < 1 || ds.height < 1) return;
    @autoreleasepool {
        size_t bytes = count * sizeof(BleedUiQuad);
        id<MTLBuffer> qbuf = [g_device newBufferWithBytes:quads
                                                   length:bytes
                                                  options:MTLResourceStorageModeShared];
        if (!qbuf) return;
        BleedUiUniforms uni = fill_ui_uniforms((float)ds.width, (float)ds.height);

        [g_curr_enc setRenderPipelineState:((g_in_2d_frame || g_3d_blitted) ? g_ui_2d_pipeline : g_ui_pipeline)];
        if (!g_in_2d_frame && !g_3d_blitted) {
            [g_curr_enc setDepthStencilState:g_ui_depth_state];
        }
        [g_curr_enc setCullMode:MTLCullModeNone];
        [g_curr_enc setVertexBuffer:qbuf offset:0 atIndex:0];
        [g_curr_enc setVertexBytes:&uni length:sizeof(uni) atIndex:1];
        [g_curr_enc setFragmentBytes:&uni length:sizeof(uni) atIndex:1];
        [g_curr_enc setFragmentTexture:g_ui_atlas atIndex:0];
        [g_curr_enc setFragmentTexture:(g_blur_half ? g_blur_half : g_backdrop_fallback) atIndex:1];
        [g_curr_enc setFragmentTexture:current_ui_image_tex() atIndex:2];
        [g_curr_enc setFragmentSamplerState:g_ui_sampler atIndex:0];
        [g_curr_enc drawPrimitives:MTLPrimitiveTypeTriangle
                       vertexStart:0
                       vertexCount:6
                     instanceCount:(NSUInteger)count];
    }
}

uint32_t bleed_metal_upload_image_rgba(uint32_t w, uint32_t h, const uint8_t *rgba, size_t len) {
    if (!g_device || !rgba || w == 0 || h == 0 || len < (size_t)w * (size_t)h * 4u) return 0;
    uint32_t slot_id = alloc_image_slot();
    @autoreleasepool {
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                                                                      width:w
                                                                                     height:h
                                                                                  mipmapped:NO];
        td.usage = MTLTextureUsageShaderRead;
        id<MTLTexture> tex = [g_device newTextureWithDescriptor:td];
        if (!tex) return 0;
        [tex replaceRegion:MTLRegionMake2D(0, 0, w, h)
               mipmapLevel:0
                 withBytes:rgba
               bytesPerRow:(NSUInteger)w * 4u];
        g_images[slot_id].tex = tex;
        g_images[slot_id].width = w;
        g_images[slot_id].height = h;
        atomic_store(&g_images[slot_id].state, 2);
        return slot_id;
    }
}

uint32_t bleed_metal_load_image_async(const char *path) {
    if (!g_device || !path || path[0] == '\0') return 0;
    uint32_t slot_id = alloc_image_slot();
    g_images[slot_id].tex = nil;
    g_images[slot_id].width = 0;
    g_images[slot_id].height = 0;
    atomic_store(&g_images[slot_id].state, 1);

    NSString *nsPath = [NSString stringWithUTF8String:path];
    id<MTLDevice> dev = g_device;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            NSImage *nsImg = [[NSImage alloc] initWithContentsOfFile:nsPath];
            if (!nsImg) {
                atomic_store(&g_images[slot_id].state, 3);
                return;
            }
            NSRect rect = NSMakeRect(0, 0, nsImg.size.width, nsImg.size.height);
            CGImageRef cgImg = [nsImg CGImageForProposedRect:&rect context:nil hints:nil];
            if (!cgImg) {
                atomic_store(&g_images[slot_id].state, 3);
                return;
            }
            size_t w = CGImageGetWidth(cgImg);
            size_t h = CGImageGetHeight(cgImg);
            if (w == 0 || h == 0) {
                atomic_store(&g_images[slot_id].state, 3);
                return;
            }
            size_t bytes = w * h * 4u;
            uint8_t *rgba = (uint8_t *)calloc(bytes, 1);
            if (!rgba) {
                atomic_store(&g_images[slot_id].state, 3);
                return;
            }
            CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
            CGContextRef ctx = CGBitmapContextCreate(
                rgba, w, h, 8, w * 4u, cs,
                (CGBitmapInfo)(kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big)
            );
            CGColorSpaceRelease(cs);
            if (!ctx) {
                free(rgba);
                atomic_store(&g_images[slot_id].state, 3);
                return;
            }
            CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)w, (CGFloat)h), cgImg);
            CGContextRelease(ctx);

            // Unpremultiply RGB so straight-alpha blending matches UI quads.
            for (size_t i = 0; i < w * h; i++) {
                uint8_t a = rgba[i * 4u + 3u];
                if (a > 0 && a < 255) {
                    rgba[i * 4u + 0u] = (uint8_t)((uint32_t)rgba[i * 4u + 0u] * 255u / a);
                    rgba[i * 4u + 1u] = (uint8_t)((uint32_t)rgba[i * 4u + 1u] * 255u / a);
                    rgba[i * 4u + 2u] = (uint8_t)((uint32_t)rgba[i * 4u + 2u] * 255u / a);
                }
            }

            MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                                                                          width:w
                                                                                         height:h
                                                                                      mipmapped:NO];
            td.usage = MTLTextureUsageShaderRead;
            id<MTLTexture> tex = [dev newTextureWithDescriptor:td];
            if (!tex) {
                free(rgba);
                atomic_store(&g_images[slot_id].state, 3);
                return;
            }
            [tex replaceRegion:MTLRegionMake2D(0, 0, w, h)
                   mipmapLevel:0
                     withBytes:rgba
                   bytesPerRow:w * 4u];
            free(rgba);

            g_images[slot_id].tex = tex;
            g_images[slot_id].width = (uint32_t)w;
            g_images[slot_id].height = (uint32_t)h;
            atomic_store(&g_images[slot_id].state, 2);
        }
    });
    return slot_id;
}

uint32_t bleed_metal_image_status(uint32_t slot_id, uint32_t *out_w, uint32_t *out_h) {
    if (slot_id == 0 || slot_id >= BLEED_MAX_IMAGES) {
        if (out_w) *out_w = 0;
        if (out_h) *out_h = 0;
        return 0;
    }
    uint32_t st = atomic_load(&g_images[slot_id].state);
    if (st == 2) {
        if (out_w) *out_w = g_images[slot_id].width;
        if (out_h) *out_h = g_images[slot_id].height;
    } else {
        if (out_w) *out_w = 0;
        if (out_h) *out_h = 0;
    }
    return st;
}

void bleed_metal_bind_ui_image(uint32_t slot_id) {
    g_bound_ui_image = slot_id;
}
