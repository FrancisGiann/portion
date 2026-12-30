"""Build the separate Philippine Open Food Facts ODbL catalog.

Usage:
  python3 tools/build_off_ph_catalog.py --dump /path/en.openfoodfacts.org.products.csv.gz
  python3 tools/build_off_ph_catalog.py --rebuild

The first command streams the official TSV gzip and writes the redistributable
derived JSONL. The second rebuilds SQLite from that JSONL without network access.
"""
import argparse
import csv
import gzip
import json
import math
import re
import sqlite3
from pathlib import Path
from build_food_catalog import canonical_barcode
from build_food_database import normalize

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / 'assets/off_ph_20261229_v1.jsonl'
DATABASE = ROOT / 'assets/off_ph_20261229_v1.sqlite'
SNAPSHOT = '2026-12-29'


def amount(value, maximum):
    try:
        n = float(value)
        return round(n, 4) if math.isfinite(n) and 0 <= n <= maximum else None
    except (TypeError, ValueError):
        return None


def grams(text):
    match = re.fullmatch(r'\s*(\d+(?:[.,]\d+)?)\s*(g|kg)\s*', text or '', re.I)
    if not match:
        return None
    value = float(match[1].replace(',', '.')) * (1000 if match[2].lower() == 'kg' else 1)
    return value if 0 < value <= 5000 else None


def convert(row):
    if 'en:philippines' not in (row.get('countries_tags') or '').split(','):
        return None
    code = canonical_barcode((row.get('code') or '').strip())
    name = (row.get('product_name') or '').strip()
    if not code or not name or (row.get('no_nutrition_data') or '').lower() in ('yes', 'true', '1'):
        return None
    # OFF's _100g fields can represent 100 ml for liquids. Require an explicit
    # mass on the package or serving, and reject volume indications.
    quantity = row.get('quantity') or ''
    serving = row.get('serving_size') or ''
    if re.search(r'\b(?:ml|cl|dl|liters?|litres?|l|fl\s*oz)\b|\d\s*(?:ml|cl|dl|l)\b',
                 quantity + ' ' + serving, re.I):
        return None
    serving_g = grams(serving)
    if not grams(quantity) and not serving_g:
        return None
    kcal = amount(row.get('energy-kcal_100g'), 900)
    if kcal is None:
        return None
    nutrition = {'kcal': kcal, 'protein': amount(row.get('proteins_100g'), 100),
                 'carbs': amount(row.get('carbohydrates_100g'), 100),
                 'fat': amount(row.get('fat_100g'), 100)}
    return {
        'id': 'off:' + code, 'name': name, 'brand': (row.get('brands') or '').strip(),
        'source': 'Open Food Facts · ODbL', 'sourceId': code,
        'sourceUrl': 'https://world.openfoodfacts.org/product/' + code,
        'verifiedAt': SNAPSHOT, 'barcode': code, 'basisUnit': 'g', 'basisQuantity': 100,
        'nutrition': nutrition, 'estimated': True, 'aliases': '',
        'units': ([{'unit': 'serving', 'quantity': 1, 'basisQuantity': serving_g}]
                  if serving_g else []),
    }


def extract(path):
    count = 0
    with gzip.open(path, 'rb') as dump, SOURCE.open('w', encoding='utf-8') as out:
        header = dump.readline().decode('utf-8-sig').rstrip('\r\n').split('\t')
        needed = {'code', 'product_name', 'brands', 'countries_tags', 'quantity', 'serving_size',
                  'no_nutrition_data', 'energy-kcal_100g', 'proteins_100g',
                  'carbohydrates_100g', 'fat_100g'}
        if not needed.issubset(header):
            raise ValueError('Unexpected OFF export columns')
        indexes = {key: header.index(key) for key in needed}
        for line in dump:
            if b'en:philippines' not in line:
                continue
            values = line.decode('utf-8').rstrip('\r\n').split('\t')
            if len(values) != len(header):
                continue
            food = convert({key: values[index] for key, index in indexes.items()})
            if food:
                out.write(json.dumps(food, ensure_ascii=False, separators=(',', ':')) + '\n')
                count += 1
    print('Extracted', count, 'products', flush=True)


def build():
    DATABASE.unlink(missing_ok=True)
    db = sqlite3.connect(DATABASE)
    db.executescript("""
      CREATE TABLE foods(id TEXT PRIMARY KEY, name TEXT NOT NULL, aliases TEXT NOT NULL,
        data TEXT NOT NULL, sortKey TEXT NOT NULL, rank INTEGER NOT NULL, barcode TEXT);
      CREATE TABLE food_tokens(token TEXT NOT NULL, foodId TEXT NOT NULL,
        PRIMARY KEY(token, foodId)) WITHOUT ROWID;
    """)
    with db, SOURCE.open(encoding='utf-8') as source:
        for line in source:
            food = json.loads(line)
            name, brand = food['name'], food['brand']
            db.execute('INSERT INTO foods VALUES (?,?,?,?,?,?,?)',
                       (food['id'], name, brand, line.strip(), normalize(name), 4, food['barcode']))
            db.executemany('INSERT INTO food_tokens VALUES (?,?)',
                           ((token, food['id']) for token in set(normalize(name + ' ' + brand).split())))
    db.executescript("""
      CREATE INDEX foods_browse ON foods(rank,sortKey,id);
      CREATE INDEX foods_barcode ON foods(barcode);
      CREATE INDEX food_tokens_food ON food_tokens(foodId);
      VACUUM;
      ANALYZE;
    """)
    print('Built', db.execute('SELECT count(*) FROM foods').fetchone()[0], 'products', flush=True)
    db.close()


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument('--dump')
    group.add_argument('--rebuild', action='store_true')
    args = parser.parse_args()
    if args.dump:
        extract(args.dump)
    build()
