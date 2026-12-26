import 'package:calorie_tracker/data/models.dart';
import 'package:calorie_tracker/data/store.dart';
import 'package:calorie_tracker/data/tracker.dart';
import 'package:calorie_tracker/ui/logging.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

class _Database extends Fake implements Database {}

class _Store extends TrackerStore {
  _Store() : super(_Database());
  static const product = Food(
    id: 'off:0036000291452',
    name: 'Example food',
    source: 'Open Food Facts',
    sourceId: '0036000291452',
    basisUnit: 'g',
    basisQuantity: 100,
    nutrition: Nutrition(130, 2, 30, null),
  );
  @override
  Future<Food?> food(String id) async => id == product.id ? product : null;
  @override
  Future<List<Food>> search(String query, {int limit = 60}) async => [];
}

class _Tracker extends Tracker {
  _Tracker(super.store, super.prefs);
  final selections = <Selection>[];
  @override
  Future<LogEntry?> logSelection(Selection selection, String id) async {
    selections.add(selection);
    return LogEntry(
      id: id,
      date: '2026-12-26',
      timestamp: 1,
      name: selection.food.name,
      portion: selection.portion,
      source: selection.food.source,
      nutrition: selection.nutrition,
    );
  }
}

void main() {
  testWidgets(
    'denied camera permits manual lookup and only portion choice logs',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final tracker = _Tracker(_Store(), await SharedPreferences.getInstance());
      const channel = MethodChannel('com.giann.calorie_tracker/barcode');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => {'status': 'denied'},
      );
      await tester.pumpWidget(MaterialApp(home: SearchPage(tracker)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Scan barcode'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Camera permission was denied'),
        findsOneWidget,
      );
      await tester.enterText(find.byType(TextField).last, '036000291452');
      await tester.tap(find.text('Look up'));
      await tester.pumpAndSettle();
      expect(find.byType(PortionSheet), findsOneWidget);
      expect(tracker.selections, isEmpty);
      Navigator.of(tester.element(find.byType(PortionSheet))).pop();
      await tester.pumpAndSettle();
      expect(tracker.selections, isEmpty);
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => {'status': 'scanned', 'code': '036000291452'},
      );
      await tester.tap(find.text('Scan barcode'));
      await tester.pumpAndSettle();
      expect(tracker.selections, isEmpty);
      await tester.tap(
        find.descendant(
          of: find.byType(PortionSheet),
          matching: find.text('100 g'),
        ),
      );
      await tester.pumpAndSettle();
      expect(tracker.selections.single.nutrition.kcal, 130);
      await tester.pumpWidget(const SizedBox.shrink());
      tracker.dispose();
      messenger.setMockMethodCallHandler(channel, null);
    },
  );
}
