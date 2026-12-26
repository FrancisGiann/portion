import 'package:flutter/material.dart';
import 'package:home_widget/home_widget.dart';

import '../data/online.dart';
import '../data/tracker.dart';
import '../data/models.dart';
import 'common.dart';
import 'palettes.dart';
import 'logging.dart';
import 'widget_studio.dart';
import 'goal_setup.dart';

Future<void> requestWidget(BuildContext context) async {
  try {
    if (await HomeWidget.isRequestPinWidgetSupported() == true) {
      await HomeWidget.requestPinWidget(
        qualifiedAndroidName: 'com.giann.calorie_tracker.TrackerWidget',
      );
      return;
    }
  } catch (_) {
    /* Launchers may not implement pin requests. */
  }
  if (context.mounted) {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add a home widget'),
        content: const Text(
          'Touch and hold an empty area of your home screen, choose Widgets, then select Portion.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }
}

Future<int?> openGoalSetup(BuildContext context, Tracker t) async {
  final value = await Navigator.push<int>(
    context,
    MaterialPageRoute(builder: (_) => GoalSetup(t)),
  );
  if (value == null) return null;
  try {
    await t.setGoal(value);
    return value;
  } catch (_) {
    if (context.mounted) failure(context);
    return null;
  }
}

class Onboarding extends StatefulWidget {
  final Tracker t;
  const Onboarding(this.t, {super.key});
  @override
  State<Onboarding> createState() => _OnboardingState();
}

class _OnboardingState extends State<Onboarding> {
  late final goal = TextEditingController(text: widget.t.goal.toString());
  bool sample = false;
  @override
  void dispose() {
    goal.dispose();
    super.dispose();
  }

  Future<void> next({bool skip = false}) async {
    final t = widget.t;
    if (t.step == 2 && !skip) {
      final value = int.tryParse(goal.text);
      if (value == null || value <= 0 || value > 100000) return;
      if (value != t.goal) await t.setGoal(value);
    }
    if (t.step == 5) {
      await t.finish();
      return;
    }
    await t.setStep(t.step + 1);
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.t, p = palette(t), step = t.step;
    final titles = [
      'Welcome to Portion',
      'Try logging',
      'Your daily goal',
      'Personalize',
      'Home screen widgets',
      'Ready to track',
    ];
    final descriptions = [
      'A simple, private food log that works offline.',
      'Tap a sample serving to see how quick logging works. This demo stays separate from your food log.',
      'Set a daily calorie target. You can change it anytime in Settings.',
      'Choose a look for your dashboard and widgets.',
      'See your progress at a glance with a read-only home screen widget.',
      'Your dashboard is ready. Log your first meal whenever you like.',
    ];
    final progress = step == 1 && sample
        ? 204 / 2000
        : step == 2
        ? 0.65
        : step == 5
        ? 1.0
        : 0.0;
    return PopScope(
      canPop: step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && step > 0) t.setStep(step - 1);
      },
      child: Scaffold(
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 18, 24, 24),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: constraints.maxHeight - 42,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        if (step > 0)
                          IconButton(
                            tooltip: 'Back',
                            onPressed: () => t.setStep(step - 1),
                            icon: const Icon(Icons.arrow_back),
                          ),
                        Expanded(
                          child: Eyebrow('Setup · ${step + 1} of 6', p.dim),
                        ),
                        if (step > 0 && step < 5)
                          TextButton(
                            onPressed: () => next(skip: true),
                            child: const Text('Skip'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        for (var i = 0; i < 6; i++)
                          Expanded(
                            child: Container(
                              height: 4,
                              margin: const EdgeInsets.only(right: 4),
                              decoration: BoxDecoration(
                                color: i <= step ? p.accent : p.line,
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 28),
                    if (step != 3 && step != 4)
                      Center(
                        child: Ring(
                          progress: progress,
                          palette: p,
                          size: 185,
                          reduced: reduced(context, t),
                          child: Icon(
                            step == 0
                                ? Icons.restaurant_outlined
                                : step == 1 && sample
                                ? Icons.check
                                : step == 2
                                ? Icons.flag_outlined
                                : Icons.auto_awesome,
                            size: 48,
                            color: p.accent,
                          ),
                        ),
                      ),
                    const SizedBox(height: 16),
                    Text(
                      titles[step],
                      style: TextStyle(
                        fontSize: 32,
                        letterSpacing: -1.2,
                        fontWeight: FontWeight.w700,
                        color: p.text,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      descriptions[step],
                      style: TextStyle(
                        color: p.dim,
                        fontSize: 16,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 20),
                    if (step == 1)
                      PressScale(
                        reduced: reduced(context, t),
                        onTap: () {
                          setState(() => sample = true);
                          tick();
                        },
                        child: Panel(
                          p,
                          padding: EdgeInsets.zero,
                          child: ListTile(
                            leading: Icon(
                              Icons.rice_bowl_outlined,
                              color: p.accent,
                            ),
                            title: const Text('White rice · 1 cup'),
                            subtitle: Text(
                              sample
                                  ? 'Sample logged · ~204 kcal'
                                  : 'Sample · ~204 kcal',
                            ),
                            trailing: Icon(
                              sample
                                  ? Icons.check_circle
                                  : Icons.add_circle_outline,
                              color: p.accent,
                            ),
                          ),
                        ),
                      ),
                    if (step == 2) ...[
                      TextField(
                        controller: goal,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Daily goal',
                          suffixText: 'kcal',
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () async {
                          final value = await openGoalSetup(context, t);
                          if (mounted && value != null) {
                            setState(() => goal.text = '$value');
                          }
                        },
                        icon: const Icon(Icons.tune),
                        label: const Text('Personalize daily goal'),
                      ),
                    ],
                    if (step == 3) ThemeChoices(t),
                    if (step == 4) ...[
                      WidgetPreview(t),
                      const SizedBox(height: 10),
                      TextButton.icon(
                        onPressed: () => requestWidget(context),
                        icon: const Icon(Icons.add),
                        label: const Text('Add widget'),
                      ),
                    ],
                    if (step == 0) ...[
                      const SizedBox(height: 8),
                      Text(
                        'Your entries stay on this device. Online food search sends only your search terms to USDA and Open Food Facts.',
                        style: TextStyle(
                          fontSize: 13,
                          color: p.dim,
                          height: 1.4,
                        ),
                      ),
                    ],
                    const SizedBox(height: 24),
                    PrimaryButton(
                      p,
                      step == 5 ? 'Open dashboard' : 'Continue',
                      () => next(),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ThemeChoices extends StatelessWidget {
  final Tracker t;
  const ThemeChoices(this.t, {super.key});
  @override
  Widget build(BuildContext context) {
    final p = palette(t);
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        for (final theme in Palette.all)
          SizedBox(
            width: 110,
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () {
                tick();
                t.setTheme(theme.name);
              },
              child: Container(
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: theme.bg,
                  border: Border.all(
                    color: t.theme == theme.name ? p.accent : theme.line,
                    width: t.theme == theme.name ? 2 : 1,
                  ),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 23,
                          height: 23,
                          decoration: BoxDecoration(
                            color: theme.ring,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const Spacer(),
                        if (t.theme == theme.name)
                          Icon(
                            Icons.check_circle,
                            size: 17,
                            color: theme.accent,
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      theme.name,
                      style: TextStyle(
                        color: theme.text,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class SettingsPage extends StatelessWidget {
  final Tracker t;
  const SettingsPage(this.t, {super.key});
  Future<void> keyDialog(BuildContext context) async {
    final online = OnlineFoods(), controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('USDA API key'),
        content: TextField(
          controller: controller,
          obscureText: true,
          decoration: const InputDecoration(
            hintText: 'Leave empty for DEMO_KEY',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result != null) {
      try {
        await online.setKey(result);
      } catch (_) {
        if (context.mounted) failure(context);
      }
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: t,
    builder: (context, _) {
      final p = palette(t);
      return Scaffold(
        appBar: AppBar(title: const Text('Settings')),
        body: ListView(
          padding: const EdgeInsets.all(22),
          children: [
            SectionTitle('Daily tracking', p),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.flag_outlined),
              title: const Text('Daily goal'),
              subtitle: Text('${t.goal} kcal'),
              onTap: () => openGoalSetup(context, t),
            ),
            const SizedBox(height: 18),
            SectionTitle('Appearance', p),
            const SizedBox(height: 12),
            ThemeChoices(t),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Pure-black AMOLED'),
              value: t.amoled,
              onChanged: (v) {
                tick();
                t.setAmoled(v);
              },
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Motion'),
              subtitle: Text(t.motion),
              trailing: DropdownButton<String>(
                value: t.motion,
                items: [
                  for (final v in ['Auto', 'Full', 'Reduced'])
                    DropdownMenuItem(value: v, child: Text(v)),
                ],
                onChanged: (v) {
                  if (v != null) {
                    tick();
                    t.setMotion(v);
                  }
                },
              ),
            ),
            const SizedBox(height: 18),
            SectionTitle('Library and widgets', p),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.layers_outlined),
              title: const Text('Meal combos'),
              subtitle: const Text('Create and manage reusable meals'),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => CombosPage(t)),
              ),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.bookmark_outline),
              title: const Text('Personal servings'),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => ServingsPage(t)),
              ),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.widgets_outlined),
              title: const Text('Widget Studio'),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => WidgetStudio(t)),
              ),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.key_outlined),
              title: const Text('USDA API key'),
              subtitle: const Text('Optional personal key'),
              onTap: () => keyDialog(context),
            ),
            const SizedBox(height: 8),
            Text(
              'Online search sends your query to USDA and Open Food Facts. Food logs stay on this device.',
              style: TextStyle(color: p.dim, fontSize: 13),
            ),
          ],
        ),
      );
    },
  );
}

class CombosPage extends StatelessWidget {
  final Tracker t;
  const CombosPage(this.t, {super.key});
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: t,
    builder: (context, _) => Scaffold(
      appBar: AppBar(title: const Text('Meal combos')),
      floatingActionButton: FloatingActionButton(
        onPressed: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => ComboBuilder(t)),
        ),
        child: const Icon(Icons.add),
      ),
      body: ListView(
        children: [
          for (final c in t.combos)
            ListTile(
              title: Text(c.name),
              subtitle: Text('${c.components.length} foods'),
              trailing: const Icon(Icons.edit_outlined),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => ComboBuilder(t, existing: c)),
              ),
            ),
          if (t.combos.isEmpty)
            const Padding(
              padding: EdgeInsets.all(20),
              child: Text('Create a combo to log several foods in one tap.'),
            ),
        ],
      ),
    ),
  );
}

class ServingsPage extends StatelessWidget {
  final Tracker t;
  const ServingsPage(this.t, {super.key});
  Future<void> edit(BuildContext context, PersonalServing s) async {
    final name = TextEditingController(text: s.name),
        amount = TextEditingController(text: formatQuantity(s.basisQuantity));
    final food = await t.store.food(s.foodId);
    if (food == null || !context.mounted) {
      name.dispose();
      amount.dispose();
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(food.name),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: name,
              decoration: const InputDecoration(labelText: 'Serving name'),
            ),
            TextField(
              controller: amount,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: 'Amount in ${food.basisUnit}',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              final q = double.tryParse(amount.text);
              if (name.text.trim().isNotEmpty &&
                  q != null &&
                  q.isFinite &&
                  q > 0) {
                Navigator.pop(ctx, true);
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (ok == true) {
      final q = double.parse(amount.text);
      await t.store.saveServing(
        PersonalServing(
          s.id,
          name.text.trim(),
          s.foodId,
          q,
          '${formatQuantity(q)} ${food.basisUnit}',
        ),
      );
      await t.refresh();
    }
    name.dispose();
    amount.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: t,
    builder: (context, _) => Scaffold(
      appBar: AppBar(title: const Text('Personal servings')),
      body: ListView(
        children: [
          for (final s in t.servings)
            ListTile(
              title: Text(s.name),
              subtitle: Text(
                '${s.foodId.replaceFirst('ph:', '')} · ${s.portion}',
              ),
              onTap: () => edit(context, s),
              trailing: IconButton(
                tooltip: 'Delete',
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  await t.store.deleteServing(s.id);
                  await t.refresh();
                },
              ),
            ),
          if (t.servings.isEmpty)
            const Padding(
              padding: EdgeInsets.all(20),
              child: Text(
                'Save a personal serving from a food’s portion options.',
              ),
            ),
        ],
      ),
    ),
  );
}
