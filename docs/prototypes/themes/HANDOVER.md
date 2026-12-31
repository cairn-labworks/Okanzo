# New themes for Okanzo: handover

**Status on 1 January 2027:** six themes are ready to compare in the
[living prototype](../okanzo.prototype.html). None has been chosen yet, and the
Flutter app is unchanged. The work is on the branch
`agents/app-ui-redesign-prototypes`, based on v1.10.0, with no pull request.

![Home in today's design and the six themes, light above dark](overview.webp)

## The brief

- **Only the look changes.** Layout, wording, features, and the three existing
  themes stay as they are. The owner rejected an earlier round of four redesigns
  and asked to stay with the current layout.
- **Start fresh.** The owner wants designs that take nothing from their other
  apps. Each theme here is based on a material people keep or record value in.

## The themes

Open the prototype in a browser with `?view=themes` to see them beside today's
design. Tap any phone and the rest follow. To open one alone, use
`?style=enamel`, and add `&mode=dark` or `&mode=oled-dark`.

| Theme | `style` | Idea | More screens |
| --- | --- | --- | --- |
| Pearl | `pearl` | Silver by day, black pearl by night | [Pearl](screens/pearl.webp) |
| Enamel | `enamel` | Peacock glaze held in gold wire | [Enamel](screens/enamel.webp) |
| Banknote | `banknote` | Engraved lines by day, UV ink by night | [Banknote](screens/banknote.webp) |
| Red Ledger | `ledger` | A cloth-bound account book with paper labels | [Red Ledger](screens/ledger.webp) |
| Ink | `ink` | Black for what you own, red for what you owe | [Ink](screens/ink.webp) |
| Amber | `amber` | Warm glowing amber on a quiet page | [Amber](screens/amber.webp) |

**Recommended: Enamel.** It is the most distinctive and works equally well in
light and dark. Pearl is the closest to today's quiet look.

## What to do next

1. **Get the owner's decisions:** which theme to build, whether it joins the
   existing three or replaces one, and whether its typeface and recolored logo
   come with it.
2. **Build it in the app**, using the notes below. It is finished when the
   [quality checks](../../../README.md#quality-checks) pass and the theme has
   been seen on a phone in Light, Dark, and OLED Dark, at the largest text size,
   and in Arabic.
3. **Clean up the prototype.** Remove the other themes from `THEME_STYLES` and
   the **Theme style** list in the prototype, and from the files in this folder.
   Then delete `screens/`, `overview.webp`, this file, and the README paragraph
   that links here.

## Building a theme in the app

Start with `buildTheme` in `lib/ui/theme/theme.dart` and `AppSurface` in
`lib/ui/theme/app_material.dart`. These parts need more than new colors:

- **Surfaces.** `AppSurface` does nothing unless `AppStyle.isEnhanced` is true.
  The net worth card is the one with `hero: true`, and the artwork goes there.
- **Text over the artwork.** The net worth card uses the app-wide colors. In the
  prototype it has its own, the `--hero-*` values, so wrap the card in a `Theme`
  with a matching `ColorScheme` and `FinanceColors`.
- **Contrast.** The tests in `test/theme_test.dart` compare flat colors, so they
  cannot see text over artwork. Check that on screenshots.
- **Chart colors.** `assetChartColorAt` and `liabilityChartColorAt` in
  `lib/ui/theme/colors.dart` know only light and dark. A theme needs 12 asset and
  6 liability colors; the prototype defines 6 and 5.
- **Artwork.** The app has no image assets and no SVG package. The WebP files can
  be bundled, but the SVG files must be exported to images or drawn with a
  painter. Set `matchTextDirection` so the pattern mirrors in Arabic and stays
  clear of the amount.
- **Logo.** `_OkanzoMarkPainter` in `lib/ui/components/okanzo_brand.dart` has
  fixed greens. The prototype recolors the in-app logo to match each theme.
- **Theme picker.** The list in `_showThemeStyleDialog` in
  `lib/ui/settings/settings_screen.dart` is written by hand, so a new theme stays
  hidden until it is added there.

### Typefaces

The app ships no fonts today and supports 21 languages. None of these typefaces
fully covers Arabic, Chinese, Korean, or Thai, so those languages would use the
phone's own font.

| Theme | Typeface | Also missing | Size factor | Letter spacing: text, figures |
| --- | --- | --- | --- | --- |
| Pearl | Figtree | Hindi, Japanese, Russian, Vietnamese | 0.990 | -0.008em, -0.026em |
| Enamel | Commissioner, flare 100, volume 60 | Hindi, Japanese | 0.985 | -0.010em, -0.036em |
| Banknote | Archivo, width 103 | Hindi, Japanese, Russian | 0.941 | -0.008em, -0.026em |
| Red Ledger | Baloo 2 | Japanese, Russian | 1.065 | -0.008em, -0.024em |
| Ink | M PLUS 1 | Hindi, Russian | 0.933 | -0.015em, -0.034em |
| Amber | Afacad | Hindi, Japanese, Russian | 1.138 | -0.010em, -0.022em |

The size factor (`fontSizeFactor` in Flutter) and letter spacing make each
typeface take up the same room as today's text. They were tuned against Segoe UI
in a Windows browser. The app uses Roboto on Android, so treat them as a starting
point. The prototype's copies have Latin letters only, without Vietnamese.

## Changing a theme in the prototype

- `themes.css` starts with shared rules that pass a theme's values to the
  screens. Each theme then has a light block, a dark block, and a few rules for
  its icons and charts. OLED Dark is at the end.
- Keep the `.app-card` rule above `.networth-card`. The net worth card matches
  both with equal weight, so the later one wins.
- The artwork is on the net worth card's `::before`, so it can mirror in Arabic
  without flipping the text.
- A new typeface needs its own `--fit`, `--track`, and `--track-num`, or text
  wraps where it did not before.
- Mask images must be data URIs. Browsers refuse to load them from `file://`.
- To change the artwork, edit and run `draw_art.py`. Unedited, it reproduces
  every committed file exactly (numpy 2.4.6, Pillow 13.0.0).

## What was checked

These ran in Edge on Windows:

- **Readability.** Every text on 25 screens meets the WCAG AA contrast minimum
  (4.5:1, or 3:1 for large text) in all six themes, in Light, Dark, and OLED Dark.
  Samples in Arabic layout and at large text pass too.
- **Text fit.** Text wraps where it does today, on phone and wide layouts. The one
  exception is "History, rates, export & import" in Settings at large text, which
  takes a second line in Enamel, Red Ledger, and Ink.
- **Existing themes.** Sage Polish, Sculpted, and Liquid Glass look the same as
  before on 378 screens.

Not checked: a real phone, Firefox, Safari, or how the artwork affects speed in
the app. The check scripts were one-offs and are not in the repository.

## Known issues left alone

Today's design has these too, and they are outside the brief:

- **Add holding** covers amounts at the bottom of Home, and the item count in the
  wide layout.
- Three small labels in Sage Polish are fainter than 4.5:1: the hint under the
  history chart (3.8), the selected theme's description in the picker when dark
  (3.9), and the "Calculated from schedule" tag when dark (4.25).
