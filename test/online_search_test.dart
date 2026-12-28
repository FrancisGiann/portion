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
  Future<OnlinePage> fetchPage(
    OnlineProvider provider,
    String query,
    int page,
  ) async {
    if (provider == OnlineProvider.usda) {
      usdaCalls++;
      return OnlinePage(await usdaResult.future);
    }
    offCalls++;
    return OnlinePage(await offResult.future);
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

  test('pagination uses raw counts and provider metadata', () {
    expect(
      hasNextOnlinePage(
        OnlineProvider.usda,
        {'currentPage': 1, 'totalPages': 3},
        1,
        15,
      ),
      isTrue,
    );
    expect(
      hasNextOnlinePage(
        OnlineProvider.usda,
        {'currentPage': 3, 'totalPages': 3},
        3,
        2,
      ),
      isFalse,
    );
    expect(
      hasNextOnlinePage(
        OnlineProvider.openFoodFacts,
        {'page': 1, 'count': 16},
        1,
        15,
      ),
      isTrue,
    );
    expect(
      hasNextOnlinePage(
        OnlineProvider.openFoodFacts,
        {'page': 2, 'count': 16},
        2,
        1,
      ),
      isFalse,
    );
    expect(
      hasNextOnlinePage(
        OnlineProvider.openFoodFacts,
        {'page': 1, 'count': 100},
        2,
        15,
      ),
      isFalse,
    );
    expect(
      hasNextOnlinePage(OnlineProvider.usda, {'totalPages': 10}, 2, 0),
      isFalse,
    );
    expect(hasNextOnlinePage(OnlineProvider.usda, {}, 1, 15), isTrue);
    expect(hasNextOnlinePage(OnlineProvider.usda, {}, 1, 14), isFalse);
  });

  test(
    'page cache isolates providers and pages and retries failures',
    () async {
      final cache = FoodSearchCache(capacity: 3);
      final calls = <(OnlineProvider, int)>[];
      Future<OnlinePage> fetch(OnlineProvider provider, int page) async {
        calls.add((provider, page));
        if (provider == OnlineProvider.usda && page == 2 && calls.length == 2) {
          throw StateError('unavailable');
        }
        return OnlinePage([food], rawIds: {'raw'}, hasMore: true);
      }

      Future<OnlinePage> search(
        OnlineProvider provider,
        String query,
        int page,
      ) =>
          cache.searchPage(provider, query, page, (_, n) => fetch(provider, n));
      await search(OnlineProvider.usda, ' Apple ', 1);
      await expectLater(
        search(OnlineProvider.usda, 'apple', 2),
        throwsStateError,
      );
      final result = await search(OnlineProvider.usda, 'apple', 2);
      expect(result.rawIds, {'raw'});
      expect(result.hasMore, isTrue);
      await search(OnlineProvider.openFoodFacts, 'apple', 1);
      await search(OnlineProvider.usda, 'APPLE', 1);
      expect(calls, [
        (OnlineProvider.usda, 1),
        (OnlineProvider.usda, 2),
        (OnlineProvider.usda, 2),
        (OnlineProvider.openFoodFacts, 1),
      ]);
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
