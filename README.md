<div align="center">

<img src="assets/svg/bleed-wordmark.svg" alt="Bleed Engine" width="320">

**A heavily modular general-purpose 2D & low-poly 3D engine written in [Blood](https://github.com/anomalyco/blood).**

</div>

> [!WARNING]
> **Bleed Engine is heavily experimental and pre-alpha.**
> It is built on bleeding-edge Blood (`v0.0.27`), which itself is pre-alpha. APIs, `exten/` module boundaries, shaders, and internals will change frequently with **no backward compatibility** before 1.0. Do not use this in production.

## Why `exten/`?

Every subsystem lives in its own isolated Blood package under `exten/` with atomic, single-purpose `.blood` files and strict `caps: []` boundaries (only `exten/gpu_metal` touches native FFI/AppKit/Metal).

- **Easy to keep up with Blood:** when an upstream Blood release changes syntax or stdlib APIs, only the affected exten/file needs to be updated or swapped.
- **Zero-bloat binaries:** apps only link the extens listed in their `package.blood`.
  - `dist/BleedDemo.app` (3D only, no UI/debug/font): **~201 KB**
  - `dist/ui-bench` (2D only, no 3D): **~203–219 KB**
  - `dist/sandbox` (3D + 2D hybrid): **~252 KB**
- **Branch naming:** branches track the pinned Blood compiler version (`dev-v0.0.27`).

## What Works Today (macOS Apple Silicon / Metal)

- **2D Reactive Pipeline (`exten/ui`, `exten/font`, `exten/anim`, `exten/gpu_metal`):**
  - Dual-mode font engine: pixel-hinted exact-size alpha atlas (`UI_QUAD_ALPHA`) for native 1×/Retina sharpness **and** SDF/MSDF (`UI_QUAD_SDF` / `UI_QUAD_MSDF`) for scalable text. Default font: **Red Hat Mono** (`wght = 500`, SIL OFL 1.1).
  - Single-pass instanced Metal shader supporting solid rects, analytic SDF rounded rects, rounded strokes (`UI_QUAD_STROKE`), quadratic SDF drop shadows (`UI_QUAD_SHADOW`), and `discard_fragment()` overdraw culling.
  - **Frosted Glass (`UI_QUAD_GLASS`):** Dual Kawase blur pyramid with Apple Silicon TBDR cached offscreen backdrops (`framebufferOnly = YES`), achieving **~0–4 ms** click-to-GPU-done latency on idle/click updates.
  - **Retained Dirty-Layer Caching:** unchanged `UiLayer`s skip both CPU rebuild and GPU buffer re-upload.
  - **Event-Driven Wake Mode:** sleeps at ~0% CPU/GPU until an input event or resize arrives; switches to VSync automatically while `exten/anim` tweens/springs are active.
  - **0-Frame-Lag Input:** hit-test → state update → paint within the same frame, with built-in hardware `NSEvent.timestamp` → `MTLCommandBuffer` completion latency tracking.
- **Low-Poly 3D Pipeline (`exten/world`, `exten/camera`, `exten/cull`, `exten/lod`, `exten/mesh`, `exten/light`):**
  - `std.SlotMap`-backed entity world, right-handed zero-to-one clip-Z camera (`perspective_rh_zo`), Gribb-Hartmann frustum culling (zero-alloc batch culler), 4-level inline LOD selector with hysteresis, procedural flat-shaded primitives + Wavefront `.obj` loader, directional sun + hemisphere ambient + linear fog.
- **Standalone macOS `.app` Export (`exten/exporter`, `apps/bleed_export`):**
  - Compiles a stripped game target into a double-clickable `.app` bundle with generated `Info.plist`.

## Repository Layout

| Path | Role | `caps` |
| --- | --- | --- |
| `core/` | Shared IDs, AABB/sphere bounds, `CameraData`, `DrawCall`, `RenderList`, `UiQuad` (64 B), `Renderer`/`Window` services | `[]` |
| `exten/world/` | `Transform`, generational `std.SlotMap` `World` | `[]` |
| `exten/camera/` | Perspective camera (`perspective_rh_zo`), fly/look controller | `[]` |
| `exten/cull/` | Plane, Gribb-Hartmann `Frustum`, zero-alloc `cull_aabbs` | `[]` |
| `exten/lod/` | Inline 4-level `LodGroup`, hysteresis `select_lod` | `[]` |
| `exten/mesh/` | `Vertex`, `MeshData`, procedural shapes, Wavefront `.obj` parser | `[]` |
| `exten/light/` | `@repr(C)` `SceneLight` (sun, hemisphere ambient, fog) | `[]` |
| `exten/input/` | Keyboard/mouse state, edge detection, cursor coords, axes | `[]` |
| `exten/font/` | `GlyphMetrics`, `FontAtlas`, pure-Blood SDF generator, text layout | `[]` |
| `exten/ui/` | `UiLayer` dirty cache, `UiRect`/`VStack`, `panel`, `stroke`, `shadow`, `glass`, `label`, `button` | `[]` |
| `exten/anim/` | `Easing`, interruptible `Tween`, damped `Spring` | `[]` |
| `exten/debug/` | Frosted glass debug HUD with live culling/LOD toggles | `[]` |
| `exten/exporter/` | `MacAppSpec`, `Info.plist` generator | `[]` |
| `exten/gpu_metal/` | Objective-C ARC AppKit/Metal/CoreText shim & Blood `layer`s | `[]` + `ffi` |
| `apps/ui_bench/` | Pure-2D reactive benchmark app (no 3D extens linked) | `[]` |
| `apps/sandbox/` | Hybrid 3D+2D low-poly scene with frosted glass debug HUD | `[.Stdio]` |
| `apps/demo_game/` | Stripped 3D game target (no UI/font/debug/exporter) | `[]` |
| `apps/bleed_export/` | Native CLI to export Blood targets as macOS `.app` bundles | `[.Env, .Fs, .Process, .Stdio]` |

## Quick Start

Requires **macOS 15+ on Apple Silicon**, Xcode Command Line Tools, and Blood **`0.0.27`** (`export PATH="$HOME/.blood/bin:$PATH"`).

```sh
# Check, lint, and run all unit & @budget tests
blood check
blood lint
blood test

# Build and run the pure-2D reactive benchmark (event-driven, cached frosted glass, theme tween)
blood build ui_bench.main -o dist/ui-bench
./dist/ui-bench

# Build and run the 3D+2D low-poly sandbox (WASD/QE/Shift + mouse drag, Esc to quit)
blood build sandbox.main -o dist/sandbox
./dist/sandbox

# Build the exporter CLI and package the stripped standalone macOS app
blood build bleed_export.main -o dist/bleed-export
./dist/bleed-export
open dist/BleedDemo.app
```

## License

- **Bleed Engine:** [MPL-2.0](LICENSE) (modifications to engine files stay open source; games/apps using Bleed may remain closed source and statically linked).
- **Bundled Font (Red Hat Mono):** [SIL OFL 1.1](assets/fonts/RedHatMono/OFL.txt).
- **Blood Language & `math` package:** MIT (`anomalyco/blood`).
