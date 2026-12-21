import 'package:flutter/material.dart';

import '../store/app_store.dart';
import 'tokens.dart';

/// A setting chosen by picture: one small sketch of the result per option, tap to pick.
class PictureChoice<T> extends StatelessWidget {
  const PictureChoice({super.key, required this.label, required this.value, required this.options, required this.onChanged, this.detail});
  final String label;
  final String? detail;
  final T value;
  final List<(T, String, Widget)> options;
  final ValueChanged<T> onChanged;

  static const width = 128.0, height = 76.0;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, tt = Theme.of(context).textTheme;
    return ListTile(
      title: Text(label),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (detail != null) Text(detail!),
          const SizedBox(height: Tokens.gap),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final (v, name, picture) in options)
                  Padding(
                    padding: const EdgeInsets.only(right: Tokens.pad),
                    child: Semantics(
                      button: true,
                      selected: v == value,
                      label: name,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(Tokens.radiusSm),
                        onTap: () => onChanged(v),
                        child: Column(
                          children: [
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 150),
                              width: width,
                              height: height,
                              clipBehavior: Clip.antiAlias,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(Tokens.radiusSm),
                                border: Border.all(color: v == value ? cs.primary : cs.outline.withValues(alpha: 0.3), width: v == value ? 3 : 1),
                              ),
                              child: ExcludeSemantics(child: picture),
                            ),
                            const SizedBox(height: Tokens.gap),
                            Text(
                              name,
                              style: tt.labelMedium?.copyWith(
                                color: v == value ? cs.primary : cs.onSurfaceVariant,
                                fontWeight: v == value ? FontWeight.w700 : null,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Sketch of the player: picture, control panel, play buttons and progress bar, laid out as the setting would.
class PlayerSketch extends StatelessWidget {
  const PlayerSketch({super.key, this.layout = BarLayout.floating, this.top = false, this.curved = false});
  final BarLayout layout;
  final bool top, curved;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final panelColour = Tokens.cream.withValues(alpha: 0.16);
    Widget line(double w, {double alpha = 0.5}) => Container(
      width: w,
      height: 3,
      color: Tokens.cream.withValues(alpha: alpha),
    );
    final progress = SizedBox(
      height: curved ? 16 : 8,
      child: CustomPaint(
        painter: _Progress(accent, curved: curved),
        size: Size(double.infinity, curved ? 16 : 8),
      ),
    );
    Widget transport({double scale = 1}) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final big in [false, true, false])
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 3),
            width: (big ? 12 : 6) * scale,
            height: (big ? 12 : 6) * scale,
            decoration: BoxDecoration(shape: BoxShape.circle, color: big ? accent : Tokens.cream.withValues(alpha: 0.8)),
          ),
      ],
    );
    final info = Row(
      children: [
        line(28),
        const Spacer(),
        for (var i = 0; i < 3; i++) Padding(padding: const EdgeInsets.only(left: 3), child: line(5, alpha: 0.8)),
      ],
    );
    Widget panel(List<Widget> rows) => Container(
      margin: const EdgeInsets.symmetric(horizontal: 6),
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(color: panelColour, borderRadius: BorderRadius.circular(6)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [for (final r in rows) Padding(padding: const EdgeInsets.symmetric(vertical: 1.5), child: r)],
      ),
    );
    final bar = switch (layout) {
      BarLayout.classic => panel([
        progress,
        Row(children: [line(18), const Spacer(), transport(scale: 0.8), const Spacer(), line(14, alpha: 0.8)]),
      ]),
      BarLayout.stacked => panel([transport(), progress, info]),
      BarLayout.floating => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!top) transport(),
          const SizedBox(height: 3),
          panel([progress, info]),
          if (top) ...[const SizedBox(height: 3), transport()],
        ],
      ),
      BarLayout.centre => panel([progress, info]),
      BarLayout.video => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          progress,
          const SizedBox(height: 3),
          Row(
            children: [
              panel([transport(scale: 0.8)]),
              const Spacer(),
              panel([line(14, alpha: 0.8)]),
            ],
          ),
        ],
      ),
    };
    final topRow = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Row(children: [_dot(), const Spacer(), _dot(), const SizedBox(width: 3), _dot()]),
    );
    return DecoratedBox(
      decoration: const BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF4A3058), Color(0xFF9A6A52), Color(0xFF2E4466)])),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Column(
          children: [
            top ? bar : topRow,
            Expanded(child: layout == BarLayout.centre ? Center(child: transport(scale: 1.4)) : const SizedBox()),
            top ? topRow : bar,
          ],
        ),
      ),
    );
  }

  static Widget _dot() => Container(
    width: 8,
    height: 8,
    decoration: BoxDecoration(shape: BoxShape.circle, color: Tokens.cream.withValues(alpha: 0.3)),
  );
}

class _Progress extends CustomPainter {
  _Progress(this.accent, {required this.curved});
  final Color accent;
  final bool curved;
  @override
  void paint(Canvas canvas, Size size) {
    // Same shape as the player's curved bar: one long arch, ends low, highest in the middle.
    Offset at(double t) {
      if (!curved) return Offset(t * size.width, size.height / 2);
      final p0 = Offset(2, size.height - 2), p1 = Offset(size.width / 2, -size.height * 0.6), p2 = Offset(size.width - 2, size.height - 2);
      final u = 1 - t;
      return p0 * (u * u) + p1 * (2 * u * t) + p2 * (t * t);
    }

    Path path(double to) {
      final p = Path()..moveTo(at(0).dx, at(0).dy);
      for (var t = 0.02; t < to; t += 0.02) {
        p.lineTo(at(t).dx, at(t).dy);
      }
      return p..lineTo(at(to).dx, at(to).dy);
    }

    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(path(1), stroke..color = Tokens.cream.withValues(alpha: 0.35));
    canvas.drawPath(path(0.4), stroke..color = accent);
    canvas.drawCircle(at(0.4), 3.5, Paint()..color = accent);
  }

  @override
  bool shouldRepaint(_Progress old) => old.accent != accent || old.curved != curved;
}

/// Sketch of a screen in given colours: background, a card, and two lines of text.
class ThemeSketch extends StatelessWidget {
  const ThemeSketch({super.key, required this.background, required this.card, required this.text, this.split = false});
  final Color background, card, text;
  final bool split; // System: half light, half dark

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    Widget screen(Color bg, Color c, Color t) => ColoredBox(
      color: bg,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(width: 40, height: 4, color: t),
            const SizedBox(height: 4),
            Container(width: 26, height: 3, color: t.withValues(alpha: 0.6)),
            const Spacer(),
            Container(
              height: 26,
              decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(5)),
              padding: const EdgeInsets.all(6),
              child: Row(
                children: [
                  Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: accent),
                  ),
                  const SizedBox(width: 6),
                  Container(width: 30, height: 3, color: t.withValues(alpha: 0.8)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (!split) return screen(background, card, text);
    return Stack(
      fit: StackFit.expand,
      children: [
        screen(const Color(0xFFF4ECDD), const Color(0xFFFFFAF1), Tokens.plum),
        ClipPath(clipper: _Diagonal(), child: screen(background, card, text)),
      ],
    );
  }
}

class _Diagonal extends CustomClipper<Path> {
  @override
  Path getClip(Size s) => Path()
    ..moveTo(s.width, 0)
    ..lineTo(s.width, s.height)
    ..lineTo(0, s.height)
    ..close();
  @override
  bool shouldReclip(_Diagonal old) => false;
}

/// Sketch of the video grid at a thumbnail size.
class TileSketch extends StatelessWidget {
  const TileSketch(this.size, {super.key});
  final TileSize size;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final across = switch (size) {
      TileSize.small => 5,
      TileSize.medium => 3,
      TileSize.large => 2,
    };
    return ColoredBox(
      color: cs.surface,
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: GridView.count(
          physics: const NeverScrollableScrollPhysics(),
          crossAxisCount: across,
          mainAxisSpacing: 4,
          crossAxisSpacing: 4,
          childAspectRatio: 16 / 10,
          children: [
            for (var i = 0; i < across * 4; i++)
              Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(3),
                  gradient: LinearGradient(colors: [cs.primary.withValues(alpha: 0.55), cs.secondaryContainer]),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The app in a dark style's colours, or the light theme when [style] is null.
Widget themeSketch(DarkStyle? style, {bool split = false}) {
  final (bg, _, high, text, _) = Tokens.colours(style);
  return ThemeSketch(background: bg, card: high, text: text, split: split);
}
