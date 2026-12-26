import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import 'models.dart';

class OnlineFoods {
  static final List<DateTime> _offRequests = [];
  static final List<DateTime> _demoRequests = [];
  static const _secure = MethodChannel('com.giann.calorie_tracker/secure');

  Future<String> key() async {
    try {
      return await _secure.invokeMethod<String>('getKey') ?? 'DEMO_KEY';
    } on PlatformException {
      return 'DEMO_KEY';
    }
  }

  Future<void> setKey(String value) async {
    await _secure.invokeMethod<void>('setKey', value.trim());
  }

  Future<dynamic> _get(Uri uri) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 10));
      req.headers.set(
        HttpHeaders.userAgentHeader,
        'Portion/1.0 (Android; offline-first nutrition app)',
      );
      final res = await req.close().timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) {
        throw const HttpException('Provider unavailable');
      }
      final body = await utf8.decoder
          .bind(res)
          .join()
          .timeout(const Duration(seconds: 12));
      return jsonDecode(body);
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>?> barcodeProduct(String code) async {
    // Validate before interpolating into the path.
    if (!RegExp(r'^(?:[0-9]{8}|[0-9]{12}|[0-9]{13})$').hasMatch(code)) {
      throw const FormatException('Invalid barcode');
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    Future<Map<String, dynamic>?> request() async {
      final req = await client.getUrl(
        Uri.https('world.openfoodfacts.org', '/api/v2/product/$code.json', {
          'fields': 'code,product_name,brands,nutriments,nutrition_data_per,serving_size,serving_quantity,serving_quantity_unit,quantity,product_quantity,product_quantity_unit',
        }),
      );
      req.headers.set(
        HttpHeaders.userAgentHeader,
        'Portion/1.0 (Android; offline-first nutrition app)',
      );
      final res = await req.close();
      if (res.statusCode == 404) return null;
      if (res.statusCode != 200) {
        throw const HttpException('Provider unavailable');
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in res) {
        if (bytes.length + chunk.length > 2 * 1024 * 1024) {
          throw const FormatException('Product response is too large');
        }
        bytes.add(chunk);
      }
      final decoded = jsonDecode(utf8.decode(bytes.takeBytes()));
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Invalid response');
      }
      if (decoded['status'] == 0) return null;
      if (decoded['status'] != 1 || decoded['product'] is! Map) {
        throw const FormatException('Invalid product');
      }
      return Map<String, dynamic>.from(decoded['product'] as Map)
        ..putIfAbsent('code', () => decoded['code']);
    }

    try {
      return await request().timeout(const Duration(seconds: 12));
    } finally {
      client.close(force: true);
    }
  }

  Future<List<Food>> usda(String query) async {
    final apiKey = await key();
    if (apiKey == 'DEMO_KEY') {
      final now = DateTime.now();
      _demoRequests.removeWhere(
        (d) => now.difference(d).abs() >= const Duration(days: 1),
      );
      final hour = _demoRequests
          .where((d) => now.difference(d).abs() < const Duration(hours: 1))
          .length;
      if (hour >= 30 || _demoRequests.length >= 50) {
        throw const HttpException('Search limit reached');
      }
      _demoRequests.add(now);
    }
    final data = await _get(
      Uri.https('api.nal.usda.gov', '/fdc/v1/foods/search', {
        'query': query,
        'pageSize': '15',
        'api_key': apiKey,
      }),
    );
    final result = <Food>[];
    for (final item in (data['foods'] as List? ?? [])) {
      if (item is! Map) continue;
      final id = item['fdcId']?.toString(),
          name = item['description']?.toString();
      if (id == null || name == null || name.trim().isEmpty) continue;
      final nutrients = <int, double>{};
      for (final n in (item['foodNutrients'] as List? ?? [])) {
        if (n is! Map) continue;
        final nid = number(
          n['nutrientId'] ??
              (n['nutrient'] is Map ? n['nutrient']['id'] : null),
        )?.toInt();
        final value = number(n['value'] ?? n['amount']);
        if (nid != null && validAmount(value)) nutrients[nid] = value!;
      }
      final kcal = nutrients[1008];
      if (kcal == null) continue;
      final f = Food(
        id: 'usda:$id',
        name: name,
        source: 'USDA FoodData Central',
        sourceId: id,
        brand: item['brandOwner']?.toString() ?? '',
        basisUnit: 'g',
        basisQuantity: 100,
        nutrition: Nutrition(
          kcal,
          nutrients[1003],
          nutrients[1005],
          nutrients[1004],
        ),
        sourceUrl: 'https://fdc.nal.usda.gov/food-details/$id/nutrients',
      );
      if (f.valid) result.add(f);
    }
    return result;
  }

  Future<List<Food>> openFoodFacts(String query) async {
    final now = DateTime.now();
    _offRequests.removeWhere(
      (d) => now.difference(d).abs() >= const Duration(minutes: 1),
    );
    if (_offRequests.length >= 10) {
      throw const HttpException('Search limit reached');
    }
    _offRequests.add(now);
    final data = await _get(
      Uri.https('world.openfoodfacts.org', '/cgi/search.pl', {
        'search_terms': query,
        'search_simple': '1',
        'action': 'process',
        'json': '1',
        'page_size': '15',
        'fields': 'code,product_name,brands,nutriments',
      }),
    );
    final result = <Food>[];
    for (final item in (data['products'] as List? ?? [])) {
      if (item is! Map || item['nutriments'] is! Map) continue;
      final id = item['code']?.toString(),
          name = item['product_name']?.toString();
      if (id == null || name == null || name.trim().isEmpty) continue;
      final n = item['nutriments'] as Map;
      final kcal100 = number(n['energy-kcal_100g']);
      final kcalServing = number(n['energy-kcal_serving']);
      final per100 = validAmount(kcal100);
      if (!per100 && !validAmount(kcalServing)) continue;
      double? macro(String key) {
        final v = number(n['${key}_${per100 ? '100g' : 'serving'}']);
        return validAmount(v) ? v : null;
      }

      final f = Food(
        id: 'off:$id',
        name: name,
        source: 'Open Food Facts',
        sourceId: id,
        brand: item['brands']?.toString() ?? '',
        basisUnit: per100 ? 'g' : 'serving',
        basisQuantity: per100 ? 100 : 1,
        nutrition: Nutrition(
          per100 ? kcal100! : kcalServing!,
          macro('proteins'),
          macro('carbohydrates'),
          macro('fat'),
        ),
        sourceUrl: 'https://world.openfoodfacts.org/product/$id',
      );
      if (f.valid) result.add(f);
    }
    return result;
  }

  Future<(List<Food>, bool)> search(String query) async {
    var failed = false;
    Future<List<Food>> safely(Future<List<Food>> call) async {
      try {
        return await call;
      } catch (_) {
        failed = true;
        return [];
      }
    }

    final results = await Future.wait([
      safely(usda(query)),
      safely(openFoodFacts(query)),
    ]);
    return (results.expand((r) => r).toList(), failed);
  }
}
