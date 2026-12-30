#import <CoreGraphics/CoreGraphics.h>
#import <CoreText/CoreText.h>
#import <Foundation/Foundation.h>
#include <math.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

extern void bleed_metal_upload_ui_atlas(uint32_t w, uint32_t h, const uint8_t *rgba, size_t len);

typedef struct {
    float u0;
    float v0;
    float u1;
    float v1;
    float advance;
} BleedGlyphMetrics;

static const float BLEED_EDT_INF = 1e20f;

// 1D squared Euclidean distance transform (Felzenszwalb & Huttenlocher).
static void edt_1d(const float *f, float *d, int *v, float *z, int n) {
    int k = 0;
    v[0] = 0;
    z[0] = -BLEED_EDT_INF;
    z[1] = BLEED_EDT_INF;
    for (int q = 1; q < n; q++) {
        float s = ((f[q] + (float)(q * q)) - (f[v[k]] + (float)(v[k] * v[k]))) / (float)(2 * q - 2 * v[k]);
        while (s <= z[k]) {
            k--;
            s = ((f[q] + (float)(q * q)) - (f[v[k]] + (float)(v[k] * v[k]))) / (float)(2 * q - 2 * v[k]);
        }
        k++;
        v[k] = q;
        z[k] = s;
        z[k + 1] = BLEED_EDT_INF;
    }
    k = 0;
    for (int q = 0; q < n; q++) {
        while (z[k + 1] < (float)q) {
            k++;
        }
        float dx = (float)(q - v[k]);
        d[q] = dx * dx + f[v[k]];
    }
}

// 2D separable squared Euclidean distance transform on a w x h grid.
static void edt_2d(float *grid, int w, int h, float *f, float *d, int *v, float *z) {
    // Transform along columns
    for (int x = 0; x < w; x++) {
        for (int y = 0; y < h; y++) {
            f[y] = grid[y * w + x];
        }
        edt_1d(f, d, v, z, h);
        for (int y = 0; y < h; y++) {
            grid[y * w + x] = d[y];
        }
    }
    // Transform along rows
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            f[x] = grid[y * w + x];
        }
        edt_1d(f, d, v, z, w);
        for (int x = 0; x < w; x++) {
            grid[y * w + x] = d[x];
        }
    }
}

bool bleed_metal_load_ttf_sdf(
    const char *path,
    BleedGlyphMetrics *glyphs_out,
    size_t glyphs_len,
    uint32_t *out_w,
    uint32_t *out_h
) {
    if (!path || !glyphs_out || glyphs_len < 95) return false;

    CGDataProviderRef provider = CGDataProviderCreateWithFilename(path);
    if (!provider) return false;

    CGFontRef cg_font = CGFontCreateWithDataProvider(provider);
    CGDataProviderRelease(provider);
    if (!cg_font) return false;

    const CGFloat font_px = 48.0;
    CTFontRef base_font = CTFontCreateWithGraphicsFont(cg_font, font_px, NULL, NULL);
    CGFontRelease(cg_font);
    if (!base_font) return false;

    // Select Medium weight (wght = 500) for variable fonts like Red Hat Mono so stems stay solid at 1x.
    CTFontRef ct_font = base_font;
    CTFontDescriptorRef base_desc = CTFontCopyFontDescriptor(base_font);
    if (base_desc) {
        NSNumber *wght_tag = @(0x77676874); // 'wght'
        CTFontDescriptorRef var_desc = CTFontDescriptorCreateCopyWithVariation(base_desc, (__bridge CFNumberRef)wght_tag, 500.0);
        CFRelease(base_desc);
        if (var_desc) {
            CTFontRef var_font = CTFontCreateCopyWithAttributes(base_font, font_px, NULL, var_desc);
            CFRelease(var_desc);
            if (var_font) {
                CFRelease(base_font);
                ct_font = var_font;
            }
        }
    }

    const int cols = 16;
    const int rows = 8;
    const int cell = 64;
    const int atlas_w = cols * cell; // 1024
    const int atlas_h = rows * cell; // 512
    const float spread = 6.0f;
    const int first_ascii = 32;
    const int glyph_count = 95;

    size_t atlas_bytes = (size_t)atlas_w * (size_t)atlas_h * 4u;
    uint8_t *atlas_rgba = (uint8_t *)calloc(atlas_bytes, 1);
    uint8_t *cell_gray = (uint8_t *)calloc((size_t)(cell * cell), 1);
    float *grid_out = (float *)malloc((size_t)(cell * cell) * sizeof(float));
    float *grid_in = (float *)malloc((size_t)(cell * cell) * sizeof(float));
    float *f_buf = (float *)malloc((size_t)cell * sizeof(float));
    float *d_buf = (float *)malloc((size_t)cell * sizeof(float));
    int *v_buf = (int *)malloc((size_t)cell * sizeof(int));
    float *z_buf = (float *)malloc((size_t)(cell + 1) * sizeof(float));

    if (!atlas_rgba || !cell_gray || !grid_out || !grid_in || !f_buf || !d_buf || !v_buf || !z_buf) {
        free(atlas_rgba);
        free(cell_gray);
        free(grid_out);
        free(grid_in);
        free(f_buf);
        free(d_buf);
        free(v_buf);
        free(z_buf);
        CFRelease(ct_font);
        return false;
    }

    CGColorSpaceRef gray_cs = CGColorSpaceCreateDeviceGray();
    CGContextRef ctx = CGBitmapContextCreate(cell_gray, (size_t)cell, (size_t)cell, 8, (size_t)cell, gray_cs, (CGBitmapInfo)kCGImageAlphaNone);
    CGColorSpaceRelease(gray_cs);
    if (!ctx) {
        free(atlas_rgba);
        free(cell_gray);
        free(grid_out);
        free(grid_in);
        free(f_buf);
        free(d_buf);
        free(v_buf);
        free(z_buf);
        CFRelease(ct_font);
        return false;
    }

    CGContextSetAllowsAntialiasing(ctx, true);
    CGContextSetShouldAntialias(ctx, true);
    CGContextSetAllowsFontSmoothing(ctx, false);
    CGContextSetShouldSmoothFonts(ctx, false);

    const float inv_w = 1.0f / (float)atlas_w;
    const float inv_h = 1.0f / (float)atlas_h;

    for (int i = 0; i < glyph_count; i++) {
        UniChar ch = (UniChar)(first_ascii + i);
        CGGlyph glyph = 0;
        CTFontGetGlyphsForCharacters(ct_font, &ch, &glyph, 1);

        CGSize adv = CGSizeZero;
        CTFontGetAdvancesForGlyphs(ct_font, kCTFontOrientationHorizontal, &glyph, &adv, 1);

        memset(cell_gray, 0, (size_t)(cell * cell));
        CGContextSetGrayFillColor(ctx, 1.0, 1.0);

        CGFloat draw_x = ((CGFloat)cell - adv.width) * 0.5;
        CGFloat baseline_y = 16.0;
        CGPoint pos = CGPointMake(draw_x, baseline_y);
        CTFontDrawGlyphs(ct_font, &glyph, &pos, 1, ctx);

        for (int p = 0; p < cell * cell; p++) {
            // Threshold EDT yields clean uniform SDF slopes for fwidth anti-aliasing.
            if (cell_gray[p] >= 128) {
                grid_out[p] = 0.0f;
                grid_in[p] = BLEED_EDT_INF;
            } else {
                grid_out[p] = BLEED_EDT_INF;
                grid_in[p] = 0.0f;
            }
        }

        edt_2d(grid_out, cell, cell, f_buf, d_buf, v_buf, z_buf);
        edt_2d(grid_in, cell, cell, f_buf, d_buf, v_buf, z_buf);

        int col = i % cols;
        int row = i / cols;
        int ox = col * cell;
        int oy = row * cell;

        for (int y = 0; y < cell; y++) {
            for (int x = 0; x < cell; x++) {
                int p = y * cell + x;
                float din = grid_in[p] > 0.0f ? (sqrtf(grid_in[p]) - 0.5f) : 0.0f;
                float dout = grid_out[p] > 0.0f ? (sqrtf(grid_out[p]) - 0.5f) : 0.0f;
                float sd = din - dout;
                float norm = 0.5f + sd / (spread * 2.0f);
                if (norm < 0.0f) norm = 0.0f;
                if (norm > 1.0f) norm = 1.0f;
                uint8_t val = (uint8_t)(norm * 255.0f + 0.5f);

                size_t dst = ((size_t)(oy + y) * (size_t)atlas_w + (size_t)(ox + x)) * 4u;
                atlas_rgba[dst] = val;
                atlas_rgba[dst + 1] = val;
                atlas_rgba[dst + 2] = val;
                atlas_rgba[dst + 3] = 255u;
            }
        }

        glyphs_out[i].u0 = (float)ox * inv_w;
        glyphs_out[i].v0 = (float)oy * inv_h;
        glyphs_out[i].u1 = (float)(ox + cell) * inv_w;
        glyphs_out[i].v1 = (float)(oy + cell) * inv_h;
        float adv_em = (float)(adv.width / (CGFloat)cell);
        if (adv_em < 0.35f) adv_em = 0.48f;
        glyphs_out[i].advance = adv_em;
    }

    bleed_metal_upload_ui_atlas((uint32_t)atlas_w, (uint32_t)atlas_h, atlas_rgba, atlas_bytes);

    CGContextRelease(ctx);
    free(atlas_rgba);
    free(cell_gray);
    free(grid_out);
    free(grid_in);
    free(f_buf);
    free(d_buf);
    free(v_buf);
    free(z_buf);
    CFRelease(ct_font);

    if (out_w) *out_w = (uint32_t)atlas_w;
    if (out_h) *out_h = (uint32_t)atlas_h;
    return true;
}

// Rasterizes a TrueType font directly at `font_px` into a pixel-hinted RGBA8 alpha atlas
// (kind = UI_QUAD_ALPHA) for native macOS crispness in 2D apps.
bool bleed_metal_load_ttf_hinted(
    const char *path,
    float font_px,
    BleedGlyphMetrics *glyphs_out,
    size_t glyphs_len,
    uint32_t *out_w,
    uint32_t *out_h
) {
    if (!path || !glyphs_out || glyphs_len < 95 || font_px < 8.0f) return false;

    CGDataProviderRef provider = CGDataProviderCreateWithFilename(path);
    if (!provider) return false;

    CGFontRef cg_font = CGFontCreateWithDataProvider(provider);
    CGDataProviderRelease(provider);
    if (!cg_font) return false;

    CTFontRef base_font = CTFontCreateWithGraphicsFont(cg_font, (CGFloat)font_px, NULL, NULL);
    CGFontRelease(cg_font);
    if (!base_font) return false;

    // Select Medium weight (wght = 500) on variable fonts so stems stay solid at 1x.
    CTFontRef ct_font = base_font;
    CTFontDescriptorRef base_desc = CTFontCopyFontDescriptor(base_font);
    if (base_desc) {
        NSNumber *wght_tag = @(0x77676874); // 'wght'
        CTFontDescriptorRef var_desc = CTFontDescriptorCreateCopyWithVariation(base_desc, (__bridge CFNumberRef)wght_tag, 500.0);
        CFRelease(base_desc);
        if (var_desc) {
            CTFontRef var_font = CTFontCreateCopyWithAttributes(base_font, (CGFloat)font_px, NULL, var_desc);
            CFRelease(var_desc);
            if (var_font) {
                CFRelease(base_font);
                ct_font = var_font;
            }
        }
    }

    int cell = (int)ceilf(font_px * 1.35f);
    if (cell < 16) cell = 16;
    if (cell > 96) cell = 96;
    const int cols = 16;
    const int rows = 8;
    const int atlas_w = cols * cell;
    const int atlas_h = rows * cell;
    const int first_ascii = 32;
    const int glyph_count = 95;

    size_t atlas_bytes = (size_t)atlas_w * (size_t)atlas_h * 4u;
    uint8_t *atlas_rgba = (uint8_t *)calloc(atlas_bytes, 1);
    uint8_t *cell_gray = (uint8_t *)calloc((size_t)(cell * cell), 1);
    if (!atlas_rgba || !cell_gray) {
        free(atlas_rgba);
        free(cell_gray);
        CFRelease(ct_font);
        return false;
    }

    CGColorSpaceRef gray_cs = CGColorSpaceCreateDeviceGray();
    CGContextRef ctx = CGBitmapContextCreate(cell_gray, (size_t)cell, (size_t)cell, 8, (size_t)cell, gray_cs, (CGBitmapInfo)kCGImageAlphaNone);
    CGColorSpaceRelease(gray_cs);
    if (!ctx) {
        free(atlas_rgba);
        free(cell_gray);
        CFRelease(ct_font);
        return false;
    }

    CGContextSetAllowsAntialiasing(ctx, true);
    CGContextSetShouldAntialias(ctx, true);
    CGContextSetAllowsFontSmoothing(ctx, true);
    CGContextSetShouldSmoothFonts(ctx, true);

    const float inv_w = 1.0f / (float)atlas_w;
    const float inv_h = 1.0f / (float)atlas_h;

    for (int i = 0; i < glyph_count; i++) {
        UniChar ch = (UniChar)(first_ascii + i);
        CGGlyph glyph = 0;
        CTFontGetGlyphsForCharacters(ct_font, &ch, &glyph, 1);

        CGSize adv = CGSizeZero;
        CTFontGetAdvancesForGlyphs(ct_font, kCTFontOrientationHorizontal, &glyph, &adv, 1);

        memset(cell_gray, 0, (size_t)(cell * cell));
        CGContextSetGrayFillColor(ctx, 1.0, 1.0);

        // Snap glyph position to integer pixels for crisp 1x hinting.
        CGFloat draw_x = floor(((CGFloat)cell - adv.width) * 0.5);
        CGFloat baseline_y = floor((CGFloat)cell * 0.26);
        CGPoint pos = CGPointMake(draw_x, baseline_y);
        CTFontDrawGlyphs(ct_font, &glyph, &pos, 1, ctx);

        int col = i % cols;
        int row = i / cols;
        int ox = col * cell;
        int oy = row * cell;

        for (int y = 0; y < cell; y++) {
            for (int x = 0; x < cell; x++) {
                uint8_t a = cell_gray[y * cell + x];
                size_t dst = ((size_t)(oy + y) * (size_t)atlas_w + (size_t)(ox + x)) * 4u;
                atlas_rgba[dst] = 255u;
                atlas_rgba[dst + 1] = 255u;
                atlas_rgba[dst + 2] = 255u;
                atlas_rgba[dst + 3] = a;
            }
        }

        glyphs_out[i].u0 = (float)ox * inv_w;
        glyphs_out[i].v0 = (float)oy * inv_h;
        glyphs_out[i].u1 = (float)(ox + cell) * inv_w;
        glyphs_out[i].v1 = (float)(oy + cell) * inv_h;
        float adv_em = (float)(adv.width / (CGFloat)cell);
        if (adv_em < 0.35f) adv_em = 0.48f;
        glyphs_out[i].advance = adv_em;
    }

    bleed_metal_upload_ui_atlas((uint32_t)atlas_w, (uint32_t)atlas_h, atlas_rgba, atlas_bytes);

    CGContextRelease(ctx);
    free(atlas_rgba);
    free(cell_gray);
    CFRelease(ct_font);

    if (out_w) *out_w = (uint32_t)atlas_w;
    if (out_h) *out_h = (uint32_t)atlas_h;
    return true;
}
