import json
import sqlite3
import unittest
from build_off_ph_catalog import DATABASE, SOURCE, convert, grams
from build_food_database import ROOT, SEED_RECIPE_NAMES
from build_food_catalog import RECIPES, FILIPINO_RECIPES, RECIPE_PIECES


class CatalogTests(unittest.TestCase):
    def test_off_source_and_index(self):
        foods = [json.loads(line) for line in SOURCE.read_text(encoding='utf-8').splitlines()]
        self.assertEqual(len(foods), len({f['id'] for f in foods}))
        self.assertGreater(len(foods), 1000)
        with sqlite3.connect(f'file:{DATABASE}?mode=ro', uri=True) as db:
            self.assertEqual(db.execute('PRAGMA integrity_check').fetchone()[0], 'ok')
            self.assertEqual(db.execute('SELECT count(*) FROM foods').fetchone()[0], len(foods))
            for food in foods:
                row = db.execute('SELECT data FROM foods WHERE barcode=?', (food['barcode'],)).fetchone()
                self.assertEqual(json.loads(row[0]), food)
                self.assertEqual(food['id'], 'off:' + food['barcode'])
                self.assertEqual(food['basisQuantity'], 100)
                self.assertIsNotNone(food['nutrition']['kcal'])
                self.assertTrue(food['sourceUrl'].endswith('/' + food['barcode']))

    def test_conversion_rejects_ambiguous_units_and_unknown_energy(self):
        row = dict(code='4006381333931', product_name='Test', countries_tags='en:philippines',
                   quantity='250 g', serving_size='25 g', **{'energy-kcal_100g': '100'})
        self.assertEqual(convert(row)['units'][0]['basisQuantity'], 25)
        self.assertIsNone(convert({**row, 'quantity': '250 ml'}))
        self.assertIsNone(convert({**row, 'energy-kcal_100g': ''}))
        self.assertIsNone(convert({**row, 'code': '4006381333932'}))
        self.assertIsNone(grams('1 cup'))
        self.assertIsNone(convert(row)['nutrition']['protein'])

    def test_stable_seed_ids_and_recipe_lineage(self):
        with sqlite3.connect(ROOT / 'assets/food_catalog_v3.sqlite') as db:
            for food_id in SEED_RECIPE_NAMES:
                row = db.execute('SELECT data FROM foods WHERE id=?', (food_id,)).fetchone()
                self.assertIsNotNone(row)
                food = json.loads(row[0])
                self.assertIn('estimate', food['source'])
                self.assertTrue(food['estimated'])
            for name in ('Tapsilog', 'Longsilog', 'Pork siomai-style dumplings', 'Pork dinuguan-style stew'):
                row = db.execute('SELECT data FROM foods WHERE name=?', (name,)).fetchone()
                self.assertIsNotNone(row)
                self.assertGreater(json.loads(row[0])['nutrition']['kcal'], 0)

    def test_recipe_servings_and_pieces_match_edible_yields(self):
        recipes = json.loads((ROOT / 'assets/filipino_recipes.json').read_text())
        yields = {name: weight for name, _, _, weight in RECIPES + FILIPINO_RECIPES}
        self.assertTrue(set(RECIPE_PIECES).issubset(yields))
        for food in recipes:
            units = {u['unit']: u for u in food['units']}
            self.assertEqual(units['serving']['basisQuantity'], yields[food['name']])
            if food['name'] in RECIPE_PIECES:
                self.assertAlmostEqual(
                    units['piece']['basisQuantity'] * RECIPE_PIECES[food['name']],
                    yields[food['name']], places=3)
            else:
                self.assertNotIn('piece', units)


if __name__ == '__main__':
    unittest.main()
