# Demandly brand and interface system

**Figma source:** https://www.figma.com/design/rz76EeuYHyWOiqJsIIDa8w

Demandly's visual identity is original to this product. The mark is a custom geometric D built from connected distribution nodes and continuous flow paths. It represents the path from brand launch through retail and customer delivery.

## Brand tokens

| Role | Token | Value |
|---|---|---|
| Brand | Ink | `#101820` |
| Brand | Deep ink | `#17212B` |
| Primary | Flow teal | `#0D9488` |
| Primary hover | Deep teal | `#0B766F` |
| Primary highlight | Bright teal | `#17B8A7` |
| Accent | Signal saffron | `#F4B544` |
| Success | Green | `#16845B` |
| Warning | Amber | `#B86A08` |
| Error | Red | `#C83E4D` |
| Light canvas | Mist | `#F7F9FA` |
| Light surface | White | `#FFFFFF` |
| Border | Slate 200 | `#DFE5E9` |
| Secondary text | Slate 600 | `#596A77` |

## Typography

- Family: DM Sans for Latin UI.
- Telugu: Noto Sans Telugu.
- Hindi: Noto Sans Devanagari.
- Display: 48px / 56px, weight 700.
- H1: 40px / 48px, weight 700.
- H2: 32px / 40px, weight 700.
- H3: 24px / 32px, weight 600.
- H4: 20px / 28px, weight 600.
- H5: 18px / 26px, weight 600.
- H6: 16px / 24px, weight 600.
- Body large: 18px / 28px, weight 400.
- Body: 16px / 24px, weight 400.
- Body small: 14px / 20px, weight 400.
- Caption: 12px / 16px, weight 500.
- Button: 14px / 20px, weight 600.

## Spacing and shape

Spacing scale: 4, 8, 12, 16, 20, 24, 32, 40, 48, 64, 80, 96px.

Radius scale: 4, 8, 12, 16, 24px and pill (999px).

## Interaction and motion

- Fast feedback: 160ms, ease-in-out.
- Standard transition: 220ms, ease-in-out cubic.
- Page transition: 240ms, ease-out cubic.
- Deliberate transition: 320ms, ease-in-out cubic.
- Hover: darken primary teal from #0D9488 to #0B766F.
- Pressed: deepen primary to #075E59.
- Disabled: slate 200 surface with slate 400 text.
- Loading: preserve button width and label alignment; use an inline progress indicator.
- Focus: 2px primary border with a visible keyboard focus treatment.
- Skeletons: low-contrast slate surfaces with restrained shimmer, no flashing.

## Component states

- Primary button: default, hover, pressed, disabled, loading.
- Text input: default, focused, error, disabled.
- Status colors must always pair with text or an icon; do not rely on color alone.

## Product principles

1. One primary action per view.
2. Make operational state legible before decorative detail.
3. Keep financial and delivery status explicit.
4. Use empty states to explain the next real action, never fabricate sample data.
5. Keep motion short and purposeful; respect reduced-motion preferences.
6. Maintain clear contrast in both themes and preserve Telugu/Hindi glyph support.

## Implementation

Flutter theme entry points are `AppTheme.light(languageCode)` and `AppTheme.dark(languageCode)`. Shared palette, radii, and motion live in `app_colors.dart`, `app_radii.dart`, and `app_motion.dart`. All new screens should consume these tokens rather than hardcoded values.
