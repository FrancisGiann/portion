# Portion

Portion is an Android-only, offline-first Flutter calorie tracker with Filipino food estimates, personal servings, reusable meal combos, and read-only home screen widgets.

## Download and screenshots

Get the installable debug APK from the [latest GitHub release](https://github.com/FrancisGiann/portion/releases/latest).

<img src="docs/screenshots/dashboard.png" width="230" alt="Portion dashboard"> <img src="docs/screenshots/portion-picker.png" width="230" alt="Rice portion picker"> <img src="docs/screenshots/widget-studio.png" width="230" alt="Widget Studio with the Baby Blue widget preview">

## Run

Install Flutter and the Android SDK with API 36 and a compatible JDK. Android 7.0 (API 24) is the minimum supported version.

```sh
flutter pub get
flutter analyze
flutter test
flutter run
```

Build a debug APK with `flutter build apk --debug`. A production release needs a release signing configuration. The generated Gradle configuration currently uses the debug key for local release builds.

## Using the tracker

Complete the six-step setup or skip optional steps. Tap a quick food or search the local library, then choose a portion to save. More options supports measured portions and personal servings. The confirmation offers Edit and Undo. Settings contains the goal, themes, motion options, combo and serving management, USDA key, and Widget Studio.

Search runs locally while typing. Submitting a search with fewer than five local matches, or tapping Search online, sends the query to USDA FoodData Central and Open Food Facts. Logged online results are cached with the entry. The optional USDA key is encrypted with an Android Keystore-backed key. Food logs stay on the device.

Use Scan barcode beside search to read an EAN or UPC, or enter the digits manually. Camera permission is requested when scanning begins. Images are processed on the device and are never uploaded. An uncached barcode is sent to Open Food Facts. Usable matches are saved locally even if you cancel the portion picker, so they remain available offline. If a product is unavailable, you can enter its label and associate it with the barcode. A food is logged only after you choose a portion.

Widgets show the same saved totals and can open food search. Their layouts and palettes are configured separately in Widget Studio. An inexact alarm requests a refresh around local midnight while widgets exist. Launchers and Android may delay updates.

## Data and reliability

SQLite stores entries with local dates, timestamps, and nutrition snapshots. A staged save has a unique ID and a retryable draft. The log, cached food, and removal of the draft commit together. Deletion and Undo preserve the original entry. Daily totals are rounded after summation. Unknown macros are shown as unavailable or marked partial.

The offline library ships in `assets/food_catalog_v3.sqlite` and uses indexed, paginated search. Source and regeneration details are in [FOOD_CATALOG.md](FOOD_CATALOG.md). The original seed records are in `assets/ph_foods.json`. The cooked rice and canned pork adobo nutrient bases are sourced from DOST-FNRI PhilFCT reports [A020](https://i.fnri.dost.gov.ph/fct/library/report/2982) and [R050](https://i.fnri.dost.gov.ph/fct/library/report/4470). The fried rice basis is from the [DOST-FNRI 2013 Menu Guide](https://www.fnri.dost.gov.ph/images/images/standardtools/MenuGuideCalendar/MGC-2013.pdf). Household weights and serving sizes are approximate. Other recipe and restaurant entries are explicitly unverified estimates and should be checked against current labels before distribution. Values vary with preparation and portion size.

## Verification

Flutter tests cover portion calculations, rounding, partial nutrients, the onboarding and logging flow, and transaction behavior using an in-memory test double. Android widget rendering, launcher placement, real SQLite persistence, device accessibility, and performance require testing on Android hardware or an emulator. Validate all food sources and provider data reuse terms before distribution.
