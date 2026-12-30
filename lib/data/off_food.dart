import 'models.dart';
import 'retail_code.dart';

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
    'cl' => (n * 10, 'mL'),
    'dl' => (n * 100, 'mL'),
    'ml' => (n, 'mL'),
    _ => null,
  };
}

(double, String)? _measuredQuantity(Object? value) {
  if (value is! String) return null;
  final match = RegExp(
    r'^\s*([0-9]+(?:[.,][0-9]+)?)\s*(g|kg|ml|cl|dl|l)\s*$',
    caseSensitive: false,
  ).firstMatch(value);
  return match == null
      ? null
      : _quantity(match.group(1)!.replaceAll(',', '.'), match.group(2));
}

// A count is usable only when the label explicitly gives both the count and
// the measured size of that serving. Package size alone cannot establish it.
(double, String, double, String)? _countedServing(Object? value) {
  if (value is! String) return null;
  final match = RegExp(
    r'^\s*(\d+(?:\.\d+)?)\s*(pieces?|slices?)\s*\(\s*(\d+(?:\.\d+)?)\s*(g|kg|ml|l)\s*\)\s*$',
    caseSensitive: false,
  ).firstMatch(value);
  if (match == null) return null;
  final count = double.tryParse(match[1]!);
  final measure = _quantity(match[3], match[4]);
  if (count == null ||
      !count.isFinite ||
      count <= 0 ||
      count > 1000 ||
      measure == null) {
    return null;
  }
  final unit = match[2]!.toLowerCase().startsWith('piece') ? 'piece' : 'slice';
  return (count, unit, measure.$1, measure.$2);
}

// Packaging tags may include caps and lids. Only an unambiguous can or
// bottle tag can name the entire measured package.
String? _container(Object? tags) {
  final values = tags is List ? tags.map((v) => '$v') : '$tags'.split(',');
  const cans = {
    'en:can',
    'en:cans',
    'en:metal-cans',
    'en:aluminium-cans',
    'en:aluminum-cans',
    'en:steel-cans',
  };
  const bottles = {
    'en:bottle',
    'en:bottles',
    'en:plastic-bottles',
    'en:glass-bottles',
    'en:pet-bottles',
  };
  final kinds = <String>{};
  for (final value in values) {
    final tag = value.trim().toLowerCase();
    if (cans.contains(tag)) kinds.add('can');
    if (bottles.contains(tag)) kinds.add('bottle');
  }
  return kinds.length == 1 ? kinds.single : null;
}

(String, (double, String))? _namedServing(Object? value) {
  if (value is! String) return null;
  final match = RegExp(
    r'^\s*1\s+(can|bottle|glass|cup|portion|serving)\s*\(\s*([^()]+)\s*\)\s*$',
    caseSensitive: false,
  ).firstMatch(value);
  if (match == null) return null;
  final measure = _measuredQuantity(match[2]);
  return measure == null ? null : (match[1]!.toLowerCase(), measure);
}

Food? parseBarcodeFood(Map<String, dynamic> product, String requestedCode) {
  final code = canonicalRetailCode(requestedCode);
  final returnedCode = canonicalRetailCode('${product['code'] ?? ''}');
  if (code == null || returnedCode != code) return null;
  final name = product['product_name'];
  final n = product['nutriments'];
  if (name is! String || name.trim().isEmpty || n is! Map) return null;

  final counted = _countedServing(product['serving_size']);
  final named = _namedServing(product['serving_size']);
  final serving =
      _quantity(
        product['serving_quantity'],
        product['serving_quantity_unit'],
      ) ??
      _measuredQuantity(product['serving_size']) ??
      named?.$2 ??
      (counted == null ? null : (counted.$3, counted.$4));
  final package =
      _quantity(
        product['product_quantity'],
        product['product_quantity_unit'],
      ) ??
      _measuredQuantity(product['quantity']);
  final statedServing =
      _measuredQuantity(product['serving_size']) ??
      named?.$2 ??
      (counted == null ? null : (counted.$3, counted.$4));
  final statedPackage = _measuredQuantity(product['quantity']);
  bool disagrees((double, String)? a, (double, String)? b) =>
      a != null && b != null && (a.$2 != b.$2 || (a.$1 - b.$1).abs() > 0.0001);
  if (disagrees(serving, statedServing) || disagrees(package, statedPackage)) {
    return null;
  }
  final per = product['nutrition_data_per']?.toString().toLowerCase();
  final kcal100 = number(n['energy-kcal_100g']);
  final kcalServing = number(n['energy-kcal_serving']);
  // OFF uses _100g for both 100 g and 100 mL. Conflicting dimensions
  // cannot establish which measure the per-100 values describe.
  final conflict =
      serving != null && package != null && serving.$2 != package.$2;
  final volume = per == '100ml' || serving?.$2 == 'mL' || package?.$2 == 'mL';
  if ((conflict ||
          (per == '100ml' && (serving?.$2 == 'g' || package?.$2 == 'g'))) &&
      !(per == 'serving' && validAmount(kcalServing))) {
    return null;
  }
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
  if (counted != null &&
      serving != null &&
      counted.$4 == serving.$2 &&
      (counted.$3 - serving.$1).abs() < 0.0001 &&
      (!use100 || counted.$4 == basisUnit)) {
    units.add(
      PortionUnit(counted.$2, 1, (use100 ? counted.$3 : 1) / counted.$1),
    );
  }
  if (!use100 && serving != null) {
    units.add(PortionUnit(serving.$2, serving.$1, 1));
  }
  if (use100 && package != null && package.$2 == basisUnit) {
    var container = basisUnit == 'mL'
        ? _container(product['packaging_tags'])
        : null;
    if (basisUnit == 'mL' &&
        (named?.$1 == 'can' || named?.$1 == 'bottle') &&
        named!.$2.$2 == package.$2 &&
        (named.$2.$1 - package.$1).abs() < 0.0001 &&
        (container == null || container == named.$1)) {
      container = named.$1;
    }
    units.add(PortionUnit(container ?? 'package', 1, package.$1));
  } else if (!use100 &&
      serving != null &&
      package != null &&
      serving.$2 == package.$2) {
    units.add(
      PortionUnit(
        (serving.$2 == 'mL' ? _container(product['packaging_tags']) : null) ??
            'package',
        1,
        package.$1 / serving.$1,
      ),
    );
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
