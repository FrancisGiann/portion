import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/models.dart';
import '../data/tracker.dart';
import 'common.dart';
import 'logging.dart';
import 'palettes.dart';
import 'setup.dart';

class TrackerApp extends StatefulWidget {
  final Tracker t;
  const TrackerApp(this.t, {super.key});
  @override
  State<TrackerApp> createState() => _TrackerAppState();
}

class _TrackerAppState extends State<TrackerApp> {
  final navigator = GlobalKey<NavigatorState>();
  static const channel = MethodChannel('com.giann.calorie_tracker/navigation');
  bool pending = false, searchOpen = false;
  @override
  void initState() {
    super.initState();
    widget.t.addListener(_checkPending);
    channel.setMethodCallHandler((call) async {
      if (call.method == 'search') {
        pending = await channel.invokeMethod<bool>('takeSearch') ?? true;
        _checkPending();
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        pending = await channel.invokeMethod<bool>('takeSearch') ?? false;
        _checkPending();
      } on MissingPluginException {
        /* Non-Android test environment. */
      }
    });
  }

  void _checkPending() {
    if (!pending || widget.t.onboarding || searchOpen) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted ||
          !pending ||
          searchOpen ||
          navigator.currentState == null) {
        return;
      }
      pending = false;
      searchOpen = true;
      await navigator.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => SearchPage(widget.t)),
      );
      searchOpen = false;
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    widget.t.removeListener(_checkPending);
    channel.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.t,
    builder: (_, _) {
      final t = widget.t;
      final p = palette(t);
      return MaterialApp(
        navigatorKey: navigator,
        title: 'Portion',
        debugShowCheckedModeBanner: false,
        theme: p.themeData,
        home: t.onboarding ? Onboarding(t) : Dashboard(t),
      );
    },
  );
}

const weekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];
const months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];
String prettyDate(DateTime d) =>
    '${weekdays[d.weekday - 1]}, ${months[d.month - 1]} ${d.day}';

class Dashboard extends StatefulWidget {
  final Tracker t;
  const Dashboard(this.t, {super.key});
  @override
  State<Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<Dashboard> {
  late Future<List<Food>> quick;
  @override
  void initState() {
    super.initState();
    quick = Future.wait(
      ['ph:rice', 'ph:egg', 'ph:chicken-adobo'].map(widget.t.store.food),
    ).then((a) => a.whereType<Food>().toList());
  }

  Future<bool> delete(LogEntry e) async {
    try {
      await widget.t.undoAdd(e.id);
      if (!mounted) return false;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${e.name} removed'),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () async {
              await widget.t.restore(e.id);
              HapticFeedback.mediumImpact();
            },
          ),
        ),
      );
    } catch (_) {
      if (mounted) failure(context);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.t, p = palette(t), n = t.displayed;
    final number = Text(
      kcalText(t.remaining.abs().toDouble()),
      style: TextStyle(
        color: t.over ? const Color(0xffef5350) : p.text,
        fontSize: 60,
        height: 1.03,
        fontWeight: FontWeight.w600,
        letterSpacing: -3,
        fontFeatures: tabular,
      ),
    );
    final center = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        number,
        Text(
          t.over ? 'kcal over' : 'kcal left',
          style: TextStyle(
            color: t.over ? const Color(0xffef5350) : p.dim,
            fontSize: 15,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 9),
        Text(
          '${kcalText(n.toDouble())} / ${kcalText(t.goal.toDouble())} eaten',
          style: TextStyle(color: p.dim, fontSize: 12, fontFeatures: tabular),
        ),
      ],
    );
    final ring = Ring(
      progress: n / t.goal,
      palette: p,
      over: t.over,
      reduced: reduced(context, t),
      child: center,
    );
    return Scaffold(
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(22, 18, 22, 32),
              sliver: SliverList.list(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Today',
                              style: TextStyle(
                                color: p.text,
                                fontSize: 32,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -1.3,
                              ),
                            ),
                            Text(
                              prettyDate(DateTime.now()),
                              style: TextStyle(color: p.dim, fontSize: 14),
                            ),
                          ],
                        ),
                      ),
                      Semantics(
                        label: '${t.streak} day streak',
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: p.card,
                            border: Border.all(color: p.line),
                            borderRadius: BorderRadius.circular(24),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.local_fire_department_outlined,
                                color: p.accent,
                                size: 21,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                '${t.streak}',
                                style: TextStyle(
                                  color: p.text,
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: tabular,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton(
                        tooltip: 'Settings',
                        icon: const Icon(Icons.settings_outlined),
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => SettingsPage(t)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  for (final draft in t.pending)
                    Panel(
                      p,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Unfinished save'),
                          Text('${draft.entry.name} · ${draft.entry.portion}'),
                          Row(
                            children: [
                              TextButton(
                                onPressed: () async {
                                  try {
                                    final entry = await t.retryPending(draft);
                                    if (entry != null && context.mounted) {
                                      savedFeedback(context, t, entry);
                                    }
                                  } catch (_) {
                                    if (context.mounted) failure(context);
                                  }
                                },
                                child: const Text('Retry'),
                              ),
                              TextButton(
                                onPressed: () =>
                                    t.discardPending(draft.entry.id),
                                child: const Text('Discard'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  if (p.style == 1)
                    Panel(
                      p,
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Eyebrow('Calories left', p.dim),
                                const SizedBox(height: 8),
                                number,
                                Text(
                                  '${kcalText(n.toDouble())} / ${kcalText(t.goal.toDouble())} kcal',
                                  style: TextStyle(
                                    color: p.dim,
                                    fontFeatures: tabular,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Ring(
                            progress: n / t.goal,
                            palette: p,
                            size: 125,
                            over: t.over,
                            reduced: reduced(context, t),
                            child: Text(
                              '${(n / t.goal * 100).round()}%',
                              style: TextStyle(
                                color: p.text,
                                fontWeight: FontWeight.w700,
                                fontSize: 23,
                                fontFeatures: tabular,
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                  else ...[
                    if (p.style == 2)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: WeekStrip(t, p),
                      ),
                    Center(child: ring),
                  ],
                  if (t.over)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Semantics(
                        liveRegion: true,
                        child: TweenAnimationBuilder<double>(
                          tween: Tween(begin: 0, end: 1),
                          duration: reduced(context, t)
                              ? Duration.zero
                              : const Duration(milliseconds: 650),
                          builder: (_, value, child) => Transform.scale(
                            scale:
                                1 + .05 * math.sin(value * math.pi * 2).abs(),
                            child: child,
                          ),
                          child: Text(
                            '${kcalText(t.remaining.abs().toDouble())} kcal over your daily goal',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Color(0xffef5350),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(height: 22),
                  MacroPills(t),
                  if (t.total.partialProtein ||
                      t.total.partialCarbs ||
                      t.total.partialFat)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        '* Partial total · some entries lack this nutrient',
                        style: TextStyle(color: p.dim, fontSize: 11),
                      ),
                    ),
                  const SizedBox(height: 28),
                  SectionTitle(
                    'Quick log',
                    p,
                    trailing: TextButton(
                      onPressed: () => openSearch(context, t),
                      child: const Text('Search'),
                    ),
                  ),
                  const SizedBox(height: 4),
                  FutureBuilder<List<Food>>(
                    future: quick,
                    builder: (context, snapshot) {
                      final foods = snapshot.data ?? [];
                      return SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final f in foods)
                              Padding(
                                padding: const EdgeInsets.only(right: 9),
                                child: PressScale(
                                  reduced: reduced(context, t),
                                  onTap: () => showPortions(context, t, f),
                                  child: Panel(
                                    p,
                                    padding: const EdgeInsets.all(13),
                                    child: SizedBox(
                                      width: 105,
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Icon(
                                            f.id == 'ph:rice'
                                                ? Icons.rice_bowl_outlined
                                                : f.id == 'ph:egg'
                                                ? Icons.egg_outlined
                                                : Icons.soup_kitchen_outlined,
                                            color: p.accent,
                                            size: 24,
                                          ),
                                          const SizedBox(height: 9),
                                          Text(
                                            f.id == 'ph:rice'
                                                ? 'Rice'
                                                : f.id == 'ph:egg'
                                                ? 'Egg'
                                                : 'Chicken adobo',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: p.text,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          Text(
                                            f.units.isNotEmpty
                                                ? f.units.first.label
                                                : '1 ${f.basisUnit}',
                                            style: TextStyle(
                                              color: p.dim,
                                              fontSize: 12,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            for (final s in t.servings)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ActionChip(
                                  label: Text(s.name),
                                  onPressed: () async {
                                    final f = await t.store.food(s.foodId);
                                    if (f == null || !context.mounted) return;
                                    try {
                                      final e = await t.directLog(
                                        'serving:${s.id}',
                                        (id) => t.logSelection(
                                          Selection(
                                            f,
                                            s.basisQuantity,
                                            '${s.name} · ${s.portion}',
                                          ),
                                          id,
                                        ),
                                      );
                                      if (e != null && context.mounted) {
                                        savedFeedback(context, t, e);
                                      }
                                    } catch (_) {
                                      if (context.mounted) failure(context);
                                    }
                                  },
                                ),
                              ),
                            for (final c in t.combos)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ActionChip(
                                  label: Text(c.name),
                                  avatar: const Icon(
                                    Icons.layers_outlined,
                                    size: 18,
                                  ),
                                  onPressed: () async {
                                    try {
                                      final e = await t.directLog(
                                        'combo:${c.id}',
                                        (id) => logCombo(t, c, id),
                                      );
                                      if (e != null && context.mounted) {
                                        savedFeedback(context, t, e);
                                      }
                                    } catch (_) {
                                      if (context.mounted) failure(context);
                                    }
                                  },
                                ),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 14),
                  PrimaryButton(
                    p,
                    'Log food',
                    () => openSearch(context, t),
                    icon: Icons.add,
                  ),
                  const SizedBox(height: 32),
                  SectionTitle('Today’s meals', p),
                  const SizedBox(height: 10),
                  if (t.entries.isEmpty)
                    Panel(
                      p,
                      child: Text(
                        'No meals logged yet. Your entries will appear here.',
                        style: TextStyle(color: p.dim),
                      ),
                    )
                  else
                    Panel(
                      p,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 5,
                      ),
                      child: Column(
                        children: [
                          for (final e in t.entries)
                            Dismissible(
                              key: ValueKey(e.id),
                              direction: DismissDirection.endToStart,
                              background: Container(
                                alignment: Alignment.centerRight,
                                padding: const EdgeInsets.all(12),
                                color: const Color(0xffb3261e),
                                child: const Icon(
                                  Icons.delete_outline,
                                  color: Colors.white,
                                ),
                              ),
                              confirmDismiss: (_) => delete(e),
                              child: ListTile(
                                contentPadding: EdgeInsets.zero,
                                title: Text(
                                  e.name,
                                  style: TextStyle(
                                    color: p.text,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                subtitle: Text(
                                  '${e.portion} · ~${kcalText(e.nutrition.kcal)} kcal',
                                  style: TextStyle(color: p.dim),
                                ),
                                trailing: PopupMenuButton<String>(
                                  tooltip: 'Entry options',
                                  onSelected: (v) {
                                    if (v == 'edit') {
                                      editEntry(context, t, e);
                                    } else if (v == 'delete') {
                                      delete(e);
                                    }
                                  },
                                  itemBuilder: (_) => const [
                                    PopupMenuItem(
                                      value: 'edit',
                                      child: Text('Edit'),
                                    ),
                                    PopupMenuItem(
                                      value: 'delete',
                                      child: Text('Delete'),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 28),
                  SectionTitle('Last 7 days', p),
                  const SizedBox(height: 10),
                  Panel(p, child: WeekChart(t, p)),
                  const SizedBox(height: 14),
                  Text(
                    '${t.lifetime} days tracked · ${t.streak} day streak',
                    style: TextStyle(color: p.dim, fontFeatures: tabular),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class WeekStrip extends StatelessWidget {
  final Tracker t;
  final Palette p;
  const WeekStrip(this.t, this.p, {super.key});
  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.spaceAround,
    children: [
      for (final d in t.week)
        Builder(
          builder: (_) {
            final date = DateTime.parse(d.date), today = d.date == t.date;
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
              decoration: BoxDecoration(
                color: today ? p.button : Colors.transparent,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(
                children: [
                  Text(
                    weekdays[date.weekday - 1].substring(0, 1),
                    style: TextStyle(
                      color: today ? p.onButton : p.dim,
                      fontSize: 11,
                    ),
                  ),
                  Text(
                    '${date.day}',
                    style: TextStyle(
                      color: today ? p.onButton : p.text,
                      fontFeatures: tabular,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
    ],
  );
}

class WeekChart extends StatelessWidget {
  final Tracker t;
  final Palette p;
  const WeekChart(this.t, this.p, {super.key});
  @override
  Widget build(BuildContext context) {
    final maxValue = t.week.fold<double>(
      1,
      (a, d) => math.max(a, math.max(d.kcal, d.goal.toDouble())),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Eyebrow('Calories by day', p.dim),
        const SizedBox(height: 16),
        SizedBox(
          height: 130,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final d in t.week)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Expanded(
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: FractionallySizedBox(
                              heightFactor: math.max(.015, d.kcal / maxValue),
                              widthFactor: 1,
                              child: Container(
                                decoration: BoxDecoration(
                                  color: d.date == t.date
                                      ? p.accent
                                      : p.ring.withValues(alpha: .55),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          weekdays[DateTime.parse(d.date).weekday - 1]
                              .substring(0, 3),
                          style: TextStyle(color: p.dim, fontSize: 10),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        Text(
          'Goal ${kcalText(t.goal.toDouble())} kcal',
          style: TextStyle(color: p.dim, fontSize: 12, fontFeatures: tabular),
        ),
      ],
    );
  }
}
