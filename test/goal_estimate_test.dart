import 'package:calorie_tracker/data/goal_estimate.dart';
import 'package:flutter_test/flutter_test.dart';

GoalProfile profile({
  double height = 180,
  double weight = 80,
  int age = 30,
  EstimateSex sex = EstimateSex.male,
  ActivityLevel activity = ActivityLevel.moderate,
  WeightGoal goal = WeightGoal.maintain,
  bool excluded = false,
  double pace = .25,
}) => GoalProfile(
  heightCm: height,
  weightKg: weight,
  age: age,
  sex: sex,
  activity: activity,
  goal: goal,
  pregnantOrBreastfeeding: excluded,
  lossKgPerWeek: pace,
);

void main() {
  test('calculates resting energy and rounds activity-adjusted goals', () {
    final maintenance = GoalEstimate.calculate(profile());
    expect(maintenance.restingKcal, 1780);
    expect(maintenance.maintenanceKcal, closeTo(2759, .001));
    expect(maintenance.dailyKcal, 2750);
    expect(
      GoalEstimate.calculate(profile(weight: 90, goal: WeightGoal.lose))
          .dailyKcal,
      2650,
    );
    expect(
      GoalEstimate.calculate(profile(goal: WeightGoal.gain)).dailyKcal,
      3000,
    );
    final female = GoalEstimate.calculate(
      profile(
        height: 165,
        weight: 60,
        sex: EstimateSex.female,
        activity: ActivityLevel.sedentary,
      ),
    );
    expect(female.restingKcal, 1320.25);
    expect(female.dailyKcal, 1600);
  });

  test('supports a half-kilo pace and rejects large deficits', () {
    expect(
      GoalEstimate.calculate(
        profile(weight: 90, goal: WeightGoal.lose, pace: .5),
      ).dailyKcal,
      2350,
    );
    expect(
      GoalEstimate.calculate(
        profile(weight: 90, goal: WeightGoal.lose, pace: 1),
      ).dailyKcal,
      isNull,
    );
  });

  test('rejects unsafe and invalid inputs', () {
    for (final p in [
      profile(age: 17),
      profile(height: double.nan),
      profile(weight: double.infinity),
      profile(height: 190, weight: 60, goal: WeightGoal.lose),
      profile(excluded: true),
      profile(
        height: 100,
        weight: 30,
        age: 100,
        activity: ActivityLevel.sedentary,
        goal: WeightGoal.lose,
      ),
      profile(
        height: 250,
        weight: 350,
        activity: ActivityLevel.high,
        goal: WeightGoal.gain,
      ),
    ]) {
      final result = GoalEstimate.calculate(p);
      expect(result.dailyKcal, isNull);
      expect(result.error, isNotNull);
    }
  });

  test('profile round trips and rejects malformed storage', () {
    final p = profile(goal: WeightGoal.gain, excluded: true);
    final copy = GoalProfile.decode(p.encode())!;
    expect(copy.weightKg, 80);
    expect(copy.goal, WeightGoal.gain);
    expect(copy.pregnantOrBreastfeeding, true);
    expect(GoalProfile.decode('not json'), isNull);
    expect(GoalProfile.decode('{}'), isNull);
  });
}
