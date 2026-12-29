# Demandly brand and interface system

**Identity:** Wordmark-led Demandly identity, paired with the restrained lowercase “d” secondary mark.

## Quiet Precision

A warm, editorial operational interface: measured whitespace, clear hierarchy, fine-line surfaces and restrained mineral-teal accents. The identity is custom to Demandly and does not use connected-node or distribution-flow symbols.

## Brand tokens

| Role | Token | Value |
|---|---|---|
| Wordmark / text | Ink | `#202523` |
| Primary | Mineral teal | `#2E7773` |
| Primary hover | Deep teal | `#245F5B` |
| Primary highlight | Soft teal | `#55A49C` |
| Secondary accent | Warm amber | `#E0A34A` |
| Light canvas | Warm ivory | `#F5F3EE` |
| Light surface | Soft white | `#FFFEFC` |
| Fine line | Warm border | `#E3DED4` |
| Secondary text | Muted graphite | `#68716B` |
| Dark canvas | Deep olive graphite | `#171C19` |
| Dark surface | Elevated graphite | `#222925` |

## Typography

- Latin UI: DM Sans.
- Telugu: Noto Sans Telugu.
- Hindi: Noto Sans Devanagari.
- Display: 48px / 56px, weight 700.
- H1: 40px / 48px, weight 700.
- H2: 32px / 40px, weight 700.
- H3: 24px / 32px, weight 700.
- Body: 14–16px with 1.5 line-height.
- Labels: 12–14px, medium / semibold.

## Spacing and shape

Spacing scale: 4, 8, 12, 16, 20, 24, 32, 40, 48, 64, 80, 96px.

Radius scale: 4, 8, 12, 16, 24px and pill (999px). Cards use fine borders and no heavy shadow by default.

## Interaction and motion

- Fast feedback: 160ms, ease-in-out.
- Standard transition: 220ms, ease-in-out cubic.
- Page transition: 240ms, ease-out cubic.
- Deliberate transition: 320ms, ease-in-out cubic.
- Hover / pressed states use a restrained teal darkening.
- Disabled states use warm grey surfaces and muted text.
- Focus states use a visible 2px teal outline.
- Skeletons use low-contrast neutral surfaces; respect reduced-motion preferences.

## Product principles

1. One primary action per view.
2. Operational state is legible before decorative detail.
3. Financial and delivery status are explicit.
4. Empty states explain the next real action; never fabricate sample data.
5. Keep motion short and purposeful.
6. Preserve Telugu and Hindi glyph support.
7. Preserve the existing authenticated API and database behaviour across all six roles.

## Implementation

Flutter theme entry points are `AppTheme.light(languageCode)` and `AppTheme.dark(languageCode)`. Shared semantic colours, radii and motion tokens are under `frontend/lib/core/theme`. All screens should consume the central theme rather than introduce ad-hoc values.
