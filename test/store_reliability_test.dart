import 'package:calorie_tracker/data/models.dart';
import 'package:calorie_tracker/data/store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';

// Exercises the store's transaction boundaries without an Android device.
// Android integration still requires the platform SQLite implementation.
class _Executor extends Fake implements DatabaseExecutor {
  Map<String, Map<String, Map<String, Object?>>> tables;
  final String? Function() failTable;
  _Executor(this.tables, this.failTable);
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
    final rows = tables[table]?.values ?? <Map<String, Object?>>[];
    return rows
        .where(
          (r) =>
              where == null ||
              (where == 'id = ?' && r['id'] == whereArgs!.first),
        )
        .map(
          (r) => columns == null
              ? Map<String, Object?>.from(r)
              : {for (final c in columns) c: r[c]},
        )
        .take(limit ?? 10000)
        .toList();
  }

  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    if (failTable() == table) throw StateError('Simulated storage failure');
    final rows = tables.putIfAbsent(table, () => {});
    final id = table == 'food_tokens'
        ? '${values['foodId']}:${values['token']}'
        : values['id'] as String;
    if (rows.containsKey(id) && conflictAlgorithm == ConflictAlgorithm.abort) {
      throw StateError('Duplicate');
    }
    rows[id] = Map<String, Object?>.from(values);
    return 1;
  }

  @override
  Future<int> delete(
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) async {
    return tables[table]?.remove(whereArgs!.first) == null ? 0 : 1;
  }
}

class _Tx extends _Executor implements Transaction {
  _Tx(super.tables, super.failTable);
}

class _Db extends _Executor implements Database {
  String? fail;
  _Db() : super({}, () => null);
  @override
  Future<T> transaction<T>(
    Future<T> Function(Transaction txn) action, {
    bool? exclusive,
  }) async {
    final copy = {
      for (final table in tables.entries)
        table.key: {
          for (final row in table.value.entries)
            row.key: Map<String, Object?>.from(row.value),
        },
    };
    final result = await action(_Tx(copy, () => fail));
    tables = copy;
    return result;
  }
}

void main() {
  test('a failed commit leaves a retryable draft and no partial log or cached food', () async {
    final db = _Db()..fail = 'logs';
    final store = TrackerStore(db);
    const food = Food(
      id: 'online:1',
      name: 'Rice',
      source: 'Test',
      sourceId: '1',
      basisUnit: 'g',
      basisQuantity: 100,
      nutrition: Nutrition(130, 2, 30, 1),
    );
    const entry = LogEntry(
      id: 'attempt',
      date: '2026-12-26',
      timestamp: 123,
      name: 'Rice',
      portion: '150 g',
      source: 'Test',
      nutrition: Nutrition(195, 3, 45, 1.5),
    );
    await expectLater(store.save(entry, cache: [food]), throwsStateError);
    expect(db.tables['logs']?.length ?? 0, 0);
    expect(db.tables['foods']?.length ?? 0, 0);
    expect((await store.pending()).single.entry.id, 'attempt');
    db.fail = null;
    expect(await store.save(entry, cache: [food]), isTrue);
    expect(await store.save(entry, cache: [food]), isFalse);
    expect(db.tables['logs']!.length, 1);
    expect(db.tables['foods']!.length, 1);
    expect(await store.pending(), isEmpty);
  });
}
