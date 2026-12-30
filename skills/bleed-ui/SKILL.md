---
name: bleed-ui
description: Design system and UI craft guidelines for Bleed Engine components and demo screens. Enforces a flat neutral graphite palette, restrained hairlines, symmetric 4dp spacing, single crimson accent, sentence case, and unslop discipline.
---

# Bleed UI Design System

This skill is adapted from Damir Sokolovsky's [`unslop`](https://heydamir.design/unslop) (`@heydamir`, CC-BY-4.0) craft methodology and tailored for Bleed Engine's `exten.ui` components and mobile/desktop preview apps.

Keep the chrome calm, flat, and exact. Put richness into the content and state feedback, never into noisy borders, gradients, or glows.

## 1. Flat Neutral Graphite Palette

Always read colors from `exten.ui.UiTheme` tokens. Never hardcode arbitrary hex or RGB values inside components or demo screens.

### Dark theme (`UiTheme.dark`)
| Token | Hex | Usage |
| --- | --- | --- |
| `bg` | `#111113` | App canvas / viewport background |
| `surface` | `#18181B` | Grouped cards, toolbars, sheets |
| `surface_alt` | `#222226` | Secondary buttons, inactive chips, tracks |
| `border` | `#27272A` | Quiet 1px hairlines on grouped containers and internal dividers |
| `accent` | `#DC2626` | Primary action fill, active chip/toggle, progress fill |
| `accent_pressed` | `#B91C1C` | Pressed state for primary actions |
| `text_primary` | `#F4F4F5` | Titles, row labels, primary controls |
| `text_secondary` | `#A1A1AA` | Metadata, counts, secondary labels |
| `text_disabled` | `#52525B` | Disabled text and icons |

### Light theme (`UiTheme.light`)
| Token | Hex | Usage |
| --- | --- | --- |
| `bg` | `#F4F4F5` | App canvas |
| `surface` | `#FFFFFF` | Grouped cards, toolbars |
| `surface_alt` | `#E4E4E7` | Secondary controls, tracks |
| `border` | `#D4D4D8` | Quiet 1px hairlines |
| `accent` | `#DC2626` | Primary action, active state |
| `accent_pressed` | `#B91C1C` | Pressed primary action |
| `text_primary` | `#18181B` | Primary text |
| `text_secondary` | `#52525B` | Secondary text |
| `text_disabled` | `#A1A1AA` | Disabled text |

No slate-blue tints on dark surfaces, no hue gradients, no colored glows, and no neon borders.

## 2. Restrained Strokes

- **Never put `draw_stroke` on every button, chip, or row.**
- Primary CTA buttons are solid flat `theme.accent` fills with **no stroke**.
- Secondary buttons and inactive chips are solid flat `theme.surface_alt` fills with **no stroke**.
- Grouped list rows are flat inside their parent card with **no per-row stroke**; separate adjacent rows with a quiet 1px `theme.border` horizontal divider.
- Reserve `draw_stroke(..., 1.0, theme.border...)` for outer grouped container cards and the phone bezel hairline.

## 3. Symmetric 4dp Grid

- Margins, paddings, gaps, and fixed row heights sit on a 4dp grid (`4, 8, 12, 16, 20, 24`).
- Use `UIPadding.symmetric` and `UIPadding.all` for balanced inner spacing.
- Grouped list rows share one equal height (`48–56dp`).
- Left edges of labels align on one column; right-aligned metadata (counts, statuses) aligns on one column.
- Nested corner radii follow the hierarchy:
  - `radius_lg` (`14dp`): outer grouped cards and sheets
  - `radius_md` (`10dp`): primary buttons and inputs
  - `radius_sm` (`6dp`): chips, small controls, and tracks

## 4. Typography, Copy & Accessibility

- Use **sentence case** everywhere (`"Scrolling list"`, `"Reset scroll"`, `"Safe guides"`). Never use ALL-CAPS screaming labels.
- No emojis, no exclamation marks, and no hype badges.
- Create hierarchy through font size and neutral color role (`text_primary` vs `text_secondary`), not clutter.
- Scale all dimensions with `UiMetrics.dp` and text sizes with `UiMetrics.sp`.
- Enforce minimum `48×48 dp` touch targets with `metrics.ensure_touch_rect`.
- Emit `A11yNode` entries with clear labels and roles for every interactive control and meaningful heading/container.

## 5. Calm Motion

- Use critically-damped springs and smooth exponential deceleration for scrolling, overscroll snap-back, and theme transitions.
- No looping pulses, decorative bounces, or exaggerated overshoot.
- Track active animations (`is_active()`) so event-driven apps run at VSync while moving and sleep when settled.

## Quick Checklist

- [ ] Colors come from `UiTheme` (neutral graphite + single crimson accent)
- [ ] Zero `draw_stroke` calls on buttons, chips, or individual list rows
- [ ] Hairlines only on grouped container cards and 1px row dividers
- [ ] Symmetric padding, margins, and row heights on a 4dp grid
- [ ] Sentence-case labels, no emojis, no exclamation marks
- [ ] `dp`/`sp` scaled, `>= 48dp` touch targets, `A11yNode` populated
