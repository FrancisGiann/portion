"""Build the indexed offline SQLite asset from the generated food JSON files.

Run after build_food_catalog.py. Uses Python's standard library only.
"""
import glob
import json
import re
import sqlite3
from pathlib import Path
from build_food_catalog import RECIPES

ROOT = Path(__file__).resolve().parents[1]

# Keep legacy IDs stable while replacing unverified menu estimates with
# reproducible ingredient estimates. Display names explicitly identify styles.
SEED_RECIPE_NAMES = {
    'ph:chicken-adobo': ('Chicken adobo-style', 'Chicken adobo'),
    'ph:pork-adobo': ('Pork adobo-style', 'Pork adobo'),
    'ph:sinigang': ('Pork sinigang-style soup', 'Pork sinigang'),
    'ph:sisig': ('Pork sisig-style', 'Sisig'),
    'ph:kare-kare': ('Pork kare-kare-style stew', 'Kare-kare'),
    'ph:longganisa': ('Longganisa-style sausage', 'Lucban longganisa'),
    'ph:tortang-talong': ('Tortang talong', 'Tortang talong'),
    'ph:lumpia': ('Lumpiang shanghai-style rolls', 'Lumpia Shanghai'),
    'ph:taho': ('Taho-style tofu dessert', 'Taho'),
    'ph:turon': ('Turon-style banana rolls', 'Turon'),
    'ph:chickenjoy': ('Fried chicken, fast-food style', 'Chickenjoy-style fried chicken Jollibee'),
    'ph:chicken-mcdo': ('Fried chicken, fast-food style', 'Chicken McDo-style McDonalds'),
    'ph:jolly-spaghetti': ('Spaghetti, fast-food style', 'Jolly Spaghetti-style Jollibee'),
    'ph:mcspaghetti': ('Spaghetti, fast-food style', 'McSpaghetti-style McDonalds'),
    'ph:burger-steak': ('Burger steak, fast-food style', 'Burger Steak-style Jollibee'),
    'ph:yumburger': ('Hamburger, fast-food style', 'Yumburger-style Jollibee'),
    'ph:pm1': ('Grilled chicken with rice, fast-food style', 'PM1-style Mang Inasal'),
    'ph:chao-fan': ('Chinese-style fried rice with pork', 'Chao Fan-style Chowking'),
}

def merge_seed_recipes(base, recipes):
    by_name = {f['name']: f for f in recipes}
    used = set()
    existing_recipe_names = {r[0] for r in RECIPES}
    merged = []
    for original in base:
        mapping = SEED_RECIPE_NAMES.get(original['id'])
        if mapping is None:
            merged.append(original)
            continue
        name, display = mapping
        recipe = by_name[name]
        used.add(name)
        merged.append({**recipe, 'id': original['id'], 'name': display,
                       'aliases': recipe['aliases'] + ' ' + original.get('aliases', '')})
    # Earlier recipe IDs remain available to saved combinations and servings.
    return merged + [f for f in recipes if f['name'] not in used or
                     f['name'] in existing_recipe_names]

def normalize(value):
    groups = {'áàâäãåā': 'a', 'çćč': 'c', 'éèêëē': 'e', 'íìîïī': 'i',
              'ñń': 'n', 'óòôöõō': 'o', 'úùûüū': 'u', 'ýÿ': 'y'}
    value = value.lower()
    for chars, replacement in groups.items():
        for char in chars:
            value = value.replace(char, replacement)
    return re.sub('[^a-z0-9]+', ' ', value).strip()

def build(foods):
    path = ROOT / 'assets' / 'food_catalog_v3.sqlite'
    path.unlink(missing_ok=True)
    db = sqlite3.connect(path)
    db.executescript("""
      CREATE TABLE foods(id TEXT PRIMARY KEY, name TEXT NOT NULL, aliases TEXT NOT NULL,
        data TEXT NOT NULL, sortKey TEXT NOT NULL DEFAULT '', rank INTEGER NOT NULL DEFAULT 0,
        barcode TEXT);
      CREATE TABLE food_tokens(token TEXT NOT NULL, foodId TEXT NOT NULL,
        PRIMARY KEY(token,foodId)) WITHOUT ROWID;
    """)
    with db:
        for f in foods:
            rank = 0 if f['id'].startswith('ph:') else 1 if f['id'].startswith('custom:') else 3 if f.get('brand') else 2
            name, aliases, brand = f['name'], f.get('aliases', ''), f.get('brand', '')
            db.execute('INSERT INTO foods VALUES (?,?,?,?,?,?,?)',
                       (f['id'], name, aliases + ' ' + brand, json.dumps(f, ensure_ascii=False, separators=(',', ':')),
                        normalize(name), rank, f.get('barcode')))
            db.executemany('INSERT INTO food_tokens VALUES (?,?)',
                           ((token, f['id']) for token in set(normalize(name + ' ' + aliases + ' ' + brand).split())))
    db.executescript("""
      CREATE INDEX foods_browse ON foods(rank,sortKey,id);
      CREATE INDEX foods_barcode ON foods(barcode);
      CREATE INDEX food_tokens_food ON food_tokens(foodId);
      VACUUM;
      ANALYZE;
    """)
    print(f'{len(foods)} foods, {db.execute("SELECT count(*) FROM food_tokens").fetchone()[0]} tokens, {path.stat().st_size} bytes')
    db.close()

if __name__ == '__main__':
    base = json.loads((ROOT / 'assets/ph_foods.json').read_text())['foods']
    recipes = json.loads((ROOT / 'assets/filipino_recipes.json').read_text())
    catalog = [f for path in sorted(glob.glob(str(ROOT / 'assets/usda/[0-9]*.json')))
               for f in json.loads(Path(path).read_text())]
    build(merge_seed_recipes(base, recipes) + catalog)
