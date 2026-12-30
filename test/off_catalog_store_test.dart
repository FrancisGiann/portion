import 'dart:convert';

import 'package:calorie_tracker/data/models.dart';
import 'package:calorie_tracker/data/store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';

Map<String, Object?> row(String id, String name, int rank, String barcode) {
  final food = Food(
    id: id,
    name: name,
    source: 'Open Food Facts',
    sourceId: barcode,
    barcode: barcode,
    basisUnit: 'g',
    basisQuantity: 100,
    nutrition: const Nutrition(100, null, null, null),
  );
  return {
    'id': id,
    'rank': rank,
    'sortKey': name.toLowerCase(),
    'data': jsonEncode(food.toJson()),
    'barcode': barcode,
  };
}

class CatalogDatabase extends Fake implements Database {
  final List<Map<String, Object?>> rows;
  CatalogDatabase(this.rows);

  @override
  Future<List<Map<String, Object?>>> rawQuery(
    String sql, [
    List<Object?>? arguments,
  ]) async {
    final args = arguments ?? [];
    final hasOffset = sql.contains('OFFSET ?');
    final limit = args[args.length - (hasOffset ? 2 : 1)] as int;
    final offset = hasOffset ? args.last as int : 0;
    var result = [...rows];
    if (sql.contains('f.rank > ?')) {
      final cursorRank = args[args.length - (hasOffset ? 7 : 6)] as int;
      final cursorName = args[args.length - (hasOffset ? 5 : 4)] as String;
      final cursorId = args[args.length - (hasOffset ? 3 : 2)] as String;
      result = result.where((r) {
        final rank = r['rank'] as int;
        final name = r['sortKey'] as String;
        return rank > cursorRank ||
            (rank == cursorRank &&
                (name.compareTo(cursorName) > 0 ||
                    (name == cursorName &&
                        (r['id'] as String).compareTo(cursorId) > 0)));
      }).toList();
    }
    result.sort((a, b) {
      final rank = (a['rank'] as int).compareTo(b['rank'] as int);
      if (rank != 0) return rank;
      final name = (a['sortKey'] as String).compareTo(b['sortKey'] as String);
      return name == 0
          ? (a['id'] as String).compareTo(b['id'] as String)
          : name;
    });
    return result.skip(offset).take(limit).toList();
  }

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
    final filtered = rows.where((r) {
      if (where!.startsWith('id IN')) return whereArgs!.contains(r['id']);
      if (where == 'id = ?') return r['id'] == whereArgs!.first;
      if (where == 'barcode = ?') return r['barcode'] == whereArgs!.first;
      return false;
    });
    return filtered
        .take(limit ?? rows.length)
        .map(
          (r) => columns == null
              ? r
              : {for (final column in columns) column: r[column]},
        )
        .toList();
  }
}

void main() {
  test('validated volume catalog supersedes stale OFF cache but preserves user labels', () async {
    Map<String, Object?> drink(
      String source,
      String basis,
      List<PortionUnit> units,
    ) {
      final f = Food(
        id: 'off:1',
        name: 'Drink',
        source: source,
        sourceId: '1',
        barcode: '1',
        basisUnit: basis,
        basisQuantity: 100,
        nutrition: const Nutrition(44, null, null, null),
        units: units,
      );
      return {
        'id': f.id,
        'rank': 3,
        'sortKey': 'drink',
        'barcode': '1',
        'data': jsonEncode(f.toJson()),
      };
    }

    final old = drink('Open Food Facts', 'g', []);
    final bundled = drink('Open Food Facts · ODbL', 'mL', [
      const PortionUnit('can', 1, 330),
    ]);
    final store = TrackerStore(
      CatalogDatabase([old]),
      offDb: CatalogDatabase([bundled]),
    );
    expect((await store.food('off:1'))!.basisUnit, 'mL');
    expect((await store.foodByBarcode('1'))!.units.single.unit, 'can');
    final page = await store.searchPage('drink');
    expect(page.foods.single.forBasis(330).kcal, closeTo(145.2, .001));
    final override = drink('User-entered label', 'g', []);
    final custom = TrackerStore(
      CatalogDatabase([override]),
      offDb: CatalogDatabase([bundled]),
    );
    expect((await custom.food('off:1'))!.source, 'User-entered label');
    expect(
      (await custom.searchPage('drink')).foods.single.source,
      'User-entered label',
    );
  });

  test(
    'cached catalog IDs take precedence across pages and barcode lookup',
    () async {
      final store = TrackerStore(
        CatalogDatabase([row('off:1', 'Rice cached', 3, '1')]),
        offDb: CatalogDatabase([
          row('off:1', 'Rice old', 4, '1'),
          row('off:2', 'Rice two', 4, '2'),
          row('off:3', 'Rice three', 4, '3'),
        ]),
      );
      final first = await store.searchPage('rice', limit: 2);
      expect(first.foods.map((f) => f.id), ['off:1', 'off:3']);
      expect(first.next, isNotNull);
      final second = await store.searchPage(
        'rice',
        after: first.next,
        limit: 2,
      );
      expect(second.foods.map((f) => f.id), ['off:2']);
      expect(second.next, isNull);
      expect((await store.foodByBarcode('2'))?.id, 'off:2');
      expect((await store.food('off:3'))?.id, 'off:3');
    },
  );
}
