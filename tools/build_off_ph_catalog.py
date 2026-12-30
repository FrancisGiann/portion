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
SOURCE = ROOT / 'assets/off_ph_20261229_v2.jsonl'
DATABASE = ROOT / 'assets/off_ph_20261229_v2.sqlite'
SNAPSHOT = '2026-12-29'


def amount(value, maximum):
    try:
        n = float(value)
        return round(n, 4) if math.isfinite(n) and 0 <= n <= maximum else None
    except (TypeError, ValueError):
        return None


def measure(text):
    """Read a single explicit measure. Never infer density or multipack size."""
    match = re.fullmatch(r'\s*(\d+(?:[.,]\d+)?)\s*(g|kg|ml|cl|dl|l)\s*', text or '', re.I)
    if not match:
        return None
    value = float(match[1].replace(',', '.'))
    unit = match[2].lower()
    scale = {'g': 1, 'kg': 1000, 'ml': 1, 'cl': 10, 'dl': 100, 'l': 1000}[unit]
    value *= scale
    if not 0 < value <= 5000:
        return None
    return (value, 'g' if unit in ('g', 'kg') else 'mL')


def grams(text):
    value = measure(text)
    return value[0] if value and value[1] == 'g' else None


def serving_measure(text):
    direct = measure(text)
    if direct:
        return direct, None
    # A single named serving with an explicit measure, such as 1 can (330 ml).
    match = re.fullmatch(
        r'\s*1\s+(can|bottle|glass|cup|portion|serving)\s*\(\s*([^()]+)\s*\)\s*',
        text or '', re.I)
    if not match:
        return None, None
    value = measure(match[2])
    return value, match[1].lower() if value else None


def container_type(tags):
    # Packaging can describe several components. Accept an unambiguous can or
    # bottle tag and ignore lids, caps and other packaging components.
    allowed = {
        'en:can': 'can', 'en:cans': 'can', 'en:metal-cans': 'can',
        'en:aluminium-cans': 'can', 'en:aluminum-cans': 'can',
        'en:steel-cans': 'can', 'en:bottle': 'bottle', 'en:bottles': 'bottle',
        'en:plastic-bottles': 'bottle', 'en:glass-bottles': 'bottle',
        'en:pet-bottles': 'bottle',
    }
    types = {allowed[tag.strip()] for tag in (tags or '').split(',') if tag.strip() in allowed}
    return next(iter(types)) if len(types) == 1 else None


def convert(row):
    if 'en:philippines' not in (row.get('countries_tags') or '').split(','):
        return None
    code = canonical_barcode((row.get('code') or '').strip())
    name = (row.get('product_name') or '').strip()
    if not code or not name or (row.get('no_nutrition_data') or '').lower() in ('yes', 'true', '1'):
        return None
    quantity = row.get('quantity') or ''
    serving = row.get('serving_size') or ''
    package = measure(quantity)
    portion, named = serving_measure(serving)
    # A mixed or unparseable quantity that mentions mass or volume can
    # contradict the serving. Avoid interpreting per-100 values across units.
    volume_hint = re.compile(r'\b(?:ml|cl|dl|liters?|litres?|l|fl\s*oz)\b|\d\s*(?:ml|cl|dl|l)\b', re.I)
    mass_hint = re.compile(r'\b(?:g|kg)\b|\d\s*(?:g|kg)\b', re.I)
    if package and portion and package[1] != portion[1]:
        return None
    if not package and quantity and (volume_hint.search(quantity) or mass_hint.search(quantity)):
        return None
    if not portion and serving and (volume_hint.search(serving) or mass_hint.search(serving)):
        return None
    basis = package or portion
    if not basis:
        return None
    # OFF's _100g fields use 100 mL for liquids when quantities are in volume.
    # Only an explicit, consistent quantity supplies the dimension.
    kcal = amount(row.get('energy-kcal_100g'), 900)
    if kcal is None:
        return None
    nutrition = {'kcal': kcal, 'protein': amount(row.get('proteins_100g'), 100),
                 'carbs': amount(row.get('carbohydrates_100g'), 100),
                 'fat': amount(row.get('fat_100g'), 100)}
    units = []
    if portion:
        units.append({'unit': 'serving', 'quantity': 1, 'basisQuantity': portion[0]})
    if package:
        container = container_type(row.get('packaging_tags')) if basis[1] == 'mL' else None
        if basis[1] == 'mL' and named in ('can', 'bottle') and portion and abs(portion[0] - package[0]) < .0001:
            if container is None or container == named:
                container = named
        units.append({'unit': container or 'package', 'quantity': 1, 'basisQuantity': package[0]})
    return {
        'id': 'off:' + code, 'name': name, 'brand': (row.get('brands') or '').strip(),
        'source': 'Open Food Facts · ODbL', 'sourceId': code,
        'sourceUrl': 'https://world.openfoodfacts.org/product/' + code,
        'verifiedAt': SNAPSHOT, 'barcode': code, 'basisUnit': basis[1], 'basisQuantity': 100,
        'nutrition': nutrition, 'estimated': True, 'aliases': '',
        'units': units,
    }


def legacy_mass(row):
    """Retain v1's mass records when a package description is ambiguous."""
    if 'en:philippines' not in (row.get('countries_tags') or '').split(','):
        return None
    code = canonical_barcode((row.get('code') or '').strip())
    name = (row.get('product_name') or '').strip()
    if not code or not name or (row.get('no_nutrition_data') or '').lower() in ('yes', 'true', '1'):
        return None
    quantity, serving = row.get('quantity') or '', row.get('serving_size') or ''
    if re.search(r'\b(?:ml|cl|dl|liters?|litres?|l|fl\s*oz)\b|\d\s*(?:ml|cl|dl|l)\b',
                 quantity + ' ' + serving, re.I):
        return None
    serving_g = grams(serving)
    if not grams(quantity) and not serving_g:
        return None
    kcal = amount(row.get('energy-kcal_100g'), 900)
    if kcal is None:
        return None
    return {
        'id': 'off:' + code, 'name': name, 'brand': (row.get('brands') or '').strip(),
        'source': 'Open Food Facts · ODbL', 'sourceId': code,
        'sourceUrl': 'https://world.openfoodfacts.org/product/' + code,
        'verifiedAt': SNAPSHOT, 'barcode': code, 'basisUnit': 'g', 'basisQuantity': 100,
        'nutrition': {'kcal': kcal, 'protein': amount(row.get('proteins_100g'), 100),
                      'carbs': amount(row.get('carbohydrates_100g'), 100),
                      'fat': amount(row.get('fat_100g'), 100)},
        'estimated': True, 'aliases': '',
        'units': ([{'unit': 'serving', 'quantity': 1, 'basisQuantity': serving_g}]
                  if serving_g else []),
    }


def extract(path):
    count = 0
    with gzip.open(path, 'rb') as dump, SOURCE.open('w', encoding='utf-8') as out:
        header = dump.readline().decode('utf-8-sig').rstrip('\r\n').split('\t')
        needed = {'code', 'product_name', 'brands', 'countries_tags', 'quantity', 'serving_size',
                  'no_nutrition_data', 'packaging_tags', 'energy-kcal_100g', 'proteins_100g',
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
            row = {key: values[index] for key, index in indexes.items()}
            food = convert(row) or legacy_mass(row)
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
