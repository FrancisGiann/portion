import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

class Palette {
  final String name;
  final Color bg, card, line, text, dim, accent, ring, button;
  final int style;
  const Palette(
    this.name,
    this.bg,
    this.card,
    this.line,
    this.text,
    this.dim,
    this.accent,
    this.ring,
    this.button,
    this.style,
  );
  static const all = [
    Palette(
      'Midnight',
      Color(0xff121316),
      Color(0xff1b1d22),
      Color(0xff303238),
      Color(0xfff4f4f3),
      Color(0xffa6aab0),
      Color(0xff87e3b8),
      Color(0xff87e3b8),
      Color(0xff87e3b8),
      0,
    ),
    Palette(
      'Tide',
      Color(0xff11161e),
      Color(0xff1d2531),
      Color(0xff323f50),
      Color(0xffeef4ff),
      Color(0xffadbbce),
      Color(0xffa7cdff),
      Color(0xff8ebdff),
      Color(0xffa7cdff),
      1,
    ),
    Palette(
      'Tempo',
      Color(0xff171917),
      Color(0xff272b27),
      Color(0xff3d423c),
      Color(0xfffafaf9),
      Color(0xffbbc1b6),
      Color(0xffe0ec98),
      Color(0xffe0ec98),
      Color(0xffe0ec98),
      2,
    ),
    Palette(
      'Baby Blue',
      Color(0xffe3f2ff),
      Color(0xffcde6ff),
      Color(0xffbcd8f1),
      Color(0xff142e49),
      Color(0xff435f78),
      Color(0xff225c91),
      Color(0xff579fdd),
      Color(0xff9dd3ff),
      3,
    ),
    Palette(
      'Sage',
      Color(0xffe9f6e9),
      Color(0xffcde9d5),
      Color(0xffc4dfcd),
      Color(0xff173a2c),
      Color(0xff486658),
      Color(0xff256345),
      Color(0xff46966f),
      Color(0xffa5debb),
      3,
    ),
    Palette(
      'Blush',
      Color(0xfffff0f3),
      Color(0xfff8dbe4),
      Color(0xfff1ced9),
      Color(0xff472133),
      Color(0xff775265),
      Color(0xff943d61),
      Color(0xffcf6d90),
      Color(0xffffb9ce),
      3,
    ),
  ];
  static Palette resolve(String name, bool amoled) {
    final p = all.firstWhere((p) => p.name == name, orElse: () => all.first);
    if (!amoled) return p;
    return Palette(
      p.name,
      Colors.black,
      const Color(0xff0e0e10),
      const Color(0xff303034),
      const Color(0xfff4f4f3),
      const Color(0xffa6aab0),
      p.accent,
      p.ring,
      p.button,
      p.style,
    );
  }

  bool get light =>
      ThemeData.estimateBrightnessForColor(bg) == Brightness.light;
  Color get onButton => const Color(0xff10251b);
  ThemeData get themeData => ThemeData(
    useMaterial3: true,
    brightness: light ? Brightness.light : Brightness.dark,
    scaffoldBackgroundColor: bg,
    cardColor: card,
    colorScheme: ColorScheme.fromSeed(
      seedColor: accent,
      brightness: light ? Brightness.light : Brightness.dark,
      surface: bg,
      primary: accent,
    ),
    textTheme: ThemeData(brightness: light ? Brightness.light : Brightness.dark)
        .textTheme
        .apply(bodyColor: text, displayColor: text),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: card,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: line),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: card,
      contentTextStyle: TextStyle(color: text),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: accent,
      selectionColor: accent.withValues(alpha: .3),
    ),
  );
}

const tabular = [ui.FontFeature.tabularFigures()];

class Ring extends StatelessWidget {
  final double progress;
  final Palette palette;
  final Widget child;
  final double size;
  final bool over, reduced;
  const Ring({
    super.key,
    required this.progress,
    required this.palette,
    required this.child,
    this.size = 242,
    this.over = false,
    this.reduced = false,
  });
  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: progress.clamp(0.0, 1.0)),
      duration: reduced ? Duration.zero : const Duration(milliseconds: 340),
      curve: Curves.easeOutCubic,
      builder: (context, value, _) => SizedBox.square(
        dimension: size,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: CustomPaint(painter: _RingPainter(value, palette, over)),
            ),
            Padding(
              padding: EdgeInsets.all(size * .12),
              child: FittedBox(fit: BoxFit.scaleDown, child: child),
            ),
          ],
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double progress;
  final Palette p;
  final bool over;
  _RingPainter(this.progress, this.p, this.over);
  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final width = size.width;
    final radius = width * .455;
    final rect = Rect.fromCircle(center: center, radius: radius);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = width * .035
      ..color = p.line;
    final warmth = ((progress - .8) / .2).clamp(0.0, 1.0);
    final active = over
        ? const Color(0xffef5350)
        : p.style == 0
        ? Color.lerp(p.ring, const Color(0xffffb74d), warmth)!
        : p.ring;
    if (p.style == 2) {
      for (var i = 0; i < 60; i++) {
        paint
          ..strokeWidth = width * .012
          ..strokeCap = StrokeCap.butt
          ..color = (i / 60 < progress ? active : p.line);
        final a = i * math.pi / 30 - math.pi / 2;
        canvas.drawLine(
          center + Offset(math.cos(a), math.sin(a)) * radius,
          center + Offset(math.cos(a), math.sin(a)) * (radius - width * .065),
          paint,
        );
      }
      return;
    }
    final start = p.style == 3 ? math.pi * 0.75 : -math.pi / 2;
    final sweep = p.style == 3 ? math.pi * 1.5 : math.pi * 2;
    canvas.drawArc(rect, start, sweep, false, paint);
    if (progress > 0) {
      paint.color = active;
      canvas.drawArc(rect, start, sweep * progress, false, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) =>
      old.progress != progress || old.p != p || old.over != over;
}
