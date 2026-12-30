import 'package:calorie_tracker/data/models.dart';
import 'package:calorie_tracker/data/store.dart';
import 'package:calorie_tracker/data/tracker.dart';
import 'package:calorie_tracker/ui/logging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

class _Database extends Fake implements Database {}

class _Tracker extends Tracker {
  _Tracker(super.store, super.prefs);
  final selections = <Selection>[];

  @override
  Future<LogEntry?> logSelection(Selection selection, String id) async {
    selections.add(selection);
    return LogEntry(
      id: id,
      date: '2026-12-30',
      timestamp: 1,
      name: selection.food.name,
      portion: selection.portion,
      source: selection.food.source,
      nutrition: selection.nutrition,
    );
  }
}

const food = Food(
  id: 'ph:test',
  name: 'Dumplings',
  source: 'Recipe estimate',
  sourceId: 'test',
  basisUnit: 'g',
  basisQuantity: 100,
  nutrition: Nutrition(200, 10, 20, 5),
  units: [PortionUnit('serving', 1, 120), PortionUnit('piece', 4, 120)],
);

void main() {
  testWidgets(
    'custom editor preserves the measured basis when changing units',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final tracker = _Tracker(
        TrackerStore(_Database()),
        await SharedPreferences.getInstance(),
      );
      Selection? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await showModalBottomSheet<Selection>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => PortionEditor(
                      tracker,
                      food,
                      initial: Selection.fromUnit(
                        food,
                        const PortionUnit('piece', 1, 30),
                        2,
                      ),
                    ),
                  );
                },
                child: const Text('Edit'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '2',
      );
      await tester.tap(find.byType(DropdownButton<int>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('g').last);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '60',
      );
      await tester.tap(find.text('Use portion'));
      await tester.pumpAndSettle();
      expect(result!.basisQuantity, 60);
      expect(result!.nutrition.kcal, 120);
      await tester.pumpWidget(const SizedBox.shrink());
      tracker.dispose();
    },
  );

  testWidgets('drink defaults to a measured can and supports serving', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final tracker = _Tracker(
      TrackerStore(_Database()),
      await SharedPreferences.getInstance(),
    );
    const drink = Food(
      id: 'off:1',
      name: 'Drink',
      source: 'Open Food Facts',
      sourceId: '1',
      basisUnit: 'mL',
      basisQuantity: 100,
      nutrition: Nutrition(44, null, null, null),
      units: [PortionUnit('serving', 1, 250), PortionUnit('can', 1, 330)],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PortionSheet(tracker, drink, picker: true)),
      ),
    );
    expect(find.text('can · 330 mL'), findsOneWidget);
    expect(find.text('1 can'), findsOneWidget);
    expect(find.text('~145 kcal'), findsOneWidget);
    expect(find.text('330 mL'), findsOneWidget);
    await tester.tap(find.text('serving · 250 mL'));
    await tester.pumpAndSettle();
    expect(find.text('1 serving'), findsOneWidget);
    expect(find.text('~110 kcal'), findsOneWidget);
    expect(find.text('More options'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    tracker.dispose();
  });

  testWidgets('offline piece and serving choices log matching calories', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final tracker = _Tracker(
      TrackerStore(_Database()),
      await SharedPreferences.getInstance(),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showModalBottomSheet<LogEntry>(
                context: context,
                isScrollControlled: true,
                builder: (_) => PortionSheet(tracker, food),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    Future<void> open() async {
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
    }

    await open();
    expect(find.text('1 piece'), findsOneWidget);
    await tester.tap(find.text('2 pieces'));
    await tester.pumpAndSettle();
    expect(tracker.selections.single.nutrition.kcal, 120);
    await open();
    await tester.tap(find.text('serving'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('1.5 servings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1.5 servings'));
    await tester.pumpAndSettle();
    expect(tracker.selections.last.nutrition.kcal, 360);
    await tester.pumpWidget(const SizedBox.shrink());
    tracker.dispose();
  });
}
