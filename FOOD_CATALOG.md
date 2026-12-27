# Offline food catalog

Portion ships an indexed SQLite catalog generated from the bundled seed records, 53 Filipino recipe estimates and 17,174 USDA FoodData Central records. That includes SR Legacy, FNDDS and selected branded products. FoodData Central publishes its data under CC0. Each USDA record stores its FDC ID and source link.

The Filipino estimates are calculated from ingredient weights and USDA nutrient values. The ingredient lists and estimated serving amounts are in the generator. Recipes, edible portions and cooking yields vary. Use the package label when tracking a specific product. Portion keeps unknown macros separate from zero.

## Rebuild the database

Download the USDA CSV archives identified in the generator from [FoodData Central](https://fdc.nal.usda.gov/download-datasets/). The original archives are unnecessary at runtime.

```sh
python3 tools/build_food_catalog.py --sr /path/to/sr.zip --survey /path/to/survey.zip --brand /path/to/brand.zip
python3 tools/build_food_database.py
```

The APK bundles the indexed SQLite file. The JSON files support regeneration. The app copies catalog rows in one transaction on first launch or upgrade, and checks the seed version on later launches.

[USDA data terms](https://fdc.nal.usda.gov/api-guide/)
