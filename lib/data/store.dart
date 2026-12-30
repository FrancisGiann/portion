import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:sqflite/sqflite.dart';

import 'food_search.dart';
import 'models.dart';

class TrackerStore {
  final Database db;
  // Open Food Facts remains a separate, read-only ODbL database.
  final Database? offDb;
  TrackerStore(this.db, {this.offDb});

  static Future<TrackerStore> open() async {
    final path = '${await getDatabasesPath()}/tracker.db';
    final db = await openDatabase(
      path,
      version: 3,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (db, _) async {
        await db.execute(
          'CREATE TABLE foods (id TEXT PRIMARY KEY, name TEXT NOT NULL, aliases TEXT NOT NULL, data TEXT NOT NULL, sortKey TEXT NOT NULL DEFAULT \'\', rank INTEGER NOT NULL DEFAULT 0, barcode TEXT)',
        );
        await _createFoodIndexes(db);
        await db.execute(
          'CREATE TABLE logs (id TEXT PRIMARY KEY, date TEXT NOT NULL, timestamp INTEGER NOT NULL, name TEXT NOT NULL, portion TEXT NOT NULL, source TEXT NOT NULL, nutrition TEXT NOT NULL, details TEXT, deleted INTEGER NOT NULL DEFAULT 0)',
        );
        await db.execute(
          'CREATE INDEX logs_date_time ON logs(date, timestamp)',
        );
        await db.execute(
          'CREATE TABLE servings (id TEXT PRIMARY KEY, name TEXT NOT NULL, foodId TEXT NOT NULL, basisQuantity REAL NOT NULL, portion TEXT NOT NULL)',
        );
        await db.execute(
          'CREATE TABLE combos (id TEXT PRIMARY KEY, name TEXT NOT NULL, components TEXT NOT NULL)',
        );
        await db.execute(
          'CREATE TABLE goals (date TEXT PRIMARY KEY, kcal INTEGER NOT NULL)',
        );
        await db.execute(
          'CREATE TABLE metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
        );
        await db.execute(
          'CREATE TABLE pending (id TEXT PRIMARY KEY, data TEXT NOT NULL)',
        );
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute('ALTER TABLE logs ADD COLUMN details TEXT');
          await db.execute(
            'CREATE TABLE IF NOT EXISTS pending (id TEXT PRIMARY KEY, data TEXT NOT NULL)',
          );
        }
        if (oldVersion < 3) {
          await db.execute(
            "ALTER TABLE foods ADD COLUMN sortKey TEXT NOT NULL DEFAULT ''",
          );
          await db.execute(
            'ALTER TABLE foods ADD COLUMN rank INTEGER NOT NULL DEFAULT 0',
          );
          await db.execute('ALTER TABLE foods ADD COLUMN barcode TEXT');
          await _createFoodIndexes(db);
          var offset = 0;
          while (true) {
            final rows = await db.query(
              'foods',
              orderBy: 'id',
              limit: 250,
              offset: offset,
            );
            if (rows.isEmpty) break;
            final batch = db.batch();
            for (final row in rows) {
              final food = Food.fromJson(
                jsonDecode(row['data'] as String) as Map<String, dynamic>,
              );
              _indexFood(batch, food);
            }
            await batch.commit(noResult: true);
            offset += rows.length;
          }
        }
      },
    );
    Database? offDb;
    try {
      offDb = await _openOffCatalog();
    } catch (error) {
      debugPrint('Offline Open Food Facts catalog unavailable: $error');
    }
    final store = TrackerStore(db, offDb: offDb);
    await store.importSeed();
    return store;
  }

  static const seedVersion = '5';

  static Future<Database> _openOffCatalog() async {
    final directory = await getDatabasesPath();
    final path = '$directory/off_ph_20261229_v2.sqlite';
    final file = File(path);
    Future<void> copyAsset() async {
      final data = await rootBundle.load('assets/off_ph_20261229_v2.sqlite');
      final staging = File('$path.tmp');
      try {
        await staging.writeAsBytes(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          flush: true,
        );
        await staging.rename(path);
      } finally {
        if (await staging.exists()) await staging.delete();
      }
    }

    Future<Database> openChecked() async {
      final catalog = await openDatabase(
        path,
        readOnly: true,
        singleInstance: false,
      );
      try {
        await catalog.rawQuery('SELECT id FROM foods LIMIT 1');
        return catalog;
      } catch (_) {
        await catalog.close();
        rethrow;
      }
    }

    if (!await file.exists() || await file.length() == 0) await copyAsset();
    try {
      return await openChecked();
    } catch (_) {
      await copyAsset();
      return openChecked();
    }
  }

  static Future<void> _createFoodIndexes(DatabaseExecutor db) async {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS foods_browse ON foods(rank, sortKey, id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS foods_barcode ON foods(barcode)',
    );
    await db.execute(
      'CREATE TABLE IF NOT EXISTS food_tokens (token TEXT NOT NULL, foodId TEXT NOT NULL, PRIMARY KEY(token, foodId)) WITHOUT ROWID',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS food_tokens_food ON food_tokens(foodId)',
    );
  }

  static int _rank(Food food) => food.id.startsWith('ph:')
      ? 0
      : food.id.startsWith('custom:')
      ? 1
      : food.brand.isEmpty
      ? 2
      : 3;

  static void _indexFood(Batch batch, Food food) {
    final key = normalizeFoodSearch(food.name);
    batch.update(
      'foods',
      {'sortKey': key, 'rank': _rank(food), 'barcode': food.barcode},
      where: 'id = ?',
      whereArgs: [food.id],
    );
    batch.delete('food_tokens', where: 'foodId = ?', whereArgs: [food.id]);
    for (final token in foodSearchTokens(
      '${food.name} ${food.aliases} ${food.brand}',
    )) {
      batch.insert('food_tokens', {'token': token, 'foodId': food.id});
    }
  }

  Future<void> importSeed() async {
    final versionRows = await db.query(
      'metadata',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: ['seed_version'],
      limit: 1,
    );
    if (versionRows.isNotEmpty && versionRows.first['value'] == seedVersion) {
      return;
    }
    final temp = await Directory.systemTemp.createTemp('portion_catalog_');
    try {
      final catalog = await rootBundle.load('assets/food_catalog_v3.sqlite');
      final file = await File('${temp.path}/catalog.sqlite').writeAsBytes(
        catalog.buffer.asUint8List(
          catalog.offsetInBytes,
          catalog.lengthInBytes,
        ),
        flush: true,
      );
      await db.execute('ATTACH DATABASE ? AS portion_seed', [file.path]);
      try {
        await db.transaction((tx) async {
          // Refresh bundled Filipino estimates while retaining their stable IDs.
          await tx.execute(
            "DELETE FROM food_tokens WHERE foodId IN (SELECT id FROM portion_seed.foods WHERE id LIKE 'ph:%')",
          );
          await tx.execute(
            "INSERT OR REPLACE INTO foods(id, name, aliases, data, sortKey, rank, barcode) "
            "SELECT id, name, aliases, data, sortKey, rank, barcode FROM portion_seed.foods WHERE id LIKE 'ph:%'",
          );
          await tx.execute(
            'INSERT OR IGNORE INTO foods(id, name, aliases, data, sortKey, rank, barcode) '
            'SELECT id, name, aliases, data, sortKey, rank, barcode FROM portion_seed.foods',
          );
          await tx.execute(
            'INSERT OR IGNORE INTO food_tokens(token, foodId) '
            'SELECT token, foodId FROM portion_seed.food_tokens',
          );
          await tx.insert('metadata', {
            'key': 'seed_version',
            'value': seedVersion,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        });
      } finally {
        await db.execute('DETACH DATABASE portion_seed');
      }
    } finally {
      await temp.delete(recursive: true);
    }
  }

  static Future<void> _putFood(DatabaseExecutor tx, Food f) async {
    if (!f.valid) throw ArgumentError('Invalid food');
    await tx.insert('foods', {
      'id': f.id,
      'name': f.name,
      'aliases': '${f.aliases} ${f.brand}',
      'data': jsonEncode(f.toJson()),
      'sortKey': normalizeFoodSearch(f.name),
      'rank': _rank(f),
      'barcode': f.barcode,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    await tx.delete('food_tokens', where: 'foodId = ?', whereArgs: [f.id]);
    for (final token in foodSearchTokens('${f.name} ${f.aliases} ${f.brand}')) {
      await tx.insert('food_tokens', {'token': token, 'foodId': f.id});
    }
  }

  /// Cache a verified lookup without creating a log entry.
  Future<void> cacheFood(Food food) async {
    await db.transaction((tx) => _putFood(tx, food));
  }

  // An older online lookup may have treated a liquid's 100 mL values as
  // 100 g. Prefer the bundled, explicitly measured record for that ID.
  static bool _preferCatalog(
    Map<String, Object?> cached,
    Map<String, Object?> bundled,
  ) {
    final oldFood = Food.fromJson(
      jsonDecode(cached['data'] as String) as Map<String, dynamic>,
    );
    final newFood = Food.fromJson(
      jsonDecode(bundled['data'] as String) as Map<String, dynamic>,
    );
    if (!oldFood.source.startsWith('Open Food Facts') || !newFood.valid) {
      return false;
    }
    final oldContainers = oldFood.units.map((u) => u.unit).toSet();
    return newFood.basisUnit == 'mL' &&
        (oldFood.basisUnit != 'mL' ||
            newFood.units.any(
              (u) =>
                  (u.unit == 'can' ||
                      u.unit == 'bottle' ||
                      u.unit == 'package' ||
                      u.unit == 'serving') &&
                  !oldContainers.contains(u.unit),
            ));
  }

  Future<Map<String, Object?>> _refreshCatalogData(
    Map<String, Object?> cached,
  ) async {
    if (offDb == null || !(cached['id'] as String).startsWith('off:')) {
      return cached;
    }
    final rows = await offDb!.query(
      'foods',
      where: 'id = ?',
      whereArgs: [cached['id']],
      limit: 1,
    );
    return rows.isNotEmpty && _preferCatalog(cached, rows.first)
        ? {...cached, 'data': rows.first['data']}
        : cached;
  }

  Future<FoodPage> searchPage(
    String query, {
    FoodCursor? after,
    int limit = 40,
  }) async {
    final size = limit.clamp(1, 100);
    final tokens = foodSearchTokens(query).take(8).toList();
    final clauses = <String>[];
    final args = <Object?>[];
    if (tokens.isNotEmpty) {
      final parts = <String>[];
      for (final token in tokens) {
        // Tokens contain only ASCII letters and digits. Incrementing the
        // last code unit gives an exclusive upper bound for the prefix.
        final upper =
            token.substring(0, token.length - 1) +
            String.fromCharCode(token.codeUnitAt(token.length - 1) + 1);
        parts.add(
          'SELECT foodId FROM food_tokens WHERE token >= ? AND token < ?',
        );
        args.addAll([token, upper]);
      }
      clauses.add('f.id IN (${parts.join(' INTERSECT ')})');
    }
    if (after != null) {
      clauses.add(
        '(f.rank > ? OR (f.rank = ? AND (f.sortKey > ? OR (f.sortKey = ? AND f.id > ?))))',
      );
      args.addAll([
        after.rank,
        after.rank,
        after.sortKey,
        after.sortKey,
        after.id,
      ]);
    }
    final where = clauses.isEmpty ? '' : 'WHERE ${clauses.join(' AND ')}';
    args.add(size + 1);
    final sql =
        'SELECT f.id, f.rank, f.sortKey, f.data FROM foods f $where ORDER BY f.rank, f.sortKey, f.id LIMIT ?';
    final rows = await db.rawQuery(sql, args);
    final merged = [...rows];
    if (offDb != null) {
      final ids = rows
          .map((r) => r['id'] as String)
          .where((id) => id.startsWith('off:'))
          .toList();
      if (ids.isNotEmpty) {
        final bundled = await offDb!.query(
          'foods',
          where: 'id IN (${List.filled(ids.length, '?').join(',')})',
          whereArgs: ids,
        );
        final byId = {for (final row in bundled) row['id']: row};
        for (var i = 0; i < merged.length; i++) {
          final b = byId[merged[i]['id']];
          if (b != null && _preferCatalog(merged[i], b)) {
            merged[i] = {...merged[i], 'data': b['data']};
          }
        }
      }
    }
    if (offDb != null) {
      // Cached online records take precedence over the bundled copy, even
      // when their names or ranks differ. Keep fetching past duplicates.
      var offset = 0;
      final catalogSql = '$sql OFFSET ?';
      var added = 0;
      while (added < size + 1) {
        final candidates = await offDb!.rawQuery(catalogSql, [...args, offset]);
        if (candidates.isEmpty) break;
        final ids = candidates.map((r) => r['id'] as String).toList();
        final placeholders = List.filled(ids.length, '?').join(',');
        final cached = await db.query(
          'foods',
          columns: ['id', 'data'],
          where: 'id IN ($placeholders)',
          whereArgs: ids,
        );
        final cachedById = {for (final row in cached) row['id']: row};
        for (final row in candidates) {
          final cachedRow = cachedById[row['id']];
          // A changed catalog name can match a query that the cached name
          // no longer matches. Include that catalog row when it is preferred.
          final cacheMatches =
              cachedRow != null &&
              tokens.every((token) {
                final f = Food.fromJson(
                  jsonDecode(cachedRow['data'] as String)
                      as Map<String, dynamic>,
                );
                return foodSearchTokens('${f.name} ${f.aliases} ${f.brand}')
                    .any((word) => word.startsWith(token));
              });
          if (cachedRow == null ||
              (!cacheMatches && _preferCatalog(cachedRow, row))) {
            merged.add(row);
            added++;
          }
        }
        offset += candidates.length;
        if (candidates.length < size + 1) break;
      }
      merged.sort((a, b) {
        final rank = (a['rank'] as int).compareTo(b['rank'] as int);
        if (rank != 0) return rank;
        final name = (a['sortKey'] as String).compareTo(b['sortKey'] as String);
        return name != 0
            ? name
            : (a['id'] as String).compareTo(b['id'] as String);
      });
    }
    final rowsToPage = merged;
    final hasMore = rowsToPage.length > size;
    final pageRows = hasMore ? rowsToPage.take(size).toList() : rowsToPage;
    final foods = pageRows
        .map(
          (r) => Food.fromJson(
            jsonDecode(r['data'] as String) as Map<String, dynamic>,
          ),
        )
        .toList();
    final last = pageRows.isEmpty ? null : pageRows.last;
    return FoodPage(
      foods,
      hasMore && last != null
          ? FoodCursor(
              last['rank'] as int,
              last['sortKey'] as String,
              last['id'] as String,
            )
          : null,
    );
  }

  Future<List<Food>> search(String query, {int limit = 60}) async =>
      (await searchPage(query, limit: limit)).foods;

  Future<Food?> foodByBarcode(String barcode) async {
    var rows = await db.query(
      'foods',
      where: 'barcode = ?',
      whereArgs: [barcode],
      orderBy: 'rank, id',
      limit: 1,
    );
    if (rows.isNotEmpty) rows = [await _refreshCatalogData(rows.first)];
    if (rows.isEmpty && offDb != null) {
      rows = await offDb!.query(
        'foods',
        where: 'barcode = ?',
        whereArgs: [barcode],
        limit: 1,
      );
    }
    return rows.isEmpty
        ? null
        : Food.fromJson(
            jsonDecode(rows.first['data'] as String) as Map<String, dynamic>,
          );
  }

  Future<Food?> food(String id) async {
    var rows = await db.query(
      'foods',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isNotEmpty) rows = [await _refreshCatalogData(rows.first)];
    if (rows.isEmpty && offDb != null && id.startsWith('off:')) {
      rows = await offDb!.query(
        'foods',
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
    }
    return rows.isEmpty
        ? null
        : Food.fromJson(
            jsonDecode(rows.first['data'] as String) as Map<String, dynamic>,
          );
  }

  Future<bool> save(LogEntry entry, {List<Food> cache = const []}) async {
    if (!entry.nutrition.valid ||
        entry.name.trim().isEmpty ||
        entry.portion.trim().isEmpty ||
        cache.any((f) => !f.valid) ||
        !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(entry.date)) {
      throw ArgumentError('Invalid log');
    }
    // Persist the attempt before the write. A crash before the commit leaves
    // a retryable draft, while the commit removes it atomically with the log.
    final staged = await db.transaction((tx) async {
      final existing = await tx.query(
        'logs',
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [entry.id],
        limit: 1,
      );
      if (existing.isNotEmpty) {
        await tx.delete('pending', where: 'id = ?', whereArgs: [entry.id]);
        return false;
      }
      await tx.insert('pending', {
        'id': entry.id,
        'data': jsonEncode(PendingLog(entry, cache).toJson()),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      return true;
    });
    if (!staged) return false;
    return db.transaction((tx) async {
      final existing = await tx.query(
        'logs',
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [entry.id],
        limit: 1,
      );
      if (existing.isNotEmpty) {
        await tx.delete('pending', where: 'id = ?', whereArgs: [entry.id]);
        return false;
      }
      for (final food in cache) {
        await _putFood(tx, food);
      }
      await tx.insert(
        'logs',
        entry.toRow(),
        conflictAlgorithm: ConflictAlgorithm.abort,
      );
      await tx.delete('pending', where: 'id = ?', whereArgs: [entry.id]);
      return true;
    });
  }

  Future<List<PendingLog>> pending() async {
    final rows = await db.query('pending');
    return rows
        .map(
          (row) => PendingLog.fromJson(
            jsonDecode(row['data'] as String) as Map<String, dynamic>,
          ),
        )
        .toList();
  }

  Future<PendingLog?> pendingById(String id) async {
    final rows = await db.query(
      'pending',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty
        ? null
        : PendingLog.fromJson(
            jsonDecode(rows.first['data'] as String) as Map<String, dynamic>,
          );
  }

  Future<void> discardPending(String id) async {
    await db.delete('pending', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> edit(LogEntry entry) async {
    if (!entry.nutrition.valid ||
        entry.name.trim().isEmpty ||
        entry.portion.trim().isEmpty) {
      throw ArgumentError('Invalid log');
    }
    final count = await db.update(
      'logs',
      {
        'name': entry.name,
        'portion': entry.portion,
        'source': entry.source,
        'nutrition': jsonEncode(entry.nutrition.toJson()),
        'details': entry.details == null ? null : jsonEncode(entry.details),
      },
      where: 'id = ? AND deleted = 0',
      whereArgs: [entry.id],
    );
    if (count == 0) throw StateError('Entry no longer exists');
  }

  Future<void> delete(String id) async {
    await db.update(
      'logs',
      {'deleted': 1},
      where: 'id = ? AND deleted = 0',
      whereArgs: [id],
    );
  }

  Future<void> restore(String id) async {
    await db.update(
      'logs',
      {'deleted': 0},
      where: 'id = ? AND deleted = 1',
      whereArgs: [id],
    );
  }

  Future<List<LogEntry>> logs(String date) async {
    final rows = await db.query(
      'logs',
      where: 'date = ? AND deleted = 0',
      whereArgs: [date],
      orderBy: 'timestamp DESC, id DESC',
    );
    return rows.map(LogEntry.fromRow).toList();
  }

  Future<List<LogEntry>> logsBetween(String first, String last) async {
    final rows = await db.query(
      'logs',
      where: 'date >= ? AND date <= ? AND deleted = 0',
      whereArgs: [first, last],
      orderBy: 'date, timestamp DESC, id DESC',
    );
    return rows.map(LogEntry.fromRow).toList();
  }

  /// Include the last goal before the range because goals carry forward.
  Future<Map<String, int>> goalsBetween(String first, String last) async {
    final rows = await db.rawQuery(
      'SELECT date, kcal FROM goals WHERE (date >= ? AND date <= ?) OR date = (SELECT MAX(date) FROM goals WHERE date < ?) ORDER BY date',
      [first, last, first],
    );
    return {for (final row in rows) row['date'] as String: row['kcal'] as int};
  }

  Future<List<String>> trackedDates() async {
    final rows = await db.rawQuery(
      'SELECT DISTINCT date FROM logs WHERE deleted = 0 ORDER BY date DESC',
    );
    return rows.map((r) => r['date'] as String).toList();
  }

  Future<void> setGoal(String date, int kcal) async {
    if (kcal <= 0 || kcal > 100000) throw ArgumentError('Invalid goal');
    await db.insert('goals', {
      'date': date,
      'kcal': kcal,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<int> goal(String date) async {
    final rows = await db.query(
      'goals',
      where: 'date <= ?',
      whereArgs: [date],
      orderBy: 'date DESC',
      limit: 1,
    );
    return rows.isEmpty ? 2000 : rows.first['kcal'] as int;
  }

  Future<void> saveServing(PersonalServing p, {Food? cachedFood}) async {
    if (p.name.trim().isEmpty ||
        !p.basisQuantity.isFinite ||
        p.basisQuantity <= 0 ||
        (cachedFood != null &&
            (cachedFood.id != p.foodId || !cachedFood.valid))) {
      throw ArgumentError('Invalid serving');
    }
    await db.transaction((tx) async {
      if (cachedFood != null) await _putFood(tx, cachedFood);
      if ((await tx.query(
        'foods',
        where: 'id = ?',
        whereArgs: [p.foodId],
        limit: 1,
      )).isEmpty) {
        throw ArgumentError('Unknown food');
      }
      await tx.insert('servings', {
        'id': p.id,
        'name': p.name.trim(),
        'foodId': p.foodId,
        'basisQuantity': p.basisQuantity,
        'portion': p.portion,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  Future<List<PersonalServing>> servings() async {
    final rows = await db.query('servings', orderBy: 'name COLLATE NOCASE');
    return rows
        .map(
          (r) => PersonalServing(
            r['id'] as String,
            r['name'] as String,
            r['foodId'] as String,
            (r['basisQuantity'] as num).toDouble(),
            r['portion'] as String,
          ),
        )
        .toList();
  }

  Future<void> deleteServing(String id) async {
    await db.delete('servings', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> saveCombo(Combo combo, {List<Food> cache = const []}) async {
    if (combo.name.trim().isEmpty || combo.components.isEmpty) {
      throw ArgumentError('Invalid combo');
    }
    await db.transaction((tx) async {
      for (final f in cache) {
        await _putFood(tx, f);
      }
      for (final c in combo.components) {
        final q = number(c['basisQuantity']);
        if (q == null ||
            !q.isFinite ||
            q <= 0 ||
            (await tx.query(
              'foods',
              where: 'id = ?',
              whereArgs: [c['foodId']],
              limit: 1,
            )).isEmpty) {
          throw ArgumentError('Invalid component');
        }
      }
      await tx.insert('combos', {
        'id': combo.id,
        'name': combo.name.trim(),
        'components': jsonEncode(combo.components),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  Future<List<Combo>> combos() async {
    final rows = await db.query('combos', orderBy: 'name COLLATE NOCASE');
    return rows
        .map(
          (r) => Combo(
            r['id'] as String,
            r['name'] as String,
            (jsonDecode(r['components'] as String) as List)
                .map((e) => Map<String, dynamic>.from(e as Map))
                .toList(),
          ),
        )
        .toList();
  }

  Future<void> deleteCombo(String id) async {
    await db.delete('combos', where: 'id = ?', whereArgs: [id]);
  }
}
