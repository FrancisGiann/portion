"""Build offline foods from USDA FDC CSV archives (public domain, CC0).

Usage: python3 tools/build_food_catalog.py --sr /path/sr.zip --survey /path/survey.zip
       [--brand /path/brand.zip]
Source releases and recipe assumptions are documented in FOOD_CATALOG.md.
"""
import argparse
import csv
import io
import json
import math
import re
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
NUTRIENTS = {'1008': 'kcal', '1003': 'protein', '1005': 'carbs', '1004': 'fat',
             '208': 'kcal', '203': 'protein', '205': 'carbs', '204': 'fat'}

def rows(z, filename):
    name = next(n for n in z.namelist() if n.endswith('/' + filename))
    with z.open(name) as binary, io.TextIOWrapper(binary, encoding='utf-8-sig', newline='') as stream:
        yield from csv.DictReader(stream)

def finite(value):
    try:
        n = float(value)
        return n if math.isfinite(n) and n >= 0 else None
    except (ValueError, TypeError):
        return None

def portions(z, ids):
    result = {}
    for row in rows(z, 'food_portion.csv'):
        fid = row['fdc_id']
        if fid not in ids or fid in result:
            continue
        grams = finite(row['gram_weight'])
        amount = finite(row['amount'])
        label = row['portion_description'].strip() or row['modifier'].strip()
        # Use only unambiguous household measures. Gram weights refer to the
        # entire stated portion, including its quantity.
        match = re.fullmatch(r'(\d+(?:\.\d+)?)\s+(cup|cups|tbsp|tsp|tablespoon|teaspoon|piece|slice|oz|fl oz)', label, re.I)
        if match:
            amount, label = float(match[1]), match[2].lower()
        elif label.lower() not in ('cup', 'tbsp', 'tsp', 'tablespoon', 'teaspoon', 'piece', 'slice', 'oz', 'fl oz') or not amount:
            continue
        if grams and amount:
            result[fid] = [{'unit': label, 'quantity': amount, 'basisQuantity': grams}]
    return result

def generic(path, release):
    with zipfile.ZipFile(path) as z:
        foods = {r['fdc_id']: r['description'].strip() for r in rows(z, 'food.csv')
                 if r['description'].strip()}
        nutrients = {}
        for r in rows(z, 'food_nutrient.csv'):
            nid = r['nutrient_id']
            if nid in NUTRIENTS:
                value = finite(r['amount'])
                if value is not None:
                    nutrients.setdefault(r['fdc_id'], {})[NUTRIENTS[nid]] = value
        units = portions(z, foods)
        return make_foods(foods, nutrients, units, release)

def make_foods(names, nutrients, units, release, brands=None, codes=None):
    result = []
    for fid, name in names.items():
        n = nutrients.get(fid, {})
        if 'kcal' not in n:
            continue
        food = {
            'id': 'usda:' + fid, 'name': name,
            'source': 'USDA FoodData Central · ' + release,
            'sourceId': fid, 'basisUnit': 'g', 'basisQuantity': 100,
            'nutrition': {k: n.get(k) for k in ('kcal', 'protein', 'carbs', 'fat')},
            'units': units.get(fid, []), 'estimated': True,
            'brand': (brands or {}).get(fid, ''),
            'aliases': (codes or {}).get(fid, ''),
            'sourceUrl': 'https://fdc.nal.usda.gov/food-details/' + fid + '/nutrients',
        }
        result.append(food)
    return result

BRANDS = re.compile(
    r'lucky me|monde nissin|century tuna|century pacific|purefoods|san miguel|'
    r'ufc|datu puti|mama sita|mega sardines|bear brand|skyflakes|rebisco|'
    r'nestle philippines|cdo|tocino|philippine brand|lucky me|oishi|milo|'
    r'nescafe|jufran|del monte|knorr|ajinomoto', re.I)

def branded(path):
    with zipfile.ZipFile(path) as z:
        brands, codes = {}, {}
        for r in rows(z, 'branded_food.csv'):
            brand = r['brand_name'].strip() or r['brand_owner'].strip()
            if (not BRANDS.search(brand) or r['serving_size_unit'].lower() != 'g'
                    or r.get('discontinued_date', '').strip()):
                continue
            fid = r['fdc_id']
            brands[fid] = brand
            codes[fid] = r['gtin_upc'].strip()
        names = {}
        for r in rows(z, 'food.csv'):
            if r['fdc_id'] in brands:
                names[r['fdc_id']] = r['description'].strip()
        nutrients = {}
        for r in rows(z, 'food_nutrient.csv'):
            fid, nid = r['fdc_id'], r['nutrient_id']
            if fid in names and nid in NUTRIENTS:
                value = finite(r['amount'])
                if value is not None:
                    nutrients.setdefault(fid, {})[NUTRIENTS[nid]] = value
        return make_foods(names, nutrients, {}, 'Branded 2023-10', brands, codes)

def canonical_barcode(value):
    if len(value) == 14 and value.startswith('0'):
        value = value[1:]
    if len(value) == 12:
        value = '0' + value
    if not value.isdigit() or len(value) not in (8, 13):
        return None
    check = sum(int(n) * (3 if (len(value) - 2 - i) % 2 == 0 else 1)
                for i, n in enumerate(value[:-1]))
    return value if (10 - check % 10) % 10 == int(value[-1]) else None

def write_catalog(foods):
    out = ROOT / 'assets' / 'usda'
    out.mkdir(exist_ok=True)
    for p in out.glob('*.json'):
        p.unlink()
    for food in foods:
        if food.get('brand'):
            food['barcode'] = canonical_barcode(food.get('aliases', ''))
    foods.sort(key=lambda f: int(f['sourceId']))
    files = []
    for start in range(0, len(foods), 500):
        name = f'{start // 500:03}.json'
        (out / name).write_text(json.dumps(foods[start:start+500], ensure_ascii=False,
                                         separators=(',', ':')), encoding='utf-8')
        files.append('assets/usda/' + name)
    (out / 'manifest.json').write_text(json.dumps(files), encoding='utf-8')
    print(f'{len(foods)} USDA foods in {len(files)} chunks')

# Ingredient IDs refer to the SR Legacy or FNDDS releases above. Weights are
# edible prepared grams unless explicitly noted in FOOD_CATALOG.md.
INGREDIENTS = {
 'chicken': '171451', 'pork': '167855', 'belly': '167812',
 'beef': '171794', 'milkfish': '171995', 'mackerel': '171994',
 'tuna': '171986', 'rice': '168878', 'tomato': '170457',
 'onion': '170000', 'garlic': '169230', 'oil': '172336',
 'potato': '170438', 'carrot': '170394', 'cabbage': '169976',
 'beans': '169141', 'coconut': '170173', 'mung': '174257',
 'egg': '173424', 'rice_noodles': '168914', 'pasta': '168928',
 'milk': '171265', 'sugar': '169655', 'corn': '168399',
 'banana': '173944', 'flour': '168894', 'soy': '172473',
 'vinegar': '172237', 'ginger': '169231', 'lemon': '167747',
 'spinach': '168463', 'eggplant': '169229', 'chayote': '169344',
 'okra': '169261', 'bitter': '2709878', 'papaya': '169926',
 'sweetpotato': '168484', 'squash': '170127', 'pepper': '170108',
 'riceflour': '169714', 'tapioca': '169717', 'fishsauce': '2706457',
 'coconutwater': '2707572', 'salt': '173468', 'peanuts': '172430',
 'cocoa': '169593', 'glutinous': '169711', 'shrimp': '175180',
 'chitterlings': '167856', 'water': '173647', 'butter': '173410',
 'tofu': '172449', 'radish': '169276', 'sardine': '175140', 'cheese': '170899',
}

# Names, aliases, ingredient weights and optional assumed final yield in grams.
RECIPES = [
 ('Chicken tinola', 'tinolang manok ginger chicken soup', 'chicken:120 chayote:90 ginger:8 onion:12 garlic:4 fishsauce:5 oil:4', 400),
 ('Beef nilaga', 'nilagang baka boiled beef soup', 'beef:120 potato:90 cabbage:60 onion:15', 400),
 ('Bulalo-style beef soup', 'bulalo beef shank corn soup', 'beef:130 corn:60 cabbage:50 onion:15', 400),
 ('Bistek Tagalog', 'Filipino beef steak soy calamansi', 'beef:120 onion:35 soy:12 lemon:8 oil:5', 180),
 ('Pork menudo', 'menudong baboy tomato pork stew', 'pork:110 potato:65 carrot:35 tomato:60 onion:15 garlic:4 oil:6', 290),
 ('Chicken afritada', 'afritadang manok tomato chicken stew', 'chicken:120 potato:70 carrot:30 tomato:65 pepper:25 oil:6', 310),
 ('Beef kaldereta', 'caldereta kaldaretang baka beef stew', 'beef:120 potato:65 tomato:75 pepper:25 onion:15 oil:7', 300),
 ('Beef mechado', 'mechadong baka tomato beef stew', 'beef:130 potato:65 tomato:65 onion:20 oil:7', 287),
 ('Chicken inasal', 'inasal grilled chicken Bacolod', 'chicken:145 vinegar:10 ginger:5 garlic:4 oil:7 salt:1', 165),
 ('Ginisang giniling', 'ground pork giniling tomato mince', 'pork:110 potato:50 tomato:45 carrot:25 onion:15 oil:5', 250),
 ('Pork barbecue', 'barbecued pork skewers baboy BBQ', 'pork:140 soy:12 sugar:8 lemon:7 oil:5', 160),
 ('Paksiw na bangus', 'milkfish vinegar paksiw', 'milkfish:140 vinegar:20 ginger:5 garlic:4 pepper:10', 200),
 ('Daing na bangus', 'marinated fried milkfish', 'milkfish:140 vinegar:10 garlic:4 oil:7', 155),
 ('Fried galunggong-style fish', 'galunggong round scad fried fish', 'mackerel:140 oil:7 salt:1', 145),
 ('Pinakbet', 'pakbet mixed vegetables bagoong', 'squash:65 eggplant:45 okra:40 beans:35 tomato:30 pork:35 onion:10 fishsauce:5 oil:5', 270),
 ('Ginataang gulay', 'vegetables coconut milk ginataan', 'coconut:75 squash:85 beans:55 onion:10 fishsauce:4', 229),
 ('Ginisang monggo', 'munggo mung bean stew', 'mung:130 spinach:35 tomato:35 pork:35 onion:12 oil:5', 252),
 ('Laing-style coconut greens', 'ginataang dahon greens coconut', 'spinach:120 coconut:80 onion:15 ginger:5 oil:4 fishsauce:4', 220),
 ('Pancit bihon', 'rice vermicelli noodles pancit guisado', 'rice_noodles:160 chicken:55 cabbage:35 carrot:25 onion:12 oil:6 soy:8', 301),
 ('Pancit canton', 'egg noodles pancit guisado', 'pasta:160 pork:55 cabbage:35 carrot:25 onion:12 oil:6 soy:8', 301),
 ('Palabok-style rice noodles', 'pancit palabok shrimp sauce', 'rice_noodles:150 shrimp:55 egg:30 garlic:4 oil:7 fishsauce:5', 251),
 ('Arroz caldo', 'arrozcaldo chicken rice ginger congee', 'rice:120 chicken:75 ginger:7 garlic:4 onion:10 oil:4 fishsauce:5', 350),
 ('Champorado', 'chocolate rice porridge', 'glutinous:120 milk:75 sugar:14 cocoa:6 water:45', 260),
 ('Chicken sopas', 'sopas macaroni chicken milk soup', 'pasta:100 chicken:65 milk:70 carrot:25 cabbage:25 onion:10 oil:4', 350),
 ('Sinigang-style fish soup', 'sinigang na isda sour fish soup', 'milkfish:110 tomato:50 radish:40 spinach:35 onion:15 ginger:4 lemon:12 water:74', 340),
 ('Tortang talong', 'eggplant omelette torta', 'eggplant:100 egg:55 oil:8 onion:10', 165),
 ('Lumpiang gulay-style rolls', 'vegetable spring rolls lumpia', 'carrot:50 cabbage:55 flour:30 onion:12 oil:12', 145),
 ('Lumpiang shanghai-style rolls', 'pork spring rolls lumpia', 'pork:100 flour:30 carrot:15 onion:10 oil:12 egg:20', 175),
 ('Kwek kwek-style eggs', 'battered fried eggs street food', 'egg:100 flour:28 oil:12', 135),
 ('Pork isaw-style skewers', 'street food grilled pork intestines barbecue', 'chitterlings:100 soy:10 vinegar:10 sugar:5 oil:5', 125),
 ('Banana cue-style', 'bananacue caramel banana street food', 'banana:120 sugar:18 oil:5', 135),
 ('Turon-style banana rolls', 'banana lumpia dessert', 'banana:100 flour:25 sugar:12 oil:12', 140),
 ('Puto-style rice cakes', 'steamed rice cake puto', 'riceflour:70 milk:35 sugar:16', 120),
 ('Kutsinta-style rice cakes', 'brown steamed rice cake kutsinta', 'riceflour:65 sugar:25', 120),
 ('Bibingka-style rice cake', 'rice cake coconut bibingka', 'riceflour:65 coconut:45 egg:20 sugar:15', 135),
 ('Suman-style rice cake', 'suman coconut sticky rice', 'glutinous:120 coconut:45 sugar:10', 160),
 ('Ensaymada-style sweet bread', 'ensaimada butter cheese bread', 'flour:65 egg:20 milk:20 sugar:15 butter:9', 110),
 ('Halo-halo-style dessert', 'halo halo shaved ice milk dessert', 'banana:45 corn:35 sweetpotato:35 milk:65 sugar:18 water:102', 300),
 ('Buko juice with sago', 'coconut water tapioca drink', 'coconutwater:220 tapioca:15 sugar:10', 245),
 ('Ginisang sardinas-style fish', 'sardines tomato garlic fish', 'sardine:110 tomato:55 onion:15 garlic:4 oil:5', 189),
 ('Ginataang kalabasa', 'squash coconut milk', 'squash:120 coconut:65 onion:12 garlic:4 oil:4', 205),
 ('Ginisang ampalaya', 'bitter melon with egg', 'bitter:100 egg:50 tomato:35 onion:12 oil:5', 202),
 ('Arroz a la cubana-style', 'ground beef rice egg banana', 'beef:85 rice:100 egg:45 banana:40 tomato:25 oil:4', 299),
 ('Tuna rice bowl', 'tuna kanin rice bowl', 'tuna:90 rice:140 onion:10 tomato:25 oil:4', 269),
 ('Chicken adobo-style', 'adobong manok soy vinegar garlic', 'chicken:145 soy:15 vinegar:15 garlic:6 oil:5', 180),
 ('Pork adobo-style', 'adobong baboy soy vinegar garlic', 'pork:145 soy:15 vinegar:15 garlic:6 oil:5', 180),
 ('Pork sisig-style', 'sisig chopped pork', 'pork:140 onion:25 lemon:8 oil:5', 178),
 ('Chicken rice porridge', 'lugaw congee rice', 'rice:140 chicken:45 ginger:6 onion:10 oil:3', 300),
 ('Ginisang sayote', 'chayote sautéed vegetables', 'chayote:150 pork:40 onion:12 garlic:4 oil:5', 211),
 ('Taho-style tofu dessert', 'silken tofu arnibal sago', 'tofu:140 sugar:20 tapioca:12 water:45', 217),
 ('Pork sinigang-style soup', 'sinigang na baboy sour soup', 'pork:110 radish:45 okra:30 tomato:40 spinach:25 lemon:15 water:135', 400),
 ('Chicken barbecue skewers', 'chicken inihaw street food', 'chicken:140 soy:12 vinegar:10 sugar:7 oil:5', 174),
 ('Maja blanca-style', 'coconut corn pudding', 'coconut:80 corn:45 sugar:15 flour:12', 150),
]

def recipe_foods(foods):
    lookup = {f['sourceId']: f for f in foods}
    result = []
    for name, aliases, spec, yield_g in RECIPES:
        ingredients = []
        for item in spec.split():
            key, amount = item.split(':')
            grams = float(amount)
            if not grams:
                continue
            fid = INGREDIENTS[key]
            ingredients.append((lookup[fid]['nutrition'], grams))
        total = {}
        for nutrient in ('kcal', 'protein', 'carbs', 'fat'):
            if any(n[nutrient] is None for n, _ in ingredients):
                total[nutrient] = None
            else:
                total[nutrient] = round(sum(n[nutrient] * g / 100 for n, g in ingredients) * 100 / yield_g, 2)
        if total['kcal'] is None:
            raise ValueError(f'Missing energy for {name}')
        result.append({
            'id': 'ph:recipe:' + re.sub(r'[^a-z0-9]+', '-', name.lower()).strip('-'),
            'name': name, 'aliases': aliases, 'source': 'Portion recipe estimate · USDA FDC ingredients',
            'sourceId': 'recipe:' + name, 'basisUnit': 'g', 'basisQuantity': 100,
            'nutrition': total, 'estimated': True,
            'units': [{'unit': 'bowl', 'quantity': 1, 'basisQuantity': 250}] if 'soup' in name.lower() or 'porridge' in name.lower() else [],
            'sourceUrl': 'https://fdc.nal.usda.gov/download-datasets/',
        })
    return result

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--sr', required=True)
    parser.add_argument('--survey', required=True)
    parser.add_argument('--brand')
    args = parser.parse_args()
    foods = generic(args.sr, 'SR Legacy 2018') + generic(args.survey, 'FNDDS 2021–2023')
    recipes = recipe_foods(foods)
    (ROOT / 'assets' / 'filipino_recipes.json').write_text(
        json.dumps(recipes, ensure_ascii=False, separators=(',', ':')), encoding='utf-8')
    if args.brand:
        foods += branded(args.brand)
    write_catalog(foods)
    print(f'{len(recipes)} Filipino recipe estimates')

if __name__ == '__main__':
    main()
