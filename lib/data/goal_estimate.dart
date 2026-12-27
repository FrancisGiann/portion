import 'dart:convert';

enum EstimateSex { female, male }

enum ActivityLevel { sedentary, light, moderate, high }

enum WeightGoal { lose, maintain, gain }

extension ActivityEstimate on ActivityLevel {
  double get multiplier => switch (this) {
    ActivityLevel.sedentary => 1.2,
    ActivityLevel.light => 1.375,
    ActivityLevel.moderate => 1.55,
    ActivityLevel.high => 1.725,
  };
  String get description => switch (this) {
    ActivityLevel.sedentary => 'Mostly sitting, little exercise',
    ActivityLevel.light => 'Light exercise 1–3 days/week',
    ActivityLevel.moderate => 'Exercise 3–5 days/week',
    ActivityLevel.high => 'Hard exercise most days',
  };
}

class GoalProfile {
  final double heightCm, weightKg;
  final int age;
  final EstimateSex sex;
  final ActivityLevel activity;
  final WeightGoal goal;
  final bool pregnantOrBreastfeeding;
  final double lossKgPerWeek;
  const GoalProfile({
    required this.heightCm,
    required this.weightKg,
    required this.age,
    required this.sex,
    required this.activity,
    required this.goal,
    this.pregnantOrBreastfeeding = false,
    this.lossKgPerWeek = 0.25,
  });

  String encode() => jsonEncode({
    'heightCm': heightCm,
    'weightKg': weightKg,
    'age': age,
    'sex': sex.name,
    'activity': activity.name,
    'goal': goal.name,
    'pregnantOrBreastfeeding': pregnantOrBreastfeeding,
    'lossKgPerWeek': lossKgPerWeek,
  });

  static GoalProfile? decode(String? value) {
    if (value == null) return null;
    try {
      final data = jsonDecode(value) as Map<String, dynamic>;
      return GoalProfile(
        heightCm: (data['heightCm'] as num).toDouble(),
        weightKg: (data['weightKg'] as num).toDouble(),
        age: data['age'] as int,
        sex: EstimateSex.values.byName(data['sex'] as String),
        activity: ActivityLevel.values.byName(data['activity'] as String),
        goal: WeightGoal.values.byName(data['goal'] as String),
        pregnantOrBreastfeeding:
            data['pregnantOrBreastfeeding'] as bool? ?? false,
        lossKgPerWeek: (data['lossKgPerWeek'] as num?)?.toDouble() ?? 0.25,
      );
    } catch (_) {
      return null;
    }
  }
}

class GoalEstimate {
  final int? dailyKcal;
  final double? restingKcal, maintenanceKcal;
  final String? error;
  const GoalEstimate._(
    this.dailyKcal,
    this.restingKcal,
    this.maintenanceKcal,
    this.error,
  );
  factory GoalEstimate.invalid(String error) =>
      GoalEstimate._(null, null, null, error);

  static const lossPaces = [0.25, 0.5, 0.75, 1.0];

  // This static energy-density approximation is only an initial planning
  // assumption. Weight changes include water and lean mass, and energy
  // expenditure changes over time. It cannot predict fat loss.
  static double initialDeficit(double kgPerWeek) => kgPerWeek * 7700 / 7;

  // Mifflin–St Jeor resting energy equation for adults.
  factory GoalEstimate.calculate(GoalProfile p) {
    if (!p.heightCm.isFinite ||
        !p.weightKg.isFinite ||
        p.heightCm < 100 ||
        p.heightCm > 250 ||
        p.weightKg < 30 ||
        p.weightKg > 350 ||
        p.age < 18 ||
        p.age > 100) {
      return GoalEstimate.invalid(
        'Enter an age of 18–100, height of 100–250 cm and weight of 30–350 kg.',
      );
    }
    if (p.pregnantOrBreastfeeding) {
      return GoalEstimate.invalid(
        'This adult estimate does not cover pregnancy or breastfeeding. Ask a qualified clinician for a target.',
      );
    }
    final bmi = p.weightKg / ((p.heightCm / 100) * (p.heightCm / 100));
    if (p.goal == WeightGoal.lose && bmi < 25) {
      return GoalEstimate.invalid(
        'A weight-loss estimate is available for adults with a BMI of 25 or higher. Discuss individual needs with a qualified clinician.',
      );
    }
    final resting =
        10 * p.weightKg +
        6.25 * p.heightCm -
        5 * p.age +
        (p.sex == EstimateSex.male ? 5 : -161);
    final maintenance = resting * p.activity.multiplier;
    if (p.goal == WeightGoal.lose && !lossPaces.contains(p.lossKgPerWeek)) {
      return GoalEstimate.invalid('Choose a supported weekly pace.');
    }
    final deficit = initialDeficit(p.lossKgPerWeek);
    final minimum = p.sex == EstimateSex.female ? 1200 : 1500;
    if (p.goal == WeightGoal.lose &&
        (deficit > 900 ||
            deficit > maintenance * 0.30 ||
            maintenance - deficit < minimum)) {
      return GoalEstimate.invalid(
        'This pace needs a large calorie reduction. Choose a slower pace or ask a qualified clinician for guidance.',
      );
    }
    final adjustment = switch (p.goal) {
      WeightGoal.lose => -deficit,
      WeightGoal.maintain => 0.0,
      WeightGoal.gain => 250.0,
    };
    final target = ((maintenance + adjustment) / 50).round() * 50;
    if (target < minimum || target > 6000) {
      return GoalEstimate.invalid(
        'The estimate falls outside the supported range. Ask a qualified clinician for a target.',
      );
    }
    return GoalEstimate._(target, resting, maintenance, null);
  }
}
