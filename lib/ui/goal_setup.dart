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

  @override
  Widget build(BuildContext context) {
    final p = palette(widget.t);
    final current = profile;
    final estimate = current == null ? null : GoalEstimate.calculate(current);
    final n = int.tryParse(manual.text.trim());
    return Scaffold(
      appBar: AppBar(title: const Text('Daily calorie goal')),
      body: ListView(
        padding: const EdgeInsets.all(22),
        children: [
          SectionTitle('Set a manual goal', p),
          const SizedBox(height: 12),
          field(manual, 'Daily goal · kcal', integer: true),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: n != null && n > 0 && n <= 100000
                ? () => Navigator.pop(context, n)
                : null,
            child: const Text('Use manual goal'),
          ),
          const SizedBox(height: 24),
          SectionTitle('Personalized estimate', p),
          const SizedBox(height: 8),
          Text(
            'Optional adult estimate. Your measurements stay on this device.',
            style: TextStyle(color: p.dim),
          ),
          const SizedBox(height: 12),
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
          const SizedBox(height: 12),
          if (imperial)
            Row(
              children: [
                Expanded(child: field(feet, 'Height · ft')),
                const SizedBox(width: 8),
                Expanded(child: field(inches, 'Height · in')),
              ],
            )
          else
            field(height, 'Height · cm'),
          const SizedBox(height: 8),
          field(weight, imperial ? 'Weight · lb' : 'Weight · kg'),
          const SizedBox(height: 8),
          field(age, 'Age · years', integer: true),
          const SizedBox(height: 16),
          Text(
            'Sex used in the equation',
            style: TextStyle(color: p.text, fontWeight: FontWeight.w600),
          ),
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
          const SizedBox(height: 16),
          Text(
            'Activity level',
            style: TextStyle(color: p.text, fontWeight: FontWeight.w600),
          ),
          for (final a in ActivityLevel.values)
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
              selected: activity == a,
              onTap: () => setState(() => activity = a),
            ),
          const SizedBox(height: 8),
          Text(
            'Weight goal',
            style: TextStyle(color: p.text, fontWeight: FontWeight.w600),
          ),
          Wrap(
            spacing: 8,
            children: [
              for (final g in WeightGoal.values)
                ChoiceChip(
                  label: Text(g.name[0].toUpperCase() + g.name.substring(1)),
                  selected: goal == g,
                  onSelected: (_) => setState(() => goal = g),
                ),
            ],
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Pregnant or breastfeeding'),
            value: excluded,
            onChanged: (v) => setState(() => excluded = v ?? false),
          ),
          const SizedBox(height: 8),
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
                const SizedBox(height: 6),
                Text(
                  estimate?.error ??
                      (estimate?.maintenanceKcal != null
                          ? 'Estimated maintenance: ${estimate!.maintenanceKcal!.round()} kcal/day.'
                          : 'Enter your measurements and select sex to see an estimate.'),
                  style: TextStyle(color: p.dim),
                ),
                const SizedBox(height: 8),
                Text(
                  'Mifflin–St Jeor estimates resting energy. Activity multipliers are 1.2, 1.375, 1.55 and 1.725. Lose and gain use a 250 kcal adjustment, rounded to 50 kcal. Individual needs vary.',
                  style: TextStyle(color: p.dim, fontSize: 13),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: estimate?.dailyKcal != null && !saving
                ? () => saveProfile(target: estimate!.dailyKcal)
                : null,
            child: const Text('Use this goal'),
          ),
          TextButton(
            onPressed: estimate?.dailyKcal != null && !saving
                ? () => saveProfile()
                : null,
            child: const Text('Save profile only'),
          ),
          if (message != null) Text(message!, style: TextStyle(color: p.dim)),
          const SizedBox(height: 8),
          Text(
            'For adults 18 and older. Estimates are unavailable during pregnancy or breastfeeding and for weight loss below BMI 18.5. A clinician can help with individual needs. Sources: Mifflin et al. (1990), PMID 2305711. NIDDK Body Weight Planner, niddk.nih.gov/bwp.',
            style: TextStyle(color: p.dim, fontSize: 12, height: 1.4),
          ),
          TextButton(
            onPressed: saving
                ? null
                : () async {
                    final ok = await widget.t.prefs.remove(_profileKey);
                    if (mounted) {
                      setState(() {
                        message = ok
                            ? 'Saved profile removed.'
                            : 'Could not remove the saved profile.';
                        for (final c in [height, feet, inches, weight, age]) {
                          c.clear();
                        }
                        sex = null;
                        activity = ActivityLevel.sedentary;
                        goal = WeightGoal.maintain;
                        excluded = false;
                      });
                    }
                  },
            child: const Text('Clear saved profile'),
          ),
        ],
      ),
    );
  }
}
