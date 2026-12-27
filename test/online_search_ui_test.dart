import 'dart:async';

import 'package:calorie_tracker/data/food_search.dart';
import 'package:calorie_tracker/data/models.dart';
import 'package:calorie_tracker/data/online.dart';
import 'package:calorie_tracker/data/store.dart';
import 'package:calorie_tracker/data/tracker.dart';
import 'package:calorie_tracker/ui/logging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

Food example(String id, String name) => Food(
  id: id,
  name: name,
  source: 'Test',
  sourceId: id,
  basisUnit: 'g',
  basisQuantity: 100,
  nutrition: const Nutrition(100, null, null, null),
);

class _Database extends Fake implements Database {}

class _Store extends TrackerStore {
  _Store() : super(_Database());

  @override
  Future<FoodPage> searchPage(
    String query, {
    FoodCursor? after,
    int limit = 40,
  }) async => FoodPage([example('local:$query', 'Local $query')], null);
}

class _Online extends OnlineFoods {
  final requests = <String, StreamController<OnlineSearchResult>>{};

  @override
  Stream<OnlineSearchResult> search(String query) {
    final controller = StreamController<OnlineSearchResult>();
    requests[query] = controller;
    return controller.stream;
  }
}

void main() {
  testWidgets('partial results stay visible and stale responses are ignored', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final tracker = Tracker(_Store(), await SharedPreferences.getInstance());
    final online = _Online();
    await tester.pumpWidget(
      MaterialApp(home: SearchPage(tracker, online: online)),
    );
    await tester.pumpAndSettle();

    Future<void> submit(String query) async {
      await tester.enterText(find.byType(TextField), query);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      await tester.pump();
    }

    await submit('first');
    final first = online.requests['first']!;
    first.add(
      OnlineSearchResult(OnlineProvider.openFoodFacts, [
        example('off:1', 'Fast result'),
        example('local:first', 'Duplicate local'),
        example('off:1', 'Duplicate remote'),
      ]),
    );
    await tester.pump();
    expect(find.text('Local first'), findsOneWidget);
    expect(find.text('Fast result'), findsOneWidget);
    expect(find.text('Duplicate local'), findsNothing);
    expect(find.text('Duplicate remote'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    await submit('second');
    final second = online.requests['second']!;
    first.add(
      OnlineSearchResult(OnlineProvider.usda, [
        example('usda:old', 'Stale result'),
      ]),
    );
    second.add(
      OnlineSearchResult(OnlineProvider.usda, [
        example('usda:new', 'Fresh result'),
      ]),
    );
    await tester.pump();
    expect(find.text('Stale result'), findsNothing);
    expect(find.text('Fast result'), findsNothing);
    expect(find.text('Fresh result'), findsOneWidget);
    second.add(const OnlineSearchResult(OnlineProvider.openFoodFacts, null));
    await tester.pump();
    expect(find.text('Fresh result'), findsOneWidget);
    expect(
      find.textContaining('Open Food Facts search unavailable'),
      findsOneWidget,
    );
    expect(find.byType(LinearProgressIndicator), findsNothing);
    unawaited(first.close());
    unawaited(second.close());
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    tracker.dispose();
  });
}
