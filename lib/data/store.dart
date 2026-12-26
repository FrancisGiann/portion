import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:sqflite/sqflite.dart';

import 'models.dart';

class TrackerStore {
  final Database db;
  TrackerStore(this.db);

  static Future<TrackerStore> open() async {
    final path = '${await getDatabasesPath()}/tracker.db';
    final db = await openDatabase(
      path,
      version: 2,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (db, _) async {
        await db.execute(
          'CREATE TABLE foods (id TEXT PRIMARY KEY, name TEXT NOT NULL, aliases TEXT NOT NULL, data TEXT NOT NULL)',
        );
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
      },
    );
    final store = TrackerStore(db);
    await store.importSeed();
    return store;
  }

  Future<void> importSeed() async {
    final json = jsonDecode(
      await rootBundle.loadString('assets/ph_foods.json'),
    ) as Map<String, dynamic>;
    final version = '${json['version']}';
    final foods = (json['foods'] as List)
        .map((e) => Food.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    if (foods.any((f) => !f.valid)) {
      throw const FormatException('Invalid bundled food');
    }
    await db.transaction((tx) async {
      final versionRows = await tx.query(
        'metadata',
        where: 'key = ?',
        whereArgs: ['seed_version'],
      );
      if (versionRows.isNotEmpty && versionRows.first['value'] == version) {
        return;
      }
      for (final f in foods) {
        await _putFood(tx, f);
      }
      await tx.insert('metadata', {
        'key': 'seed_version',
        'value': version,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  static Future<void> _putFood(DatabaseExecutor tx, Food f) async {
    if (!f.valid) throw ArgumentError('Invalid food');
    await tx.insert('foods', {
      'id': f.id,
      'name': f.name,
      'aliases': '${f.aliases} ${f.brand}',
      'data': jsonEncode(f.toJson()),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// Cache a verified lookup without creating a log entry.
  Future<void> cacheFood(Food food) async {
    await db.transaction((tx) => _putFood(tx, food));
  }

  Future<List<Food>> search(String query, {int limit = 60}) async {
    final escaped = query
        .trim()
        .replaceAll('\\', '\\\\')
        .replaceAll('%', '\\%')
        .replaceAll('_', '\\_');
    final rows = await db.rawQuery(
      "SELECT data FROM foods WHERE name LIKE ? ESCAPE '\\' OR aliases LIKE ? ESCAPE '\\' ORDER BY name COLLATE NOCASE LIMIT ?",
      ['%$escaped%', '%$escaped%', limit],
    );
    return rows
        .map(
          (r) => Food.fromJson(
            jsonDecode(r['data'] as String) as Map<String, dynamic>,
          ),
        )
        .toList();
  }

  Future<Food?> food(String id) async {
    final rows = await db.query(
      'foods',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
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
