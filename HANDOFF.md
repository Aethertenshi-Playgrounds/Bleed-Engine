# Bleed Engine — Handoff Notes

- **Branch:** `dev-v0.0.27` (synced with `origin/dev-v0.0.27`)
- **Toolchain:** Blood `v0.0.27` (`~/.blood/bin/blood`)
- **Status at handoff:** `blood check` ok, `0` lint findings, `67/67` tests passing, clean working tree
- **Agent rules:** [AGENTS.md](AGENTS.md) and [skills/bleed-ui/SKILL.md](skills/bleed-ui/SKILL.md) (read automatically on the new machine)

## Setup on the Other Machine

1. Install **Blood `v0.0.27`** and ensure `~/.blood/bin` is on `PATH`.
   - Note: Blood `v0.0.28` is out, but mainly replaces OpenSSL with AWS-LC/Argon2; ABI is unchanged from `v0.0.27`, so staying on `v0.0.27` is safe for now.
2. Pull `dev-v0.0.27` and verify:
   ```sh
   export PATH="$HOME/.blood/bin:$PATH" && blood check && blood lint && blood test
   ```
3. Build the mobile preview app:
   ```sh
   export PATH="$HOME/.blood/bin:$PATH" && blood build mobile_preview.main -o dist/mobile-preview
   ```
4. *(Only needed for Android/Vulkan work)* Install Android SDK (`build-tools 35.0.0`, `platforms/android-35`), Android NDK, and `shaderc` (`glslc`).

## What Is Done

- **Core & 3D/2D Engine (`core/`, `exten/`):**
  - `world`, `camera`, `cull`, `lod`, `mesh`, `light`, `input`, `anim`, `font`, `debug`, `exporter`, `touch`, `mobile_sim`
  - `gpu_metal`: AppKit/Metal host, 3D scene pass, 2D reactive UI pipeline (`UI_QUAD_SOLID`, `SDF`, `MSDF`, `ALPHA`, `STROKE`, `SHADOW`, `GLASS`, `IMAGE`), Dual Kawase blur, analytic rounded-corner clipping, async image loader (`NSImage`/GCD), and mouse-click latch fix
- **Apps (`apps/`):** `sandbox`, `ui_bench`, `demo_game`, `bleed_export`, `mobile_preview`
- **Design System:** `UiTheme` dark/light neutral graphite + single crimson accent (`#DC2626`), codified in [skills/bleed-ui/SKILL.md](skills/bleed-ui/SKILL.md)
- **Android UI Backlog — 19 / 20 implemented:**
  - **P0:** `UIPadding`, `UIListLayout`, `UICorner` + `ClipStack`, `ScrollingFrame`, `ImageLabel`, `ImageButton`, `ScreenRoot`, `ScreenStack` (stationary under-layer, symmetric 400ms quartic ease-out transitions, one-shot cached Kawase backdrop blur)
  - **P1:** `Toggle`, `Checkbox` & `RadioGroup` (animated, pixel-snapped centered marks), `Slider`, `ProgressBar` & `Spinner`, `Modal`/`Dialog`, `BottomSheet`, `Toast`/`Snackbar`, `TopBar` & `BottomNavBar`, `Dropdown`/`Menu`, `VirtualList`, `UIGridLayout`

## Remaining / Incomplete

### Major Not-Yet-Implemented Items
- **P0 #7 `TextBox`** *(intentionally skipped)* — cursor, selection, clipboard, password mode, and platform soft-keyboard / IME bridge
- **Android & Vulkan backend (`exten/gpu_vulkan/` + APK exporter)** — not started in repo; currently macOS Metal + `.app` export only
- **Multithreading** — engine still runs on a single main loop
- **Audio & 3D asset loaders** — no `exten/audio` or glTF/OBJ loader yet (meshes are procedural in `exten/mesh`; images load via macOS `NSImage` in `exten/gpu_metal`)

### Partially Wired / Minor Polish
- **`A11yTree` platform bridge** — all UI components emit `A11yNode` entries in `exten/ui/a11y.blood`, but nothing exports them to macOS VoiceOver (`NSAccessibility`) or Android TalkBack yet
- **`ScreenStack` transition blur strength** — one-shot cached Kawase blur works, just visually subtle (`offset = 2.0 / 2.5` in `exten/gpu_metal/metal_host.m`)
- **`apps/mobile_preview` component gallery** — currently shows the latest demo (`ScreenStack` + cached blur) rather than a multi-screen gallery of all 19 components
- **Older demos (`apps/sandbox`, `apps/ui_bench`)** — build and run fine, but still use the older `draw_button` look instead of the flat graphite `bleed-ui` style

## Key Architecture & Workflow Notes

- Every `exten/<name>/` package uses `caps: []` and atomic `.blood` files. Avoid sideways dependencies (allowed exceptions: `exten.ui -> exten.font`, `exten.mobile_sim -> exten.{ui,touch}`).
- Only `exten/gpu_metal/` contains native FFI.
- Keep `blood check && blood lint && blood test` at zero errors and zero lint findings.
- For UI backlog components, leave new work uncommitted until visually tested and approved.
