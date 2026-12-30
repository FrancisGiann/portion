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
  final int matchCount;
  _Store({this.matchCount = 1}) : super(_Database());

  @override
  Future<FoodPage> searchPage(
    String query, {
    FoodCursor? after,
    int limit = 40,
  }) async => FoodPage([
    for (var i = 0; i < matchCount; i++)
      example(
        i == 0 ? 'local:$query' : 'local:$query:$i',
        i == 0 ? 'Local $query' : 'Local $query $i',
      ),
  ], null);
}

class _Online extends OnlineFoods {
  final requests = <String, StreamController<OnlineSearchResult>>{};
  final pageRequests = <Map<OnlineProvider, int>>[];
  final pageStreams = <StreamController<OnlineSearchResult>>[];

  @override
  Stream<OnlineSearchResult> searchPages(
    String query,
    Map<OnlineProvider, int> pages,
  ) {
    pageRequests.add(Map.of(pages));
    final controller = StreamController<OnlineSearchResult>();
    pageStreams.add(controller);
    return controller.stream;
  }

  @override
  Stream<OnlineSearchResult> search(String query) {
    final controller = StreamController<OnlineSearchResult>();
    requests[query] = controller;
    return controller.stream;
  }
}

void main() {
  testWidgets('explicit submit searches online with many local matches', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final tracker = Tracker(
      _Store(matchCount: 8),
      await SharedPreferences.getInstance(),
    );
    final online = _Online();
    await tester.pumpWidget(
      MaterialApp(home: SearchPage(tracker, online: online)),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'rice');
    await tester.pump(const Duration(milliseconds: 300));
    expect(online.requests, isEmpty);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    await tester.pump();
    expect(online.requests, contains('rice'));
    expect(find.text('Local rice'), findsOneWidget);
    final stream = online.requests['rice']!;
    stream.add(
      OnlineSearchResult(OnlineProvider.openFoodFacts, [
        example('off:1', 'Online rice'),
      ]),
    );
    await tester.pump();
    expect(find.text('Local rice'), findsOneWidget);
    expect(find.text('Online rice'), findsOneWidget);
    unawaited(stream.close());
    await tester.pumpWidget(const SizedBox.shrink());
    tracker.dispose();
  });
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
  testWidgets(
    'online pages advance independently, dedupe, retry and stop repeats',
    (tester) async {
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
      await tester.enterText(find.byType(TextField), 'paging');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      await tester.pump();
      final first = online.requests['paging']!;
      first.add(
        OnlineSearchResult(
          OnlineProvider.openFoodFacts,
          [example('off:1', 'First')],
          hasMore: true,
          rawIds: {'1'},
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Load more online results'));
      await tester.pump();
      expect(online.pageRequests.single, {OnlineProvider.openFoodFacts: 2});
      online.pageStreams.last.add(
        OnlineSearchResult(
          OnlineProvider.openFoodFacts,
          [example('off:1', 'Duplicate'), example('off:2', 'Second')],
          page: 2,
          hasMore: true,
          rawIds: {'1', '2'},
        ),
      );
      await tester.pump();
      expect(find.text('First'), findsOneWidget);
      expect(find.text('Second'), findsOneWidget);
      expect(find.text('Duplicate'), findsNothing);
      first.add(
        OnlineSearchResult(
          OnlineProvider.usda,
          [example('usda:1', 'USDA first')],
          hasMore: true,
          rawIds: {'1'},
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Load more online results'));
      await tester.pump();
      expect(online.pageRequests.last, {
        OnlineProvider.openFoodFacts: 3,
        OnlineProvider.usda: 2,
      });
      online.pageStreams.last.add(
        const OnlineSearchResult(OnlineProvider.usda, null, page: 2),
      );
      online.pageStreams.last.add(
        OnlineSearchResult(
          OnlineProvider.openFoodFacts,
          [example('off:2', 'Second')],
          page: 3,
          hasMore: true,
          rawIds: {'2'},
        ),
      );
      await tester.pump();
      expect(find.text('Load more online results'), findsNothing);
      await tester.tap(find.text('Retry online results'));
      await tester.pump();
      expect(online.pageRequests.last, {OnlineProvider.usda: 2});
      online.pageStreams.last.add(
        OnlineSearchResult(OnlineProvider.usda, [
          example('usda:2', 'USDA second'),
        ], page: 2),
      );
      await tester.pump();
      expect(find.text('USDA second'), findsOneWidget);
      expect(find.text('Retry online results'), findsNothing);
      unawaited(first.close());
      for (final stream in online.pageStreams) {
        unawaited(stream.close());
      }
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      tracker.dispose();
    },
  );
}
