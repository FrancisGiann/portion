import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/tracker.dart';
import 'palettes.dart';

Palette palette(Tracker t) => Palette.resolve(t.theme, t.amoled);
bool reduced(BuildContext context, Tracker t) =>
    t.motion == 'Reduced' ||
    (t.motion == 'Auto' && t.autoReduced) ||
    MediaQuery.disableAnimationsOf(context);
void tick() => HapticFeedback.selectionClick();
void failure(BuildContext context) {
  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(
      content: Text(
        'Could not save. Your selection is still available to retry.',
      ),
    ),
  );
}

class Eyebrow extends StatelessWidget {
  final String text;
  final Color color;
  const Eyebrow(this.text, this.color, {super.key});
  @override
  Widget build(BuildContext context) => Text(
    text.toUpperCase(),
    style: TextStyle(
      color: color,
      fontSize: 11,
      letterSpacing: 1.5,
      fontWeight: FontWeight.w700,
    ),
  );
}

class Panel extends StatelessWidget {
  final Palette p;
  final Widget child;
  final EdgeInsets padding;
  const Panel(
    this.p, {
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
  });
  @override
  Widget build(BuildContext context) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: p.card,
      borderRadius: BorderRadius.circular(24),
      border: Border.all(color: p.line),
    ),
    child: Material(type: MaterialType.transparency, child: child),
  );
}

class PrimaryButton extends StatelessWidget {
  final Palette p;
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  const PrimaryButton(
    this.p,
    this.label,
    this.onPressed, {
    super.key,
    this.icon,
  });
  @override
  Widget build(BuildContext context) {
    final child = Text(
      label,
      style: TextStyle(
        color: p.onButton,
        fontWeight: FontWeight.w700,
        fontSize: 16,
      ),
    );
    return SizedBox(
      width: double.infinity,
      height: 54,
      child: FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: p.button,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(30),
          ),
        ),
        onPressed: onPressed,
        child: icon == null
            ? child
            : Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, color: p.onButton),
                  const SizedBox(width: 8),
                  child,
                ],
              ),
      ),
    );
  }
}

class SectionTitle extends StatelessWidget {
  final String text;
  final Palette p;
  final Widget? trailing;
  const SectionTitle(this.text, this.p, {super.key, this.trailing});
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(
          text,
          style: TextStyle(
            color: p.text,
            fontSize: 22,
            fontWeight: FontWeight.w600,
            letterSpacing: -.7,
          ),
        ),
      ),
      ?trailing,
    ],
  );
}

class MacroPills extends StatelessWidget {
  final Tracker t;
  const MacroPills(this.t, {super.key});
  @override
  Widget build(BuildContext context) {
    final p = palette(t), n = t.total;
    return Row(
      children: [
        for (final item in [
          ('Protein', n.protein, n.partialProtein),
          ('Carbs', n.carbs, n.partialCarbs),
          ('Fat', n.fat, n.partialFat),
        ])
          Expanded(
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 3),
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 7),
              decoration: BoxDecoration(
                color: p.card,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: p.line),
              ),
              child: Column(
                children: [
                  Text(
                    item.$2 == null ? '—' : '${item.$2!.round()} g',
                    style: TextStyle(
                      color: p.text,
                      fontSize: 17,
                      fontFeatures: tabular,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    '${item.$1}${item.$3 && item.$2 != null ? '*' : ''}',
                    style: TextStyle(color: p.dim, fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class PressScale extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final bool reduced;
  const PressScale({
    super.key,
    required this.child,
    required this.onTap,
    this.reduced = false,
  });
  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> {
  bool pressed = false;
  void setPressed(bool value) {
    if (pressed != value) setState(() => pressed = value);
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    enabled: widget.onTap != null,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: widget.onTap == null ? null : (_) => setPressed(true),
      onTapUp: widget.onTap == null ? null : (_) => setPressed(false),
      onTapCancel: () => setPressed(false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: pressed && !widget.reduced ? .97 : 1,
        duration: widget.reduced
            ? Duration.zero
            : Duration(milliseconds: pressed ? 75 : 180),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    ),
  );
}
