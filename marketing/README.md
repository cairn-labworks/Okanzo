# Okanzo — marketing screenshots

The README and store gallery use actual Okanzo screens rendered with Flutter
in a portrait Android viewport, with fictional portfolio data and composited
phone frames. The main screens use Sage Polish in Dark mode (Midnight). Each
poster is a 2160×3840 PNG; the
[Fastlane screenshots](../fastlane/metadata/android/en-US/images/phoneScreenshots/)
are identical copies in the order below. The README gallery displays
[480-pixel-wide WebP previews](screenshots/thumbnails/) at 240 pixels and
links each preview to its full-resolution PNG.

| Poster | App view |
|---|---|
| [01-networth.png](screenshots/01-networth.png) | Home: net worth, assets, and liabilities |
| [02-statistics.png](screenshots/02-statistics.png) | Statistics: totals and category charts |
| [03-currency.png](screenshots/03-currency.png) | Holding detail: original and converted amounts |
| [04-private.png](screenshots/04-private.png) | Optional app lock |
| [05-portfolios.png](screenshots/05-portfolios.png) | Portfolio list with viewing and default indicators |
| [06-backup.png](screenshots/06-backup.png) | Password-protected export dialog |
| [07-valuables.png](screenshots/07-valuables.png) | Valuables editor: weight and per-gram valuation |
| [08-appearance.png](screenshots/08-appearance.png) | Theme style picker: Sage Polish, Sculpted, and Liquid Glass |

When refreshing the gallery, capture current app screens with sample data,
replace the posters, and copy each PNG to the corresponding numbered Fastlane
file. [generate.html](generate.html) contains the older mockups; it does not
reproduce the current screenshots.

Regenerate the README previews from the poster PNGs with FFmpeg (`libwebp`),
from the repository root:

```bash
mkdir -p marketing/screenshots/thumbnails
for poster in marketing/screenshots/0?-*.png; do
  name=${poster##*/}
  ffmpeg -v error -y -i "$poster" -frames:v 1 -vf 'scale=480:-1:flags=lanczos' \
    -c:v libwebp -quality 88 -compression_level 6 \
    "marketing/screenshots/thumbnails/${name%.png}.webp"
done
```

## Exchange feature screenshots

These standalone screenshots were captured on an Android emulator in Midnight
dark mode, using a **Global demo** portfolio with sample holdings:

| File | Screen |
|------|--------|
| [exchange-picker.png](screenshots/exchanges/exchange-picker.png) | Shortlist dropdown with a final preference-management action |
| [preferred-exchanges.png](screenshots/exchanges/preferred-exchanges.png) | Checkbox popup for choosing preferred exchanges |
| [empty-exchanges.png](screenshots/exchanges/empty-exchanges.png) | Dropdown with no preferred exchanges selected |
| [bse-quote.png](screenshots/exchanges/bse-quote.png) | BSE holding with a fetched INR quote |
| [global-portfolio.png](screenshots/exchanges/global-portfolio.png) | International holdings in one portfolio |

To regenerate them on a dedicated Android emulator:

```bash
flutter drive \
  --driver=test_driver/exchange_screenshots.dart \
  --target=integration_test/exchange_support_test.dart \
  --dart-define=CAPTURE_SCREENSHOTS=true \
  -d <android-device-id>
```

The capture uses Flutter's integration-test image surface; the app's
`FLAG_SECURE` screenshot protection stays enabled. The full live exchange smoke
test also runs, so network access and Yahoo quote availability are required.

Preference unit tests cover defaults, storage failure, deduplication,
reload/persistence, explicitly empty lists, obsolete entries and notifications.
Widget tests cover the filtered menu, checkbox popup, cancellation/dismissal,
empty state, existing nonpreferred holdings, funds and visible save failures.
