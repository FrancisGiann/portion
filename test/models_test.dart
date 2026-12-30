import 'package:flutter_test/flutter_test.dart';
import 'package:calorie_tracker/data/models.dart';

void main() {
  const rice = Food(
    id: 'test:rice',
    name: 'Rice',
    source: 'Test',
    sourceId: 'rice',
    basisUnit: 'g',
    basisQuantity: 100,
    nutrition: Nutrition(130, 2, 30, 1),
    units: [PortionUnit('cup', 1, 160)],
  );
  test('converts a half cup and grams on the same basis', () {
    final half = Selection.fromUnit(rice, rice.units.first, .5);
    expect(half.basisQuantity, 80);
    expect(half.nutrition.kcal, 104);
    expect(rice.forBasis(150).kcal, 195);
    expect(rice.forBasis(180).kcal, 234);
    expect(rice.forBasis(200).kcal, 260);
  });
  test('normalizes stated counts and removes duplicate measures', () {
    const food = Food(
      id: 'test:rolls',
      name: 'Rolls',
      source: 'Test',
      sourceId: 'rolls',
      basisUnit: 'g',
      basisQuantity: 100,
      nutrition: Nutrition(200, 10, 20, 5),
      units: [
        PortionUnit('pieces', 4, 120),
        PortionUnit('piece', 1, 30),
        PortionUnit('serving', 1, 120),
      ],
    );
    final units = food.portionUnits;
    expect(units.map((u) => u.unit), ['piece', 'serving', 'g']);
    final two = Selection.fromUnit(food, units.first, 2);
    expect(two.portion, '2 pieces');
    expect(two.basisQuantity, 60);
    expect(two.nutrition.kcal, 120);
    final half = Selection.fromUnit(food, units[1], .5);
    expect(half.portion, '0.5 serving');
    expect(half.nutrition.kcal, 120);
  });
  test('sums before rounding', () {
    const serving = Nutrition(205, 10, 20, 5);
    final total = Nutrition.sum([serving.scale(.5), serving.scale(.5)]);
    expect(total.kcal.round(), 205);
  });
  test('unknown macros remain unknown and invalid portions are rejected', () {
    final total = Nutrition.sum([
      const Nutrition(10, null, 2, 0),
      const Nutrition(20, 1, 3, 1),
    ]);
    expect(total.protein, 1);
    expect(total.partialProtein, isTrue);
    expect(
      Nutrition.sum([const Nutrition(10, null, null, null)]).protein,
      isNull,
    );
    expect(() => rice.forBasis(0), throwsArgumentError);
    expect(() => rice.forBasis(double.nan), throwsArgumentError);
  });
  test('dates use local calendar fields and IDs are distinct', () {
    expect(localDate(DateTime(2026, 1, 2, 23, 59)), '2026-01-02');
    expect(newId(), isNot(newId()));
  });
}
