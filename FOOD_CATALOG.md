# Offline food catalog

Portion includes a USDA FoodData Central catalog, Filipino ingredient estimates and a separate Philippine Open Food Facts catalog. Search sends online queries on explicit submission even when local matches exist. The local list remains available while providers respond.

## USDA and Filipino estimates

The main SQLite asset contains USDA SR Legacy, FNDDS and selected branded products. FoodData Central publishes its data under CC0. Each USDA record stores its FDC ID and source link.

Filipino dishes and fast-food-style entries use ingredient-based estimates calculated from USDA records. Recipe ingredient weights and assumed edible yields are in `tools/build_food_catalog.py`. Chain-inspired entries are estimates and do not represent official chain nutrition. Recipes, cooking yields and portion sizes vary. Use the package or restaurant label when available. Some estimates use substitutes, including blood sausage for blood dishes, cooked pork chitterlings for chicken intestines and generic sausage for longganisa.

Each recipe yield represents one estimated serving. For counted recipes, `RECIPE_PIECES` specifies the assumed number of equal pieces in that yield. The displayed weight and calories per piece are calculated from that assumption. Pandesal and boiled egg retain their original per-piece estimates without an inferred gram weight. USDA measures and Open Food Facts serving weights are used only when supplied by the source.

To regenerate the USDA data, download the CSV archives from [FoodData Central](https://fdc.nal.usda.gov/download-datasets/).

```sh
python3 tools/build_food_catalog.py --sr /path/to/sr.zip --survey /path/to/survey.zip --brand /path/to/brand.zip
python3 tools/build_food_database.py
```

The bundled USDA JSON chunks also support rebuilding the database without the original archives. Existing Filipino IDs are retained when updating the seed. Saved log nutrition remains unchanged.

## Philippine Open Food Facts catalog

Contains information from [Open Food Facts](https://world.openfoodfacts.org/), available under the [Open Database License 1.0](https://opendatacommons.org/licenses/odbl/1-0/). Individual contents are available under the [Database Contents License](https://opendatacommons.org/licenses/dbcl/1-0/). No product images are included. See the [Open Food Facts licensing guidance](https://openfoodfacts.github.io/documentation/docs/Product-Opener/api/tutorials/license-be-on-the-legal-side/).

The separate ODbL database is `assets/off_ph_20261229_v2.sqlite`. Its machine-readable derived source is `assets/off_ph_20261229_v2.jsonl`. The application opens this database read-only and keeps it separate from the USDA and user databases. Product records link to their Open Food Facts pages.

The source was retrieved on 2026-12-29 UTC from the [official full TSV export](https://static.openfoodfacts.org/data/en.openfoodfacts.org.products.csv.gz), last modified 2026-12-28. The compressed file was 1,579,634,750 bytes with SHA-256 `33f77d185ceffefe262da22e4e1c53e991ae3a556a54f9eb2f556403c5609998`. The export is updated regularly, so a later download may differ. The derived snapshot contains 3,743 products, including 604 with a volume basis. All 2,573 v1 product IDs remain available. The snapshot selects records tagged `en:philippines` with a valid retail GTIN, name and usable kcal per 100 g or 100 mL. Explicit, consistent package or serving quantities determine the measurement dimension. OFF uses its per-100-g fields for both mass and volume. Mixed mass and volume, ambiguous multipacks and unknown dimensions are excluded from the new volume selection. Existing v1 mass records are retained for compatibility. Missing macros remain unknown.

A named can or bottle is offered only when packaging tags or an explicit matching serving identify the container and the package has a single measured quantity. Other measured packages use “package”. Explicit serving sizes provide a serving option. No density conversion is assumed. Quick portions show the measured volume alongside the named measure, and More options remains available for custom amounts. Coverage depends on contributor data and these filters.

Rebuild the bundled SQLite database from its included source without external dependencies.

```sh
python3 tools/build_off_ph_catalog.py --rebuild
```

To extract from a downloaded official export and regenerate both files.

```sh
python3 tools/build_off_ph_catalog.py --dump /path/to/en.openfoodfacts.org.products.csv.gz
```

The app copies the read-only catalog once on first launch. A versioned filename allows future snapshots to be installed independently.
