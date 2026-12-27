import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:home_widget/home_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';
import 'store.dart';

class Tracker extends ChangeNotifier with WidgetsBindingObserver {
  final TrackerStore store;
  final SharedPreferences prefs;
  Tracker(this.store, this.prefs);
  String theme = 'Midnight', motion = 'Auto';
  bool amoled = false;
  bool autoReduced = false;
  String? _milestone;
  int _slowFrames = 0, _sampleFrames = 0;
  bool _observingFrames = false;
  int step = 0, goal = 2000, streak = 0, lifetime = 0;
  bool ready = false;
  String date = localDate(DateTime.now());
  List<LogEntry> entries = [];
  List<PersonalServing> servings = [];
  List<Combo> combos = [];
  List<PendingLog> pending = [];
  List<DayTotal> week = [];
  List<String> trackedDates = [];
  Map<String, List<LogEntry>> recentDays = {};
  final Set<String> _busy = {};
  final Map<String, String> _directAttempts = {};
  Future<void> _publication = Future.value();
  Timer? _midnight;
  int _revision = 0;

  Nutrition get total => Nutrition.sum(entries.map((e) => e.nutrition));
  int get displayed => total.kcal.round();
  int get remaining => goal - displayed;
  bool get over => displayed > goal;
  bool get onboarding => !(prefs.getBool('onboarded') ?? false);

  Future<void> init() async {
    WidgetsBinding.instance.addObserver(this);
    SchedulerBinding.instance.addTimingsCallback(_frameTimings);
    _observingFrames = true;
    theme = prefs.getString('theme') ?? 'Midnight';
    motion = prefs.getString('motion') ?? 'Auto';
    amoled = prefs.getBool('amoled') ?? false;
    step = (prefs.getInt('step') ?? 0).clamp(0, 5);
    await refresh();
    _scheduleMidnight();
  }

  void _frameTimings(List<FrameTiming> timings) {
    if (motion != 'Auto') return;
    final displays = WidgetsBinding.instance.platformDispatcher.views;
    final hz = displays.isEmpty ? 60.0 : displays.first.display.refreshRate;
    final budget = 1000000 / (hz > 0 ? hz : 60);
    for (final frame in timings) {
      _sampleFrames++;
      if (math.max(
            frame.buildDuration.inMicroseconds,
            frame.rasterDuration.inMicroseconds,
          ) >
          budget * 1.25) {
        _slowFrames++;
      }
    }
    if (_sampleFrames < 60) return;
    final reduce = _slowFrames > _sampleFrames * .25;
    if (reduce != autoReduced) {
      autoReduced = reduce;
      notifyListeners();
    }
    _sampleFrames = 0;
    _slowFrames = 0;
  }

  String? takeMilestone() {
    final value = _milestone;
    _milestone = null;
    return value;
  }

  Future<void> _checkMilestone(int oldStreak, int oldLifetime) async {
    for (final item in [
      for (final n in [3, 7, 14, 30])
        if (oldStreak < n && streak >= n) ('streak_$n', '$n day streak'),
      for (final n in [10, 25, 50, 100])
        if (oldLifetime < n && lifetime >= n) ('days_$n', '$n days tracked'),
    ]) {
      if (!(prefs.getBool('celebrated_${item.$1}') ?? false)) {
        _milestone = item.$2;
        await prefs.setBool('celebrated_${item.$1}', true);
      }
    }
  }

  void _scheduleMidnight() {
    _midnight?.cancel();
    final now = DateTime.now();
    final next = DateTime(now.year, now.month, now.day + 1);
    _midnight = Timer(
      next.difference(now) + const Duration(milliseconds: 100),
      () async {
        await refresh();
        _scheduleMidnight();
      },
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(refresh());
      _scheduleMidnight();
    }
  }

  Future<void> refresh() async {
    final revision = ++_revision;
    final now = DateTime.now();
    final today = localDate(now);
    final first = localDate(DateTime(now.year, now.month, now.day - 6));
    final allLogs = await store.logsBetween(first, today);
    final goals = await store.goalsBetween(first, today);
    final dates = await store.trackedDates();
    final saved = await store.servings();
    final meals = await store.combos();
    final drafts = await store.pending();
    final byDay = <String, List<LogEntry>>{};
    for (final log in allLogs) {
      byDay.putIfAbsent(log.date, () => []).add(log);
    }
    final rows = byDay[today] ?? <LogEntry>[];
    final days = <DayTotal>[];
    final history = <String, List<LogEntry>>{};
    var target = 2000;
    final goalIterator = goals.entries.iterator;
    MapEntry<String, int>? nextGoal = goalIterator.moveNext()
        ? goalIterator.current
        : null;
    for (var i = 6; i >= 0; i--) {
      final d = localDate(DateTime(now.year, now.month, now.day - i));
      while (nextGoal != null && nextGoal.key.compareTo(d) <= 0) {
        target = nextGoal.value;
        nextGoal = goalIterator.moveNext() ? goalIterator.current : null;
      }
      final logs = byDay[d] ?? <LogEntry>[];
      history[d] = logs.take(4).toList();
      days.add(
        DayTotal(d, Nutrition.sum(logs.map((e) => e.nutrition)), target),
      );
    }
    if (revision != _revision) return;
    date = today;
    entries = rows;
    goal = target;
    servings = saved;
    combos = meals;
    pending = drafts;
    trackedDates = dates;
    recentDays = history;
    week = days;
    lifetime = dates.length;
    final set = dates.toSet();
    var cursor = DateTime(now.year, now.month, now.day);
    if (!set.contains(localDate(cursor))) {
      cursor = DateTime(cursor.year, cursor.month, cursor.day - 1);
    }
    streak = 0;
    while (set.contains(localDate(cursor))) {
      streak++;
      cursor = DateTime(cursor.year, cursor.month, cursor.day - 1);
    }
    ready = true;
    notifyListeners();
    if (!onboarding) _publish();
  }

  void _publish() {
    final data = <String, dynamic>{
      'version': 1,
      'date': date,
      'theme': theme,
      'amoled': amoled,
      'goal': goal,
      'kcal': total.kcal,
      'protein': total.protein,
      'carbs': total.carbs,
      'fat': total.fat,
      'streak': streak,
      'lifetime': lifetime,
      'trackedDates': trackedDates,
      'days': {
        for (final day in week)
          day.date: {
            'kcal': day.kcal,
            'protein': day.nutrition.protein,
            'carbs': day.nutrition.carbs,
            'fat': day.nutrition.fat,
            'partialProtein': day.nutrition.partialProtein,
            'partialCarbs': day.nutrition.partialCarbs,
            'partialFat': day.nutrition.partialFat,
            'goal': day.goal,
            'recent': (recentDays[day.date] ?? [])
                .map(
                  (e) => {
                    'name': e.name,
                    'kcal': e.nutrition.kcal,
                    'portion': e.portion,
                  },
                )
                .toList(),
          },
      },
      'recent': entries
          .take(4)
          .map(
            (e) => {
              'name': e.name,
              'kcal': e.nutrition.kcal,
              'portion': e.portion,
            },
          )
          .toList(),
    };
    _publication = _publication.then((_) async {
      try {
        const channel = MethodChannel('com.giann.calorie_tracker/widgets');
        final stored = await channel.invokeMethod<int>('revision') ?? 0;
        final revision =
            math.max(stored, prefs.getInt('summaryRevision') ?? 0) + 1;
        data['revision'] = revision;
        // Native publication rejects an older revision. The storage is the
        // HomeWidgetPreferences store used by home_widget.
        await channel.invokeMethod<void>('publish', jsonEncode(data));
        await prefs.setInt('summaryRevision', revision);
        await HomeWidget.updateWidget(
          qualifiedAndroidName: 'com.giann.calorie_tracker.TrackerWidget',
        );
      } catch (_) {
        // Widget publication is best effort. The committed log remains authoritative.
      }
    });
  }

  Future<LogEntry?> logSelection(Selection selection, String id) async {
    final f = selection.food;
    return logValue(
      id,
      '${f.brand.isEmpty ? '' : '${f.brand} · '}${f.name}',
      selection.portion,
      selection.nutrition,
      '${f.source} · ${f.basisQuantity} ${f.basisUnit}',
      cache: [f],
      details: {
        'kind': 'food',
        'food': f.toJson(),
        'basisQuantity': selection.basisQuantity,
      },
    );
  }

  Future<LogEntry?> directLog(
    String key,
    Future<LogEntry?> Function(String) operation,
  ) async {
    final id = _directAttempts.putIfAbsent(key, newId);
    if (!_busy.add('direct:$key')) return null;
    try {
      final entry = await operation(id);
      _directAttempts.remove(key);
      return entry;
    } finally {
      _busy.remove('direct:$key');
    }
  }

  Future<LogEntry?> logValue(
    String id,
    String name,
    String portion,
    Nutrition nutrition,
    String source, {
    List<Food> cache = const [],
    Map<String, dynamic>? details,
  }) async {
    if (!_busy.add(id)) return null;
    try {
      final oldStreak = streak, oldLifetime = lifetime;
      final now = DateTime.now();
      final previous = await store.pendingById(id);
      final entry = LogEntry(
        id: id,
        date: previous?.entry.date ?? localDate(now),
        timestamp: previous?.entry.timestamp ?? now.millisecondsSinceEpoch,
        name: name,
        portion: portion,
        source: source,
        nutrition: nutrition,
        details: details,
      );
      final bool inserted;
      try {
        inserted = await store.save(entry, cache: cache);
      } catch (_) {
        unawaited(_retryRefresh());
        rethrow;
      }
      try {
        await refresh();
        if (inserted) await _checkMilestone(oldStreak, oldLifetime);
      } catch (_) {
        // The transaction has committed. Refreshing must not report a failed save.
        unawaited(_retryRefresh());
      }
      return inserted ? entry : null;
    } finally {
      _busy.remove(id);
    }
  }

  Future<void> _retryRefresh() async {
    await Future<void>.delayed(const Duration(seconds: 1));
    try {
      await refresh();
    } catch (_) {
      /* Resume will refresh again. */
    }
  }

  Future<LogEntry?> retryPending(PendingLog draft) async {
    if (!_busy.add(draft.entry.id)) return null;
    try {
      final inserted = await store.save(draft.entry, cache: draft.cache);
      try {
        await refresh();
      } catch (_) {
        unawaited(_retryRefresh());
      }
      return inserted ? draft.entry : null;
    } finally {
      _busy.remove(draft.entry.id);
    }
  }

  Future<void> discardPending(String id) async {
    await store.discardPending(id);
    await refresh();
  }

  Future<void> undoAdd(String id) async {
    await store.delete(id);
    await refresh();
  }

  Future<void> restore(String id) async {
    await store.restore(id);
    await refresh();
  }

  Future<void> edit(LogEntry entry) async {
    await store.edit(entry);
    await refresh();
  }

  Future<void> setGoal(int value) async {
    await store.setGoal(localDate(DateTime.now()), value);
    await refresh();
  }

  Future<void> setTheme(String value) async {
    theme = value;
    await prefs.setString('theme', value);
    notifyListeners();
    _publish();
  }

  Future<void> setMotion(String value) async {
    motion = value;
    autoReduced = false;
    _sampleFrames = 0;
    _slowFrames = 0;
    await prefs.setString('motion', value);
    notifyListeners();
  }

  Future<void> setAmoled(bool value) async {
    amoled = value;
    await prefs.setBool('amoled', value);
    notifyListeners();
    _publish();
  }

  Future<void> setStep(int value) async {
    step = value;
    await prefs.setInt('step', value);
    notifyListeners();
  }

  Future<void> finish() async {
    await prefs.setBool('onboarded', true);
    notifyListeners();
    _publish();
  }

  @override
  void dispose() {
    _midnight?.cancel();
    if (_observingFrames) {
      SchedulerBinding.instance.removeTimingsCallback(_frameTimings);
    }
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}

class DayTotal {
  final String date;
  final Nutrition nutrition;
  final int goal;
  const DayTotal(this.date, this.nutrition, this.goal);
  double get kcal => nutrition.kcal;
}
