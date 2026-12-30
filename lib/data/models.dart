import 'dart:convert';
import 'dart:math';

String newId() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

String localDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

double? number(Object? value) =>
    value is num ? value.toDouble() : double.tryParse('$value');
bool validAmount(double? value) =>
    value != null && value.isFinite && value >= 0;

class Nutrition {
  final double kcal;
  final double? protein, carbs, fat;
  final bool partialProtein, partialCarbs, partialFat;
  const Nutrition(
    this.kcal,
    this.protein,
    this.carbs,
    this.fat, {
    this.partialProtein = false,
    this.partialCarbs = false,
    this.partialFat = false,
  });

  factory Nutrition.fromJson(Map<String, dynamic> json) => Nutrition(
    number(json['kcal']) ?? double.nan,
    number(json['protein']),
    number(json['carbs']),
    number(json['fat']),
    partialProtein: json['partialProtein'] as bool? ?? false,
    partialCarbs: json['partialCarbs'] as bool? ?? false,
    partialFat: json['partialFat'] as bool? ?? false,
  );
  Map<String, dynamic> toJson() => {
    'kcal': kcal,
    'protein': protein,
    'carbs': carbs,
    'fat': fat,
    'partialProtein': partialProtein,
    'partialCarbs': partialCarbs,
    'partialFat': partialFat,
  };
  bool get valid =>
      validAmount(kcal) &&
      [protein, carbs, fat].every((n) => n == null || validAmount(n));
  Nutrition scale(double factor) {
    if (!factor.isFinite || factor <= 0 || !valid) {
      throw ArgumentError('Invalid nutrition or portion');
    }
    final result = Nutrition(
      kcal * factor,
      protein == null ? null : protein! * factor,
      carbs == null ? null : carbs! * factor,
      fat == null ? null : fat! * factor,
      partialProtein: partialProtein,
      partialCarbs: partialCarbs,
      partialFat: partialFat,
    );
    if (!result.valid) throw ArgumentError('Portion is too large');
    return result;
  }

  static Nutrition sum(Iterable<Nutrition> values) {
    var energy = 0.0, p = 0.0, c = 0.0, f = 0.0;
    var hasP = false, hasC = false, hasF = false;
    var partialP = false, partialC = false, partialF = false;
    for (final n in values) {
      energy += n.kcal;
      if (n.protein == null) {
        partialP = true;
      } else {
        hasP = true;
        partialP |= n.partialProtein;
        p += n.protein!;
      }
      if (n.carbs == null) {
        partialC = true;
      } else {
        hasC = true;
        partialC |= n.partialCarbs;
        c += n.carbs!;
      }
      if (n.fat == null) {
        partialF = true;
      } else {
        hasF = true;
        partialF |= n.partialFat;
        f += n.fat!;
      }
    }
    final empty = values.isEmpty;
    return Nutrition(
      energy,
      hasP || empty ? p : null,
      hasC || empty ? c : null,
      hasF || empty ? f : null,
      partialProtein: partialP,
      partialCarbs: partialC,
      partialFat: partialF,
    );
  }
}

class PortionUnit {
  final String unit;
  final double quantity, basisQuantity;
  const PortionUnit(this.unit, this.quantity, this.basisQuantity);
  factory PortionUnit.fromJson(Map<String, dynamic> j) => PortionUnit(
    j['unit'] as String,
    (j['quantity'] as num).toDouble(),
    (j['basisQuantity'] as num).toDouble(),
  );
  Map<String, dynamic> toJson() => {
    'unit': unit,
    'quantity': quantity,
    'basisQuantity': basisQuantity,
  };
  String get label => '${formatQuantity(quantity)} $unit';
}

String formatQuantity(double n) => n == n.roundToDouble()
    ? n.toInt().toString()
    : n.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '');

String portionLabel(double quantity, String unit) {
  final label = unit.toLowerCase();
  final singular = switch (label) {
    'pieces' => 'piece',
    'servings' => 'serving',
    'cups' => 'cup',
    'slices' => 'slice',
    'bottles' => 'bottle',
    'cans' => 'can',
    'packages' => 'package',
    _ => unit,
  };
  final plural =
      quantity > 1 &&
      const {
        'piece',
        'serving',
        'cup',
        'slice',
        'bowl',
        'package',
        'bottle',
        'can',
      }.contains(singular.toLowerCase());
  return '${formatQuantity(quantity)} ${plural ? '${singular}s' : singular}';
}

String kcalText(double n) => n.round().toString().replaceAllMapped(
  RegExp(r'\B(?=(\d{3})+(?!\d))'),
  (_) => ',',
);

class Food {
  final String id,
      name,
      source,
      sourceId,
      basisUnit,
      preparation,
      aliases,
      brand;
  final double basisQuantity;
  final Nutrition nutrition;
  final List<PortionUnit> units;
  final bool estimated;
  final String? sourceUrl, verifiedAt, barcode;
  const Food({
    required this.id,
    required this.name,
    required this.source,
    required this.sourceId,
    required this.basisUnit,
    required this.basisQuantity,
    required this.nutrition,
    this.units = const [],
    this.preparation = '',
    this.aliases = '',
    this.brand = '',
    this.estimated = true,
    this.sourceUrl,
    this.verifiedAt,
    this.barcode,
  });
  factory Food.fromJson(Map<String, dynamic> j) => Food(
    id: j['id'] as String,
    name: j['name'] as String,
    source: j['source'] as String,
    sourceId: j['sourceId'] as String? ?? '',
    basisUnit: j['basisUnit'] as String,
    basisQuantity: (j['basisQuantity'] as num).toDouble(),
    nutrition: Nutrition.fromJson(
      Map<String, dynamic>.from(j['nutrition'] as Map),
    ),
    units: (j['units'] as List? ?? [])
        .map((u) => PortionUnit.fromJson(Map<String, dynamic>.from(u as Map)))
        .toList(),
    preparation: j['preparation'] as String? ?? '',
    aliases: j['aliases'] as String? ?? '',
    brand: j['brand'] as String? ?? '',
    estimated: j['estimated'] as bool? ?? true,
    sourceUrl: j['sourceUrl'] as String?,
    verifiedAt: j['verifiedAt'] as String?,
    barcode: j['barcode'] as String?,
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'source': source,
    'sourceId': sourceId,
    'basisUnit': basisUnit,
    'basisQuantity': basisQuantity,
    'nutrition': nutrition.toJson(),
    'units': units.map((u) => u.toJson()).toList(),
    'preparation': preparation,
    'aliases': aliases,
    'brand': brand,
    'estimated': estimated,
    'sourceUrl': sourceUrl,
    'verifiedAt': verifiedAt,
    'barcode': barcode,
  };
  bool get valid =>
      name.trim().isNotEmpty &&
      basisQuantity.isFinite &&
      basisQuantity > 0 &&
      nutrition.valid &&
      units.every(
        (u) =>
            u.quantity.isFinite &&
            u.quantity > 0 &&
            u.basisQuantity.isFinite &&
            u.basisQuantity > 0,
      );
  PortionUnit get base => PortionUnit(basisUnit, basisQuantity, basisQuantity);

  /// Named measures expressed as one unit, with duplicate units removed.
  /// The base measure remains available for custom entry.
  List<PortionUnit> get portionUnits {
    final result = <PortionUnit>[];
    final seen = <String>{};
    for (final u in [...units, base]) {
      if (!u.quantity.isFinite ||
          u.quantity <= 0 ||
          !u.basisQuantity.isFinite ||
          u.basisQuantity <= 0) {
        continue;
      }
      final key = switch (u.unit.toLowerCase()) {
        'pieces' => 'piece',
        'servings' => 'serving',
        'cups' => 'cup',
        'slices' => 'slice',
        'bottles' => 'bottle',
        'cans' => 'can',
        'packages' => 'package',
        _ => u.unit.toLowerCase(),
      };
      if (!seen.add(key)) continue;
      result.add(
        key == 'piece' || key == 'serving'
            ? PortionUnit(key, 1, u.basisQuantity / u.quantity)
            : PortionUnit(
                key == 'cup' || key == 'slice' ? key : u.unit,
                u.quantity,
                u.basisQuantity,
              ),
      );
    }
    return result;
  }

  Nutrition forBasis(double quantity) =>
      nutrition.scale(quantity / basisQuantity);
}

class Selection {
  final Food food;
  final double basisQuantity;
  final String portion;
  const Selection(this.food, this.basisQuantity, this.portion);
  Nutrition get nutrition => food.forBasis(basisQuantity);
  factory Selection.fromUnit(
    Food food,
    PortionUnit unit, [
    double multiplier = 1,
  ]) => Selection(
    food,
    unit.basisQuantity * multiplier,
    portionLabel(unit.quantity * multiplier, unit.unit),
  );
  Map<String, dynamic> toJson() => {
    'foodId': food.id,
    'basisQuantity': basisQuantity,
    'portion': portion,
  };
}

class LogEntry {
  final String id, date, name, portion, source;
  final int timestamp;
  final Nutrition nutrition;
  final Map<String, dynamic>? details;
  const LogEntry({
    required this.id,
    required this.date,
    required this.timestamp,
    required this.name,
    required this.portion,
    required this.source,
    required this.nutrition,
    this.details,
  });
  Map<String, dynamic> toRow() => {
    'id': id,
    'date': date,
    'timestamp': timestamp,
    'name': name,
    'portion': portion,
    'source': source,
    'nutrition': jsonEncode(nutrition.toJson()),
    'details': details == null ? null : jsonEncode(details),
    'deleted': 0,
  };
  factory LogEntry.fromRow(Map<String, Object?> row) => LogEntry(
    id: row['id'] as String,
    date: row['date'] as String,
    timestamp: row['timestamp'] as int,
    name: row['name'] as String,
    portion: row['portion'] as String,
    source: row['source'] as String,
    details: row['details'] == null
        ? null
        : jsonDecode(row['details'] as String) as Map<String, dynamic>,
    nutrition: Nutrition.fromJson(
      jsonDecode(row['nutrition'] as String) as Map<String, dynamic>,
    ),
  );
}

class PendingLog {
  final LogEntry entry;
  final List<Food> cache;
  const PendingLog(this.entry, this.cache);
  Map<String, dynamic> toJson() => {
    'entry': entry.toRow(),
    'cache': cache.map((f) => f.toJson()).toList(),
  };
  factory PendingLog.fromJson(Map<String, dynamic> json) => PendingLog(
    LogEntry.fromRow(Map<String, Object?>.from(json['entry'] as Map)),
    (json['cache'] as List)
        .map((f) => Food.fromJson(Map<String, dynamic>.from(f as Map)))
        .toList(),
  );
}

class PersonalServing {
  final String id, name, foodId, portion;
  final double basisQuantity;
  const PersonalServing(
    this.id,
    this.name,
    this.foodId,
    this.basisQuantity,
    this.portion,
  );
}

class Combo {
  final String id, name;
  final List<Map<String, dynamic>> components;
  const Combo(this.id, this.name, this.components);
}
