import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:home_widget/home_widget.dart';

import '../data/models.dart';
import '../data/tracker.dart';
import 'common.dart';
import 'palettes.dart';

const _channel = MethodChannel('com.giann.calorie_tracker/widgets');
const widgetLayouts = ['Minimal', 'Nutrition', 'Progress & Streak'];
const widgetStyles = [
  'Midnight',
  'Tide',
  'Tempo',
  'Baby Blue',
  'Sage',
  'Blush',
  'Modern Dark',
  'Pure-Black AMOLED',
  'Retro-Tech Gauge',
];

Palette widgetPalette(Tracker t, String style, bool follow) {
  if (follow) return palette(t);
  if (style == 'Pure-Black AMOLED') return Palette.resolve('Midnight', true);
  if (style == 'Modern Dark') return Palette.all.first;
  if (style == 'Retro-Tech Gauge') {
    return const Palette(
      'Retro-Tech Gauge',
      Color(0xff171b13),
      Color(0xff23291b),
      Color(0xff39452b),
      Color(0xffedf4cd),
      Color(0xffa8b48c),
      Color(0xffd6e991),
      Color(0xffd6e991),
      Color(0xffd6e991),
      2,
    );
  }
  return Palette.resolve(style, false);
}

class WidgetPreview extends StatelessWidget {
  final Tracker t;
  final String layout, style;
  final bool follow;
  const WidgetPreview(
    this.t, {
    super.key,
    this.layout = 'Minimal',
    this.style = 'Midnight',
    this.follow = true,
  });
  @override
  Widget build(BuildContext context) {
    final p = widgetPalette(t, style, follow), over = t.over;
    final accent = over
        ? const Color(0xffef5350)
        : p.style == 0
        ? Color.lerp(
            p.ring,
            const Color(0xffffb74d),
            ((t.displayed / t.goal - .8) / .2).clamp(0.0, 1.0),
          )!
        : p.ring;
    final remaining = kcalText(t.remaining.abs().toDouble());
    final streak = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.local_fire_department_outlined, color: accent, size: 18),
        Text(
          '${t.streak} ${t.streak == 1 ? 'day' : 'days'}',
          style: TextStyle(
            color: accent,
            fontSize: 13,
            fontFeatures: tabular,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
    final bar = ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: LinearProgressIndicator(
        value: (t.displayed / t.goal).clamp(0, 1).toDouble(),
        minHeight: 6,
        backgroundColor: p.line,
        color: accent,
      ),
    );
    return Container(
      constraints: const BoxConstraints(minHeight: 135),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      decoration: BoxDecoration(
        color: p.bg,
        border: Border.all(color: p.line),
        borderRadius: BorderRadius.circular(25),
      ),
      child: layout == 'Nutrition'
          ? Row(
              children: [
                Ring(
                  progress: t.displayed / t.goal,
                  palette: p,
                  size: 100,
                  over: over,
                  reduced: true,
                  child: Text(
                    remaining,
                    style: TextStyle(
                      color: p.text,
                      fontSize: 22,
                      fontFeatures: tabular,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    children: [
                      for (final item in [
                        ('Protein', t.total.protein),
                        ('Carbs', t.total.carbs),
                        ('Fat', t.total.fat),
                      ])
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              item.$1,
                              style: TextStyle(color: p.dim, fontSize: 13),
                            ),
                            Text(
                              item.$2 == null ? '—' : '${item.$2!.round()} g',
                              style: TextStyle(
                                color: p.text,
                                fontFeatures: tabular,
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
            )
          : Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: remaining,
                              style: TextStyle(
                                fontSize: 36,
                                fontWeight: FontWeight.w700,
                                color: over ? accent : p.text,
                                fontFeatures: tabular,
                              ),
                            ),
                            TextSpan(
                              text: over ? ' kcal over' : ' kcal left',
                              style: TextStyle(fontSize: 13, color: p.dim),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (layout == 'Progress & Streak') streak,
                  ],
                ),
                const SizedBox(height: 12),
                bar,
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '${t.displayed} eaten',
                      style: TextStyle(
                        color: p.dim,
                        fontSize: 12,
                        fontFeatures: tabular,
                      ),
                    ),
                    Text(
                      '${t.goal} goal',
                      style: TextStyle(
                        color: p.dim,
                        fontSize: 12,
                        fontFeatures: tabular,
                      ),
                    ),
                  ],
                ),
              ],
            ),
    );
  }
}

class WidgetStudio extends StatefulWidget {
  final Tracker t;
  const WidgetStudio(this.t, {super.key});
  @override
  State<WidgetStudio> createState() => _WidgetStudioState();
}

class _WidgetStudioState extends State<WidgetStudio> {
  List<Map<String, dynamic>> widgets = [];
  Map<String, dynamic> defaults = {};
  Future<void> writes = Future.value();
  int selected = 0;
  bool follow = true;
  String layout = 'Minimal', style = 'Midnight';
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final list = await _channel.invokeListMethod<dynamic>('list') ?? [];
      final saved =
          await _channel.invokeMapMethod<String, dynamic>('defaults') ?? {};
      if (!mounted) return;
      setState(() {
        widgets = list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
        defaults = saved;
        selected = widgets.isEmpty ? 0 : widgets.first['id'] as int;
        read();
      });
    } catch (_) {
      if (mounted) failure(context);
    }
  }

  void read() {
    final item = selected == 0
        ? defaults
        : widgets.where((w) => w['id'] == selected).firstOrNull ?? {};
    follow = item['follow'] as bool? ?? true;
    layout = item['layout'] as String? ?? 'Minimal';
    style = item['style'] as String? ?? 'Midnight';
  }

  void update() {
    final snapshot = <String, dynamic>{
      'id': selected,
      'follow': follow,
      'layout': layout,
      'style': style,
    };
    if (selected == 0) {
      defaults = snapshot;
    } else {
      final index = widgets.indexWhere((w) => w['id'] == selected);
      if (index >= 0) widgets[index] = snapshot;
    }
    // Serialize platform writes so rapid taps cannot apply out of order.
    writes = writes.then((_) async {
      try {
        await _channel.invokeMethod<void>('configure', snapshot);
      } catch (_) {
        if (mounted) failure(context);
      }
    });
  }

  Future<void> add() async {
    try {
      if (await HomeWidget.isRequestPinWidgetSupported() == true) {
        await HomeWidget.requestPinWidget(
          qualifiedAndroidName: 'com.giann.calorie_tracker.TrackerWidget',
        );
        return;
      }
    } catch (_) {
      /* Manual placement remains available. */
    }
    if (mounted) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Add a widget'),
          content: const Text(
            'Touch and hold your home screen, choose Widgets, and select Portion.',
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

  @override
  Widget build(BuildContext context) {
    final p = palette(widget.t);
    return Scaffold(
      appBar: AppBar(title: const Text('Widget Studio')),
      body: ListView(
        padding: const EdgeInsets.all(22),
        children: [
          Eyebrow('Configure', p.dim),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                label: const Text('New widgets'),
                selected: selected == 0,
                onSelected: (_) => setState(() {
                  selected = 0;
                  read();
                }),
              ),
              for (final w in widgets)
                ChoiceChip(
                  label: Text('Widget ${w['id']}'),
                  selected: selected == w['id'],
                  onSelected: (_) => setState(() {
                    selected = w['id'] as int;
                    read();
                  }),
                ),
            ],
          ),
          const SizedBox(height: 20),
          Eyebrow('Live preview', p.dim),
          const SizedBox(height: 12),
          WidgetPreview(widget.t, layout: layout, style: style, follow: follow),
          const SizedBox(height: 12),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Follow app theme'),
            value: follow,
            onChanged: (v) {
              setState(() => follow = v);
              update();
            },
          ),
          ...[
            Eyebrow('Fixed palette', p.dim),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final s in widgetStyles)
                  ChoiceChip(
                    avatar: CircleAvatar(
                      backgroundColor: widgetPalette(widget.t, s, false).ring,
                    ),
                    label: Text(s),
                    selected: style == s,
                    onSelected: (_) {
                      setState(() {
                        style = s;
                        follow = false;
                      });
                      update();
                    },
                  ),
              ],
            ),
            const SizedBox(height: 16),
          ],
          Eyebrow('Layout', p.dim),
          const SizedBox(height: 8),
          for (final s in widgetLayouts)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Semantics(
                selected: layout == s,
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () {
                    setState(() => layout = s);
                    update();
                  },
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: p.card,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: layout == s ? p.accent : p.line,
                        width: layout == s ? 2 : 1,
                      ),
                    ),
                    child: Row(
                      children: [
                        _LayoutThumbnail(p, s),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                s,
                                style: TextStyle(
                                  color: p.text,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                s == 'Minimal'
                                    ? 'Calories and progress bar'
                                    : s == 'Nutrition'
                                    ? 'Calorie ring and daily macros'
                                    : 'Progress bar and daily streak',
                                style: TextStyle(color: p.dim, fontSize: 13),
                              ),
                            ],
                          ),
                        ),
                        Icon(
                          layout == s
                              ? Icons.check_circle
                              : Icons.radio_button_unchecked,
                          color: p.accent,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          const SizedBox(height: 12),
          Text(
            'Widgets resize automatically. Larger sizes show the full layout and recent meals.',
            style: TextStyle(color: p.dim, fontSize: 13),
          ),
          const SizedBox(height: 20),
          PrimaryButton(p, 'Add widget', add, icon: Icons.add),
          if (widgets.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                'Add a widget to save its individual settings.',
                style: TextStyle(color: p.dim, fontSize: 13),
              ),
            ),
        ],
      ),
    );
  }
}

class _LayoutThumbnail extends StatelessWidget {
  final Palette p;
  final String layout;
  const _LayoutThumbnail(this.p, this.layout);

  @override
  Widget build(BuildContext context) {
    Widget line(double width, Color color) => Container(
      width: width,
      height: 4,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(4),
      ),
    );
    return Container(
      width: 70,
      height: 46,
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: p.bg,
        border: Border.all(color: p.line),
        borderRadius: BorderRadius.circular(8),
      ),
      child: layout == 'Nutrition'
          ? Row(
              children: [
                Container(
                  width: 25,
                  height: 25,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: p.ring, width: 3),
                  ),
                ),
                const SizedBox(width: 5),
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    line(18, p.dim),
                    const SizedBox(height: 3),
                    line(14, p.dim),
                    const SizedBox(height: 3),
                    line(17, p.dim),
                  ],
                ),
              ],
            )
          : Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    line(26, p.text),
                    if (layout == 'Progress & Streak')
                      Icon(
                        Icons.local_fire_department,
                        size: 11,
                        color: p.ring,
                      ),
                  ],
                ),
                line(55, p.ring),
                line(35, p.dim),
              ],
            ),
    );
  }
}
