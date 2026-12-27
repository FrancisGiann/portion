import 'dart:async';
import 'dart:io';

import 'models.dart';
import 'online.dart';
import 'store.dart';

/// Validates retail GTINs without parsing them as integers.
bool validRetailCode(String code) {
  if (!RegExp(r'^(?:[0-9]{8}|[0-9]{12}|[0-9]{13})$').hasMatch(code)) {
    return false;
  }
  var sum = 0;
  for (var i = 0; i < code.length - 1; i++) {
    final weight = (code.length - 2 - i).isEven ? 3 : 1;
    sum += (code.codeUnitAt(i) - 48) * weight;
  }
  return (10 - sum % 10) % 10 == code.codeUnitAt(code.length - 1) - 48;
}

/// UPC-A and its zero-prefixed EAN-13 represent the same product.
String? canonicalRetailCode(String input) {
  final code = input.trim();
  if (!validRetailCode(code)) return null;
  return code.length == 12 ? '0$code' : code;
}

/// Expands an eight-digit UPC-E (including its number system and check digit).
String? expandUpce(String code) {
  if (!RegExp(r'^[01][0-9]{7}$').hasMatch(code)) return null;
  final digits = code.substring(1, 7);
  final body = switch (digits[5]) {
    '0' ||
    '1' ||
    '2' => '${digits.substring(0, 2)}${digits[5]}0000${digits.substring(2, 5)}',
    '3' => '${digits.substring(0, 3)}00000${digits.substring(3, 5)}',
    '4' => '${digits.substring(0, 4)}00000${digits[4]}',
    _ => '${digits.substring(0, 5)}0000${digits[5]}',
  };
  final expanded = '${code[0]}$body${code[7]}';
  return validRetailCode(expanded) ? expanded : null;
}

List<String> barcodeAliases(String canonical) => [
  canonical,
  if (canonical.length == 13 && canonical.startsWith('0'))
    canonical.substring(1),
];

enum BarcodeStatus {
  found,
  notFound,
  unavailable,
  invalidNutrition,
  storageError,
}

class BarcodeResult {
  final BarcodeStatus status;
  final Food? food;
  const BarcodeResult(this.status, [this.food]);
}

class BarcodeLookup {
  final TrackerStore store;
  final OnlineFoods online;
  final Map<String, Future<BarcodeResult>> _inFlight = {};
  BarcodeLookup(this.store, this.online);

  Future<BarcodeResult> lookup(String input) {
    final code = canonicalRetailCode(input);
    if (code == null) {
      return Future.value(const BarcodeResult(BarcodeStatus.notFound));
    }
    return _inFlight.putIfAbsent(code, () async {
      try {
        return await _lookup(code);
      } finally {
        _inFlight.remove(code);
      }
    });
  }

  Future<BarcodeResult> _lookup(String code) async {
    try {
      for (final id in [
        'barcode:$code',
        for (final alias in barcodeAliases(code)) 'off:$alias',
      ]) {
        final food = await store.food(id);
        if (food != null && food.valid) {
          return BarcodeResult(BarcodeStatus.found, food);
        }
      }
      final bundled = await store.foodByBarcode(code);
      if (bundled != null && bundled.valid) {
        return BarcodeResult(BarcodeStatus.found, bundled);
      }
    } catch (_) {
      return const BarcodeResult(BarcodeStatus.storageError);
    }
    final Map<String, dynamic>? product;
    try {
      product = await online.barcodeProduct(code);
    } on TimeoutException {
      return const BarcodeResult(BarcodeStatus.unavailable);
    } on IOException {
      return const BarcodeResult(BarcodeStatus.unavailable);
    } on FormatException {
      return const BarcodeResult(BarcodeStatus.invalidNutrition);
    } catch (_) {
      return const BarcodeResult(BarcodeStatus.unavailable);
    }
    if (product == null) return const BarcodeResult(BarcodeStatus.notFound);
    final food = parseBarcodeFood(product, code);
    if (food == null) {
      return const BarcodeResult(BarcodeStatus.invalidNutrition);
    }
    try {
      await store.cacheFood(food);
      return BarcodeResult(BarcodeStatus.found, food);
    } catch (_) {
      return const BarcodeResult(BarcodeStatus.storageError);
    }
  }
}

/// Reads only explicit, single quantities. Multipacks and mixed units need
/// separate confirmation and are deliberately not inferred.
(double, String)? _quantity(Object? amount, Object? rawUnit) {
  final n = number(amount);
  if (n == null || !n.isFinite || n <= 0 || n > 1000000) return null;
  final unit = rawUnit?.toString().trim().toLowerCase();
  return switch (unit) {
    'kg' => (n * 1000, 'g'),
    'g' => (n, 'g'),
    'l' => (n * 1000, 'mL'),
    'ml' => (n, 'mL'),
    _ => null,
  };
}

(double, String)? _measuredQuantity(Object? value) {
  if (value is! String) return null;
  final match = RegExp(
    r'^\s*([0-9]+(?:\.[0-9]+)?)\s*(g|kg|ml|l)\s*$',
    caseSensitive: false,
  ).firstMatch(value);
  return match == null ? null : _quantity(match.group(1), match.group(2));
}

Food? parseBarcodeFood(Map<String, dynamic> product, String requestedCode) {
  final code = canonicalRetailCode(requestedCode);
  final returnedCode = canonicalRetailCode('${product['code'] ?? ''}');
  if (code == null || returnedCode != code) return null;
  final name = product['product_name'];
  final n = product['nutriments'];
  if (name is! String || name.trim().isEmpty || n is! Map) return null;

  final serving =
      _quantity(
        product['serving_quantity'],
        product['serving_quantity_unit'],
      ) ??
      _measuredQuantity(product['serving_size']);
  final package =
      _quantity(
        product['product_quantity'],
        product['product_quantity_unit'],
      ) ??
      _measuredQuantity(product['quantity']);
  final per = product['nutrition_data_per']?.toString().toLowerCase();
  final kcal100 = number(n['energy-kcal_100g']);
  final kcalServing = number(n['energy-kcal_serving']);
  // OFF uses the _100g suffix and the 100g selector for both 100 g and
  // 100 mL. Explicit structured units determine the dimension. Conflicting
  // units must never be used to convert servings or packages.
  final volume =
      per == '100ml' ||
      (serving?.$2 == 'mL' && (package == null || package.$2 == 'mL')) ||
      (package?.$2 == 'mL' && serving == null);
  final use100 =
      validAmount(kcal100) && !(per == 'serving' && validAmount(kcalServing));
  if (!use100 && !validAmount(kcalServing)) return null;
  final basisUnit = use100 ? (volume ? 'mL' : 'g') : 'serving';
  final basisQuantity = use100 ? 100.0 : 1.0;
  double? macro(String key) {
    final v = number(n['${key}_${use100 ? '100g' : 'serving'}']);
    return validAmount(v) ? v : null;
  }

  final units = <PortionUnit>[];
  if (use100 && serving != null && serving.$2 == basisUnit) {
    units.add(PortionUnit('serving', 1, serving.$1));
  }
  if (!use100 && serving != null) {
    units.add(PortionUnit(serving.$2, serving.$1, 1));
  }
  if (use100 && package != null && package.$2 == basisUnit) {
    units.add(PortionUnit('package', 1, package.$1));
  } else if (!use100 &&
      serving != null &&
      package != null &&
      serving.$2 == package.$2) {
    units.add(PortionUnit('package', 1, package.$1 / serving.$1));
  }
  final food = Food(
    id: 'off:$code',
    name: name.trim(),
    source: 'Open Food Facts',
    sourceId: '${product['code']}',
    brand: product['brands'] is String
        ? (product['brands'] as String).trim()
        : '',
    basisUnit: basisUnit,
    basisQuantity: basisQuantity,
    nutrition: Nutrition(
      use100 ? kcal100! : kcalServing!,
      macro('proteins'),
      macro('carbohydrates'),
      macro('fat'),
    ),
    units: units,
    sourceUrl: 'https://world.openfoodfacts.org/product/${product['code']}',
  );
  return food.valid ? food : null;
}
