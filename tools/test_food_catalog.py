import json
import sqlite3
import unittest
from build_off_ph_catalog import DATABASE, SOURCE, convert, grams, measure, serving_measure, container_type
from build_food_database import ROOT, SEED_RECIPE_NAMES
from build_food_catalog import RECIPES, FILIPINO_RECIPES, RECIPE_PIECES


class CatalogTests(unittest.TestCase):
    def test_off_source_and_index(self):
        foods = [json.loads(line) for line in SOURCE.read_text(encoding='utf-8').splitlines()]
        self.assertEqual(len(foods), len({f['id'] for f in foods}))
        self.assertGreater(len(foods), 1000)
        self.assertEqual(len(foods), 3743)
        liquids = [f for f in foods if f['basisUnit'] == 'mL']
        self.assertEqual(len(liquids), 604)
        self.assertTrue(any(u['unit'] == 'can' for f in liquids for u in f['units']))
        self.assertTrue(any(u['unit'] == 'bottle' for f in liquids for u in f['units']))
        self.assertTrue(any(u['unit'] == 'serving' for f in liquids for u in f['units']))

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

    def test_drink_measures_and_containers(self):
        row = dict(code='4006381333931', product_name='Test drink',
                   countries_tags='en:philippines', quantity='330 ml',
                   serving_size='250 ml', packaging_tags='en:aluminium-cans',
                   **{'energy-kcal_100g': '44'})
        food = convert(row)
        self.assertEqual(food['basisUnit'], 'mL')
        self.assertEqual(food['units'], [
            {'unit': 'serving', 'quantity': 1, 'basisQuantity': 250},
            {'unit': 'can', 'quantity': 1, 'basisQuantity': 330}])
        self.assertAlmostEqual(food['nutrition']['kcal'] * 330 / 100, 145.2)
        self.assertEqual(convert({**row, 'quantity': '0.5 L',
                                 'serving_size': '1 bottle (500 ml)',
                                 'packaging_tags': ''})['units'][-1]['unit'], 'bottle')
        self.assertEqual(convert({**row, 'packaging_tags': ''})['units'][-1]['unit'], 'package')
        self.assertIsNone(convert({**row, 'serving_size': '250 g'}))
        self.assertIsNone(convert({**row, 'quantity': '6 x 330 ml'}))
        self.assertIsNone(convert({**row, 'quantity': 'unknown', 'serving_size': '1 glass'}))
        self.assertEqual(measure('1,5 L'), (1500, 'mL'))
        self.assertEqual(serving_measure('1 glass (250 ml)'), ((250, 'mL'), 'glass'))
        self.assertIsNone(container_type('en:plastic-bottles,en:aluminium-cans'))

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
