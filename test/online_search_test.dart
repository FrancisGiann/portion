import 'dart:async';

import 'package:calorie_tracker/data/models.dart';
import 'package:calorie_tracker/data/online.dart';
import 'package:flutter_test/flutter_test.dart';

const food = Food(
  id: 'test:1',
  name: 'Example',
  source: 'Test',
  sourceId: '1',
  basisUnit: 'g',
  basisQuantity: 100,
  nutrition: Nutrition(100, null, null, null),
);

class _Providers extends OnlineFoods {
  final usdaResult = Completer<List<Food>>();
  final offResult = Completer<List<Food>>();
  int usdaCalls = 0;
  int offCalls = 0;

  @override
  Future<List<Food>> usda(String query) {
    usdaCalls++;
    return usdaResult.future;
  }

  @override
  Future<List<Food>> openFoodFacts(String query) {
    offCalls++;
    return offResult.future;
  }
}

void main() {
  test('providers emit independently and share in-flight and cached results', () async {
    final providers = _Providers();
    final first = <OnlineSearchResult>[];
    final second = <OnlineSearchResult>[];
    final done1 = providers.search('stream example').forEach(first.add);
    final done2 = providers.search(' STREAM   EXAMPLE ').forEach(second.add);
    providers.offResult.complete([food]);
    await Future<void>.delayed(Duration.zero);
    expect(first.map((r) => r.provider), [OnlineProvider.openFoodFacts]);
    expect(second.single.foods, [food]);
    expect(providers.usdaCalls, 1);
    expect(providers.offCalls, 1);

    providers.usdaResult.completeError(StateError('unavailable'));
    await Future.wait([done1, done2]);
    expect(first.last.provider, OnlineProvider.usda);
    expect(first.last.failed, isTrue);
    expect(second.last.failed, isTrue);

    // The successful provider is cached, while the failed provider is retried.
    final retry = _Providers();
    final retried = <OnlineSearchResult>[];
    final done3 = retry.search('stream example').forEach(retried.add);
    await Future<void>.delayed(Duration.zero);
    expect(retried.single.provider, OnlineProvider.openFoodFacts);
    expect(retry.offCalls, 0);
    expect(retry.usdaCalls, 1);
    retry.usdaResult.complete([]);
    await done3;
    expect(retried.last.foods, isEmpty);
  });

  test(
    'cache expires, evicts least recently used, and caches empty results',
    () async {
      var now = DateTime.utc(2026);
      final cache = FoodSearchCache(
        capacity: 2,
        ttl: const Duration(seconds: 10),
        clock: () => now,
      );
      final calls = <String>[];
      Future<List<Food>> fetch(String query) async {
        calls.add(query);
        return [];
      }

      await cache.search('A', fetch);
      await cache.search('B', fetch);
      await cache.search(' a ', fetch);
      await cache.search('C', fetch);
      await cache.search('B', fetch);
      expect(calls, ['A', 'B', 'C', 'B']);
      now = now.add(const Duration(seconds: 10));
      await cache.search('B', fetch);
      expect(calls, ['A', 'B', 'C', 'B', 'B']);
    },
  );

  test(
    'clearing does not allow an older request to refill the cache',
    () async {
      final cache = FoodSearchCache();
      final old = Completer<List<Food>>();
      final fresh = Completer<List<Food>>();
      final oldRequest = cache.search('same', (_) => old.future);
      cache.clear();
      final newRequest = cache.search('same', (_) => fresh.future);
      old.complete([food]);
      await oldRequest;
      fresh.complete([]);
      await newRequest;
      expect(
        await cache.search('same', (_) => throw StateError('unexpected')),
        isEmpty,
      );
    },
  );

  test('synchronous fetch failures are retried', () async {
    final cache = FoodSearchCache();
    await expectLater(
      cache.search('x', (_) => throw StateError('failed')),
      throwsStateError,
    );
    expect(await cache.search('x', (_) async => [food]), [food]);
  });
}
