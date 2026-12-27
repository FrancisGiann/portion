import 'package:flutter/material.dart';

import '../data/goal_estimate.dart';
import '../data/tracker.dart';
import 'common.dart';

const _profileKey = 'adult_goal_profile_v1';

class GoalSetup extends StatefulWidget {
  final Tracker t;
  const GoalSetup(this.t, {super.key});
  @override
  State<GoalSetup> createState() => _GoalSetupState();
}

class _GoalSetupState extends State<GoalSetup> {
  final height = TextEditingController(),
      feet = TextEditingController(),
      inches = TextEditingController(),
      weight = TextEditingController(),
      age = TextEditingController(),
      manual = TextEditingController();
  bool imperial = false, excluded = false, saving = false;
  EstimateSex? sex;
  ActivityLevel activity = ActivityLevel.sedentary;
  WeightGoal goal = WeightGoal.maintain;
  String? message;
  int stage = 0;
  double pace = 0.25;

  @override
  void initState() {
    super.initState();
    manual.text = '${widget.t.goal}';
    final p = GoalProfile.decode(widget.t.prefs.getString(_profileKey));
    if (p != null) {
      height.text = _number(p.heightCm);
      weight.text = _number(p.weightKg);
      age.text = '${p.age}';
      sex = p.sex;
      activity = p.activity;
      goal = p.goal;
      excluded = p.pregnantOrBreastfeeding;
      pace = GoalEstimate.lossPaces.contains(p.lossKgPerWeek)
          ? p.lossKgPerWeek
          : 0.25;
    }
  }

  String _number(double n) =>
      n.toStringAsFixed(1).replaceFirst(RegExp(r'\.0$'), '');
  double? _parse(TextEditingController c) {
    final n = double.tryParse(c.text.trim().replaceAll(',', '.'));
    return n != null && n.isFinite ? n : null;
  }

  GoalProfile? get profile {
    final h = imperial
        ? (_parse(feet) != null && _parse(inches) != null
              ? (_parse(feet)! * 12 + _parse(inches)!) * 2.54
              : null)
        : _parse(height);
    final w = _parse(weight);
    final a = int.tryParse(age.text.trim());
    if (h == null ||
        w == null ||
        a == null ||
        sex == null ||
        (imperial &&
            (_parse(feet)! < 0 ||
                _parse(feet)! % 1 != 0 ||
                _parse(inches)! < 0 ||
                _parse(inches)! >= 12))) {
      return null;
    }
    return GoalProfile(
      heightCm: h,
      weightKg: imperial ? w * 0.45359237 : w,
      age: a,
      sex: sex!,
      activity: activity,
      goal: goal,
      pregnantOrBreastfeeding: excluded,
      lossKgPerWeek: pace,
    );
  }

  void units(bool value) {
    if (value == imperial) return;
    final h = imperial
        ? (_parse(feet) != null && _parse(inches) != null
              ? (_parse(feet)! * 12 + _parse(inches)!) * 2.54
              : null)
        : _parse(height);
    final w = _parse(weight);
    setState(() {
      imperial = value;
      if (h != null && h > 0) {
        if (value) {
          final total = (h / 2.54).round();
          feet.text = '${total ~/ 12}';
          inches.text = '${total % 12}';
        } else {
          height.text = _number(h);
        }
      } else {
        height.clear();
        feet.clear();
        inches.clear();
      }
      weight.text = w == null
          ? ''
          : _number(value ? w / 0.45359237 : w * 0.45359237);
      message = null;
    });
  }

  Future<void> saveProfile({int? target}) async {
    final p = profile;
    if (p == null || GoalEstimate.calculate(p).error != null || saving) return;
    setState(() => saving = true);
    try {
      final saved = await widget.t.prefs.setString(_profileKey, p.encode());
      if (!saved) throw StateError('Profile could not be saved');
      if (!mounted) return;
      if (target != null) {
        Navigator.pop(context, target);
      } else {
        setState(() => message = 'Profile saved on this device.');
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => message = 'Could not save the profile. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  void dispose() {
    for (final c in [height, feet, inches, weight, age, manual]) {
      c.dispose();
    }
    super.dispose();
  }

  Widget field(TextEditingController c, String label, {bool integer = false}) =>
      TextField(
        controller: c,
        keyboardType: TextInputType.numberWithOptions(decimal: !integer),
        decoration: InputDecoration(labelText: label),
        onChanged: (_) => setState(() => message = null),
      );

  void go(int next) {
    FocusScope.of(context).unfocus();
    setState(() {
      stage = next;
      message = null;
    });
  }

  bool get measurementsValid {
    final p = profile;
    return p != null &&
        p.heightCm >= 100 &&
        p.heightCm <= 250 &&
        p.weightKg >= 30 &&
        p.weightKg <= 350 &&
        p.age >= 18 &&
        p.age <= 100 &&
        !excluded;
  }

  String goalName(WeightGoal g) => switch (g) {
    WeightGoal.lose => 'Lose weight',
    WeightGoal.maintain => 'Maintain weight',
    WeightGoal.gain => 'Gain weight',
  };

  @override
  Widget build(BuildContext context) {
    final p = palette(widget.t);
    final current = profile;
    final estimate = current == null ? null : GoalEstimate.calculate(current);
    final n = int.tryParse(manual.text.trim());
    final content = <Widget>[];
    void gap() => content.add(const SizedBox(height: 12));
    void heading(String title, String description) {
      content.add(SectionTitle(title, p));
      gap();
      content.add(Text(description, style: TextStyle(color: p.dim)));
      gap();
    }

    void next(String label, VoidCallback? action) {
      gap();
      content.add(FilledButton(onPressed: action, child: Text(label)));
    }

    void option(
      String title,
      String subtitle,
      IconData icon,
      VoidCallback action,
    ) {
      content.add(
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(icon, color: p.accent),
          title: Text(title),
          subtitle: Text(subtitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: action,
        ),
      );
    }

    switch (stage) {
      case 0:
        heading(
          'Choose a goal',
          'Your current daily goal is ${widget.t.goal} kcal.',
        );
        option(
          'Estimate my goal',
          'Get an adult estimate using a few details.',
          Icons.calculate_outlined,
          () => go(1),
        );
        option(
          'Set a manual goal',
          'Enter a daily target you already know.',
          Icons.edit_outlined,
          () => go(6),
        );
        if (widget.t.prefs.getString(_profileKey) != null) {
          gap();
          content.add(
            TextButton(
              onPressed: saving
                  ? null
                  : () async {
                      final ok = await widget.t.prefs.remove(_profileKey);
                      if (!mounted) return;
                      if (ok) {
                        for (final c in [height, feet, inches, weight, age]) {
                          c.clear();
                        }
                        sex = null;
                        activity = ActivityLevel.sedentary;
                        goal = WeightGoal.maintain;
                        excluded = false;
                        pace = 0.25;
                      }
                      setState(
                        () => message = ok
                            ? 'Saved profile removed.'
                            : 'Could not remove the profile.',
                      );
                    },
              child: const Text('Clear saved profile'),
            ),
          );
        }
      case 1:
        heading(
          'What is your goal?',
          'Choose the direction you want to work toward.',
        );
        for (final g in WeightGoal.values) {
          content.add(
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                goal == g
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                color: goal == g ? p.accent : p.dim,
              ),
              title: Text(goalName(g)),
              onTap: () => setState(() => goal = g),
            ),
          );
        }
        next('Continue', () => go(2));
      case 2:
        heading(
          'Your measurements',
          'For adults 18 and older. Details stay on this device.',
        );
        content.add(
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: const Text('Metric'),
                selected: !imperial,
                onSelected: (_) => units(false),
              ),
              ChoiceChip(
                label: const Text('US units'),
                selected: imperial,
                onSelected: (_) => units(true),
              ),
            ],
          ),
        );
        gap();
        if (imperial) {
          content.add(
            Row(
              children: [
                Expanded(child: field(feet, 'Height · ft', integer: true)),
                const SizedBox(width: 8),
                Expanded(child: field(inches, 'Height · in')),
              ],
            ),
          );
        } else {
          content.add(field(height, 'Height · cm'));
        }
        gap();
        content.add(field(weight, imperial ? 'Weight · lb' : 'Weight · kg'));
        gap();
        content.add(field(age, 'Age · years', integer: true));
        gap();
        content.add(
          Text('Sex used in the equation', style: TextStyle(color: p.text)),
        );
        content.add(
          Wrap(
            spacing: 8,
            children: [
              for (final s in EstimateSex.values)
                ChoiceChip(
                  label: Text(s == EstimateSex.female ? 'Female' : 'Male'),
                  selected: sex == s,
                  onSelected: (_) => setState(() => sex = s),
                ),
            ],
          ),
        );
        content.add(
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Pregnant or breastfeeding'),
            value: excluded,
            onChanged: (v) => setState(() => excluded = v ?? false),
          ),
        );
        if (excluded) {
          content.add(
            Text(
              'Ask a qualified clinician for an individual target.',
              style: TextStyle(color: p.dim),
            ),
          );
        }
        next('Continue', measurementsValid ? () => go(3) : null);
      case 3:
        heading(
          'Activity level',
          'Choose the closest description of your usual activity.',
        );
        for (final a in ActivityLevel.values) {
          content.add(
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                activity == a
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                color: activity == a ? p.accent : p.dim,
              ),
              title: Text(a.name[0].toUpperCase() + a.name.substring(1)),
              subtitle: Text(a.description),
              onTap: () => setState(() => activity = a),
            ),
          );
        }
        next('Continue', () => go(goal == WeightGoal.lose ? 4 : 5));
      case 4:
        heading(
          'Weekly weight-loss pace',
          'Choose a planning pace. Weight change includes water and lean mass and may differ from this estimate.',
        );
        for (final value in GoalEstimate.lossPaces) {
          final candidate = current == null
              ? null
              : GoalEstimate.calculate(
                  GoalProfile(
                    heightCm: current.heightCm,
                    weightKg: current.weightKg,
                    age: current.age,
                    sex: current.sex,
                    activity: current.activity,
                    goal: WeightGoal.lose,
                    pregnantOrBreastfeeding: current.pregnantOrBreastfeeding,
                    lossKgPerWeek: value,
                  ),
                );
          content.add(
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                pace == value
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                color: pace == value ? p.accent : p.dim,
              ),
              title: Text('${value.toString()} kg/week'),
              subtitle: candidate?.error == null
                  ? null
                  : const Text('Outside supported estimate limits'),
              onTap: candidate?.error == null
                  ? () => setState(() => pace = value)
                  : null,
            ),
          );
        }
        if (estimate?.error != null) {
          content.add(Text(estimate!.error!, style: TextStyle(color: p.dim)));
        }
        next(
          'Review estimate',
          estimate?.dailyKcal != null ? () => go(5) : null,
        );
        if (estimate?.error != null) {
          content.add(
            TextButton(onPressed: () => go(1), child: const Text('Edit goal')),
          );
        }
      case 5:
        heading(
          'Review your goal',
          'Estimates are starting points. Adjust based on your needs and progress.',
        );
        content.add(
          Panel(
            p,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  estimate?.dailyKcal == null
                      ? 'Estimate unavailable'
                      : '${estimate!.dailyKcal} kcal / day',
                  style: TextStyle(
                    color: p.text,
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  estimate?.error ??
                      'Estimated maintenance: ${estimate?.maintenanceKcal?.round() ?? 0} kcal/day.',
                  style: TextStyle(color: p.dim),
                ),
                if (goal == WeightGoal.lose) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Selected pace: $pace kg/week. Initial reduction about ${GoalEstimate.initialDeficit(pace).round()} kcal/day.',
                    style: TextStyle(color: p.dim),
                  ),
                ],
              ],
            ),
          ),
        );
        gap();
        content.add(
          Text(
            'Mifflin–St Jeor estimates resting energy with an activity multiplier. The initial pace uses a static 7,700 kcal/kg approximation. Actual weight and energy needs change over time. Loss estimates require BMI of at least 25 and use conservative intake and deficit limits.',
            style: TextStyle(color: p.dim, fontSize: 13),
          ),
        );
        content.add(
          Text(
            'Sources: Mifflin et al. (1990), PMID 2305711. NIDDK Body Weight Planner, niddk.nih.gov/bwp.',
            style: TextStyle(color: p.dim, fontSize: 12),
          ),
        );
        gap();
        content.add(
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                onPressed: () => go(1),
                child: const Text('Edit goal'),
              ),
              TextButton(
                onPressed: () => go(2),
                child: const Text('Edit measurements'),
              ),
              TextButton(
                onPressed: () => go(3),
                child: const Text('Edit activity'),
              ),
              if (goal == WeightGoal.lose)
                TextButton(
                  onPressed: () => go(4),
                  child: const Text('Edit pace'),
                ),
            ],
          ),
        );
        next(
          'Apply goal',
          estimate?.dailyKcal != null && !saving
              ? () => saveProfile(target: estimate!.dailyKcal)
              : null,
        );
      case 6:
        heading('Manual goal', 'Enter a daily calorie target.');
        content.add(field(manual, 'Daily goal · kcal', integer: true));
        next(
          'Apply manual goal',
          n != null && n > 0 && n <= 100000
              ? () => Navigator.pop(context, n)
              : null,
        );
    }
    if (message != null) {
      content.add(Text(message!, style: TextStyle(color: p.dim)));
    }
    return PopScope<int>(
      canPop: stage == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && stage != 0) {
          go(switch (stage) {
            1 || 6 => 0,
            2 => 1,
            3 => 2,
            4 => 3,
            _ => goal == WeightGoal.lose ? 4 : 3,
          });
        }
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Daily calorie goal')),
        body: ListView(padding: const EdgeInsets.all(22), children: content),
      ),
    );
  }
}
