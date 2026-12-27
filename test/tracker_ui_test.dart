import 'package:calorie_tracker/data/models.dart';
import 'package:calorie_tracker/data/store.dart';
import 'package:calorie_tracker/data/tracker.dart';
import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/logging.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

class _Database extends Fake implements Database {}

class _Store extends TrackerStore {
  _Store() : super(_Database());
  final rows = <String, LogEntry>{};
  final removed = <String, LogEntry>{};
  int target = 2000;
  static const rice = Food(
    id: 'ph:rice',
    name: 'White rice, cooked',
    source: 'Test',
    sourceId: 'rice',
    basisUnit: 'g',
    basisQuantity: 100,
    nutrition: Nutrition(130, 2, 30, 1),
    units: [PortionUnit('cup', 1, 160)],
  );
  @override
  Future<Food?> food(String id) async => id == rice.id ? rice : null;
  @override
  Future<List<Food>> search(String q, {int limit = 60}) async => [rice];
  @override
  Future<List<LogEntry>> logs(String date) async =>
      rows.values.where((e) => e.date == date).toList();
  @override
  Future<List<String>> trackedDates() async =>
      rows.values.map((e) => e.date).toSet().toList();
  @override
  Future<int> goal(String date) async => target;
  @override
  Future<List<LogEntry>> logsBetween(String first, String last) async => rows
      .values
      .where((e) => e.date.compareTo(first) >= 0 && e.date.compareTo(last) <= 0)
      .toList();
  @override
  Future<Map<String, int>> goalsBetween(String first, String last) async => {
    first: target,
  };
  @override
  Future<void> setGoal(String date, int value) async {
    target = value;
  }

  @override
  Future<List<PersonalServing>> servings() async => [];
  @override
  Future<List<Combo>> combos() async => [];
  @override
  Future<List<PendingLog>> pending() async => [];
  @override
  Future<PendingLog?> pendingById(String id) async => null;
  @override
  Future<bool> save(LogEntry e, {List<Food> cache = const []}) async {
    if (rows.containsKey(e.id)) return false;
    rows[e.id] = e;
    return true;
  }

  @override
  Future<void> delete(String id) async {
    final e = rows.remove(id);
    if (e != null) removed[id] = e;
  }

  @override
  Future<void> restore(String id) async {
    final e = removed.remove(id);
    if (e != null) rows[id] = e;
  }
}

void main() {
  testWidgets('sample stays private and dashboard logs and undoes a portion', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const navigation = MethodChannel('com.giann.calorie_tracker/navigation');
    const widgets = MethodChannel('com.giann.calorie_tracker/widgets');
    messenger.setMockMethodCallHandler(navigation, (_) async => false);
    messenger.setMockMethodCallHandler(
      widgets,
      (call) async => call.method == 'revision' ? 0 : null,
    );
    final store = _Store();
    final tracker = Tracker(store, await SharedPreferences.getInstance());
    await tracker.init();
    await tester.pumpWidget(TrackerApp(tracker));
    await tester.pumpAndSettle();
    expect(find.text('Welcome to Portion'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('White rice · 1 cup'));
    await tester.pumpAndSettle();
    expect(store.rows, isEmpty);
    for (var i = 0; i < 4; i++) {
      final skip = find.text('Skip');
      await tester.ensureVisible(skip);
      await tester.tap(skip);
      await tester.pumpAndSettle();
    }
    expect(find.text('Ready to track'), findsOneWidget);
    final open = find.text('Open dashboard');
    await tester.ensureVisible(open);
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(store.rows, isEmpty);
    final rice = find.text('Rice');
    await tester.ensureVisible(rice);
    await tester.tap(rice);
    await tester.pumpAndSettle();
    final portion = find.descendant(
      of: find.byType(PortionSheet),
      matching: find.text('1 cup'),
    );
    await tester.tap(portion);
    await tester.pumpAndSettle();
    expect(store.rows.length, 1);
    expect(tracker.displayed, 208);
    expect(tracker.streak, 1);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(store.rows, isEmpty);
    expect(tracker.streak, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    tracker.dispose();
    messenger.setMockMethodCallHandler(navigation, null);
    messenger.setMockMethodCallHandler(widgets, null);
  });
}
