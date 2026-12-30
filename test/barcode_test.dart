import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:calorie_tracker/data/barcode.dart';
import 'package:calorie_tracker/data/models.dart';
import 'package:calorie_tracker/data/online.dart';
import 'package:calorie_tracker/data/store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';

const upc = '036000291452';
const ean = '0036000291452';

class _MemoryDatabase extends Fake implements Database {
  final Map<String, Map<String, Object?>> foods = {};

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) async {
    expect(table, 'foods');
    if (where == 'barcode = ?') {
      return foods.values
          .where((f) => f['barcode'] == whereArgs!.single)
          .take(limit ?? 100)
          .toList();
    }
    expect(where, 'id = ?');
    final row = foods[whereArgs!.single];
    return row == null ? [] : [row];
  }

  @override
  Future<T> transaction<T>(
    Future<T> Function(Transaction) action, {
    bool? exclusive,
  }) => action(_MemoryTransaction(foods));
}

class _MemoryTransaction extends Fake implements Transaction {
  final Map<String, Map<String, Object?>> foods;
  _MemoryTransaction(this.foods);
  @override
  Future<int> delete(
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) async => 0;
  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    if (table == 'food_tokens') return 1;
    expect(table, 'foods');
    foods[values['id'] as String] = Map.of(values);
    return 1;
  }
}

class _Online extends OnlineFoods {
  int calls = 0;
  Map<String, dynamic>? product;
  Object? error;
  Completer<void>? wait;
  @override
  Future<Map<String, dynamic>?> barcodeProduct(String code) async {
    calls++;
    if (wait != null) await wait!.future;
    if (error != null) throw error!;
    return product;
  }
}

Map<String, dynamic> product({String code = ean}) => {
  'code': code,
  'product_name': 'Test food',
  'brands': 'Example',
  'nutrition_data_per': '100g',
  'nutriments': {
    'energy-kcal_100g': 130,
    'proteins_100g': 2,
    'carbohydrates_100g': 30,
  },
  'quantity': '500 g',
  'serving_size': '100 g',
};

void main() {
  test('retail validation preserves zeros and expands UPC-E', () {
    expect(canonicalRetailCode(upc), ean);
    expect(canonicalRetailCode(ean), ean);
    expect(canonicalRetailCode(' 96385074 '), '96385074');
    expect(barcodeAliases(ean), [ean, upc]);
    expect(expandUpce('04210007'), '042000001007');
    expect(expandUpce('01234565'), '012345000065');
    for (final invalid in [
      '',
      '123',
      '036000291453',
      '03600029a452',
      '１２３４５６７８',
      '12345678901234',
    ]) {
      expect(canonicalRetailCode(invalid), isNull);
    }
    expect(expandUpce('04210008'), isNull);
    expect(expandUpce('24210007'), isNull);
  });

  test('parses quantities on the same basis and retains unknown macros', () {
    final food = parseBarcodeFood(product(code: upc), ean)!;
    expect(food.id, 'off:$ean');
    expect(food.basisUnit, 'g');
    expect(food.forBasis(250).kcal, 325);
    expect(food.nutrition.fat, isNull);
    expect(food.units.map((u) => u.unit), ['serving', 'package']);
    expect(food.units.last.basisQuantity, 500);
    expect(parseBarcodeFood(product(code: '96385074'), ean), isNull);
    expect(parseBarcodeFood({...product(), 'nutriments': {}}, ean), isNull);
    expect(
      parseBarcodeFood({
        ...product(),
        'nutriments': {'energy-kcal_100g': -1},
      }, ean),
      isNull,
    );
  });

  test('OFF liquid with 100g selector uses declared volume', () {
    final liquid = {
      'code': '5449000000996',
      'product_name': 'Coca-Cola Original',
      'nutrition_data_per': '100g',
      'serving_size': '1 portion (330 ml)',
      'serving_quantity': 330,
      'serving_quantity_unit': 'ml',
      'product_quantity': 330,
      'product_quantity_unit': 'ml',
      'nutriments': {
        'energy-kcal_100g': 44,
        'energy-kcal_serving': 145,
        'fat_100g': 0,
      },
    };
    final food = parseBarcodeFood(liquid, '5449000000996')!;
    expect(food.basisUnit, 'mL');
    expect(food.forBasis(330).kcal, closeTo(145.2, .001));
    expect(food.units.last.basisQuantity, 330);
    expect(food.nutrition.protein, isNull);
    final conflict = parseBarcodeFood({
      ...liquid,
      'serving_quantity_unit': 'g',
    }, '5449000000996');
    expect(conflict, isNull);
  });

  test('explicit liquid containers and servings use measured volume', () {
    final liquid = {
      'code': ean,
      'product_name': 'Test drink',
      'nutrition_data_per': '100g',
      'quantity': '330 ml',
      'serving_size': '250 ml',
      'packaging_tags': ['en:aluminium-cans'],
      'nutriments': {'energy-kcal_100g': 44},
    };
    final food = parseBarcodeFood(liquid, ean)!;
    expect(food.basisUnit, 'mL');
    final can = food.units.singleWhere((u) => u.unit == 'can');
    expect(food.forBasis(can.basisQuantity).kcal, closeTo(145.2, .001));
    final serving = food.units.singleWhere((u) => u.unit == 'serving');
    expect(food.forBasis(serving.basisQuantity).kcal, 110);
    final bottle = parseBarcodeFood({
      ...liquid,
      'quantity': '500 ml',
      'serving_size': '1 bottle (500 ml)',
      'packaging_tags': [],
    }, ean)!;
    expect(
      bottle.units.singleWhere((u) => u.unit == 'bottle').basisQuantity,
      500,
    );
    final unknown = parseBarcodeFood({...liquid, 'packaging_tags': []}, ean)!;
    expect(
      unknown.units.any((u) => u.unit == 'can' || u.unit == 'bottle'),
      isFalse,
    );
    expect(
      unknown.units.singleWhere((u) => u.unit == 'package').basisQuantity,
      330,
    );
  });

  test('serving-only data uses serving macros and verified package ratio', () {
    final food = parseBarcodeFood({
      ...product(),
      'nutrition_data_per': 'serving',
      'serving_size': '25 g',
      'quantity': '100 g',
      'nutriments': {
        'energy-kcal_serving': 50,
        'proteins_serving': 3,
        'fat_100g': 99,
      },
    }, ean)!;
    expect(food.basisUnit, 'serving');
    expect(food.nutrition.protein, 3);
    expect(food.nutrition.fat, isNull);
    expect(food.units.last.basisQuantity, 4);
    final mixed = parseBarcodeFood({
      ...product(),
      'nutrition_data_per': 'serving',
      'serving_size': '25 g',
      'quantity': '500 ml',
      'nutriments': {'energy-kcal_serving': 50},
    }, ean)!;
    expect(mixed.units.any((u) => u.unit == 'package'), isFalse);
  });

  test('uses an explicit counted serving only when its measure matches', () {
    final data = {
      ...product(),
      'serving_size': '4 pieces (40 g)',
      'serving_quantity': 40,
      'serving_quantity_unit': 'g',
    };
    final food = parseBarcodeFood(data, ean)!;
    final piece = food.units.singleWhere((u) => u.unit == 'piece');
    expect(piece.basisQuantity, 10);
    expect(food.forBasis(piece.basisQuantity * 2).kcal, closeTo(26, .001));
    final conflict = parseBarcodeFood({...data, 'serving_quantity': 50}, ean);
    expect(conflict, isNull);
  });

  test(
    'successful lookup persists before portion choice and works offline',
    () async {
      final db = _MemoryDatabase();
      final online = _Online()..product = product(code: upc);
      final lookup = BarcodeLookup(TrackerStore(db), online);
      final result = await lookup.lookup(upc);
      expect(result.status, BarcodeStatus.found);
      expect(online.calls, 1);
      expect(
        jsonDecode(db.foods['off:$ean']!['data'] as String)['sourceId'],
        upc,
      );
      // A new store/lookup simulates reopening the database with networking disabled.
      online.error = const SocketException('offline');
      final reopened = BarcodeLookup(TrackerStore(db), online);
      expect((await reopened.lookup(ean)).status, BarcodeStatus.found);
      expect(online.calls, 1);
    },
  );

  test('legacy OFF IDs and user labels are available offline', () async {
    final db = _MemoryDatabase();
    final store = TrackerStore(db);
    final legacy = Food(
      id: 'off:$upc',
      name: 'Legacy',
      source: 'Open Food Facts',
      sourceId: upc,
      basisUnit: 'g',
      basisQuantity: 100,
      nutrition: const Nutrition(50, null, null, null),
    );
    await store.cacheFood(legacy);
    final online = _Online()..error = const SocketException('offline');
    final lookup = BarcodeLookup(store, online);
    expect((await lookup.lookup(ean)).food!.name, 'Legacy');
    await store.cacheFood(
      Food(
        id: 'barcode:$ean',
        name: 'My label',
        source: 'User-entered label',
        sourceId: ean,
        basisUnit: 'serving',
        basisQuantity: 1,
        nutrition: const Nutrition(70, null, null, null),
      ),
    );
    expect((await lookup.lookup(upc)).food!.name, 'My label');
    expect(online.calls, 0);
  });

  test(
    'deduplicates requests and distinguishes no match, offline and nutrition',
    () async {
      final online = _Online()..wait = Completer<void>();
      final lookup = BarcodeLookup(TrackerStore(_MemoryDatabase()), online);
      final a = lookup.lookup(upc), b = lookup.lookup(ean);
      online.wait!.complete();
      expect((await a).status, BarcodeStatus.notFound);
      expect((await b).status, BarcodeStatus.notFound);
      expect(online.calls, 1);
      online.wait = null;
      online.error = const SocketException('offline');
      expect((await lookup.lookup(ean)).status, BarcodeStatus.unavailable);
      online.error = null;
      online.product = {...product(), 'nutriments': {}};
      expect((await lookup.lookup(ean)).status, BarcodeStatus.invalidNutrition);
      expect((await lookup.lookup('invalid')).status, BarcodeStatus.notFound);
      expect(online.calls, 3);
    },
  );
}
