# Bleed Engine — Agent Guidelines

Bleed Engine is a modular 2D and low-poly 3D engine written in Blood `v0.0.27` (MPL-2.0).

## Architecture Rules (`exten/`)

- Every subsystem lives in an isolated package under `exten/<name>/` with atomic, single-purpose `.blood` files and `caps: []`.
- Avoid sideways dependencies between `exten/` packages. Depend on `core` (and `math` where needed). Existing allowed exceptions:
  - `exten.ui` -> `exten.font`
  - `exten.mobile_sim` -> `exten.ui`, `exten.touch`
- Only `exten/gpu_metal/` contains native FFI (`AppKit`, `Metal`, `QuartzCore`, `CoreText`, `CoreGraphics`).

## UI Design System (Mandatory)

Before designing, modifying, or reviewing any UI component in `exten/ui/` or any demo screen in `apps/`, read and follow [skills/bleed-ui/SKILL.md](skills/bleed-ui/SKILL.md).

Key highlights: flat neutral graphite palette from `UiTheme`, restrained 1px hairlines only on grouped cards and dividers (no strokes on every button/chip/row), symmetric 4dp spacing grid, single crimson accent (`#DC2626`), sentence case, `>= 48dp` touch targets, and `A11yNode` entries.

## Blood `0.0.27` Conventions

- Explicit `pub` / `priv` on all items and struct fields.
- `let x = ...` is mutable (no `let mut`); mark `mut` / `move` explicitly at call sites.
- Use `if val is .Some(x)` (not `if let`).
- No `/* */` comments, no trailing semicolons, no `unsafe`.
- `@derive(Copy)` structs must be `<= 64` bytes (`large_copy_struct` lint). Do not write `@derive(Clone)`.
- Keep zero lint findings (avoid `bool_param_flag`, `unused_local`, `silent_try_discard`, `empty_catch_swallow`).

## Verification

Run this before reporting any change complete:

```sh
export PATH="$HOME/.blood/bin:$PATH" && blood check && blood lint && blood test
```

When building the mobile preview app:

```sh
export PATH="$HOME/.blood/bin:$PATH" && blood build mobile_preview.main -o dist/mobile-preview
```

## Workflow

- For the Android UI backlog, implement one component at a time with a demo in `apps/mobile_preview` and leave the new component uncommitted until the user tests and approves it.
