import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';

import '../store/app_store.dart';
import 'tokens.dart';
import 'widgets.dart';

/// A setting chosen by picture: a slider of large previews, one in the middle with its neighbours peeking. Swipe (or tap a
/// neighbour) and the one that lands in the middle is chosen.
class PictureChoice<T> extends StatefulWidget {
  const PictureChoice({super.key, required this.label, required this.value, required this.options, required this.onChanged, this.detail});
  final String label;
  final String? detail;
  final T value;
  final List<(T, String, Widget)> options;
  final ValueChanged<T> onChanged;

  static const width = 128.0, height = 76.0; // the size the sketches are drawn at; the slider scales them up

  @override
  State<PictureChoice<T>> createState() => _PictureChoiceState<T>();
}

class _PictureChoiceState<T> extends State<PictureChoice<T>> {
  PageController? _pages; // made once the row's width is known: each page is one preview wide, so neighbours show properly

  PageController _controller(double fraction) {
    final old = _pages;
    if (old != null && (old.viewportFraction - fraction).abs() < .001) return old;
    if (old != null) WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose()); // the old one is still attached this frame
    return _pages = PageController(viewportFraction: fraction, initialPage: _index, keepPage: false);
  }

  int get _index => math.max(0, widget.options.indexWhere((o) => o.$1 == widget.value));

  void _choose(int i) {
    final v = widget.options[i].$1;
    if (v != widget.value) widget.onChanged(v);
  }

  @override
  void didUpdateWidget(PictureChoice<T> old) {
    super.didUpdateWidget(old);
    // The value changed from elsewhere (reset, imported settings): bring it to the middle.
    final pages = _pages;
    if (old.value != widget.value && pages != null && pages.hasClients && !pages.position.isScrollingNotifier.value && pages.page?.round() != _index) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && pages.hasClients) pages.jumpToPage(_index);
      });
    }
  }

  @override
  void dispose() {
    _pages?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, tt = Theme.of(context).textTheme, chosen = _index;
    return ListTile(
      title: Unlabelled.of(context) ? null : Text(widget.label),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.detail != null) Text(widget.detail!),
          const SizedBox(height: Tokens.gap),
          LayoutBuilder(
            builder: (context, box) {
              final w = math.min(box.maxWidth * .56, PictureChoice.width * 2), h = w * PictureChoice.height / PictureChoice.width;
              final pages = _controller(math.min(1, (w + Tokens.pad * 2) / box.maxWidth));
              return SizedBox(
                height: h + 38,
                child: NotificationListener<ScrollEndNotification>(
                  onNotification: (_) {
                    _choose(pages.page!.round());
                    return false;
                  },
                  // The neighbours fade out at the edges instead of being sliced off.
                  child: ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: (r) => const LinearGradient(
                      colors: [Colors.transparent, Colors.black, Colors.black, Colors.transparent],
                      stops: [0, .14, .86, 1],
                    ).createShader(r),
                    child: ScrollConfiguration(
                      behavior: ScrollConfiguration.of(context).copyWith(dragDevices: PointerDeviceKind.values.toSet()), // a mouse can swipe too
                      child: PageView.builder(
                        controller: pages,
                        itemCount: widget.options.length,
                        itemBuilder: (context, i) {
                          final (v, name, picture) = widget.options[i];
                          final on = v == widget.value;
                          return Semantics(
                            button: true,
                            selected: on,
                            label: name,
                            child: AnimatedScale(
                              scale: on ? 1 : .86,
                              duration: const Duration(milliseconds: 220),
                              curve: Curves.easeOut,
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () {
                                  widget.onChanged(v);
                                  pages.animateToPage(i, duration: const Duration(milliseconds: 260), curve: Curves.easeInOutCubic);
                                },
                                child: Column(
                                  children: [
                                    AnimatedContainer(
                                      duration: const Duration(milliseconds: 220),
                                      width: w + 10,
                                      height: h + 10,
                                      padding: EdgeInsets.all(on ? 2 : 3),
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(Tokens.radiusSm + 9),
                                        border: Border.all(color: on ? cs.primary : Colors.transparent, width: on ? 2.5 : 1.5),
                                      ),
                                      child: DecoratedBox(
                                        position: DecorationPosition.foreground,
                                        decoration: BoxDecoration(
                                          borderRadius: BorderRadius.circular(Tokens.radiusSm + 3),
                                          border: Border.all(color: cs.onSurface.withValues(alpha: .14)),
                                        ),
                                        child: ClipRRect(
                                          borderRadius: BorderRadius.circular(Tokens.radiusSm + 3),
                                          child: ExcludeSemantics(
                                            child: FittedBox(
                                              fit: BoxFit.cover,
                                              child: SizedBox(width: PictureChoice.width, height: PictureChoice.height, child: picture),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: Tokens.gap),
                                    ExcludeSemantics(
                                      child: Text(
                                        name,
                                        style: tt.labelLarge?.copyWith(color: on ? cs.primary : cs.onSurfaceVariant, fontWeight: on ? FontWeight.w700 : null),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: Tokens.gap),
          // Where you are in the list.
          ExcludeSemantics(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < widget.options.length; i++)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: i == chosen ? Tokens.dot * 2.6 : Tokens.dot,
                    height: Tokens.dot,
                    decoration: BoxDecoration(
                      color: i == chosen ? cs.primary : cs.onSurface.withValues(alpha: .25),
                      borderRadius: BorderRadius.circular(Tokens.dot),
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
            children: [_dot(), const SizedBox(width: 4), line(18), const Spacer(), _dot(), const SizedBox(width: 4), _dot(), const SizedBox(width: 4), _dot()],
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

/// The library on one of the dark backgrounds: the real gradient and glow, with the header, a card, thumbnails and the nav pill.
class BackdropSketch extends StatelessWidget {
  const BackdropSketch(this.backdrop, {super.key, required this.angle, required this.glow});
  final Backdrop backdrop;
  final double angle, glow;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    Widget box(double w, double h, double alpha, {double r = 3, Color colour = Tokens.cream}) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(
        color: colour.withValues(alpha: alpha),
        borderRadius: BorderRadius.circular(r),
      ),
    );
    final flat = backdrop == Backdrop.flat;
    return DecoratedBox(
      decoration: flat ? BoxDecoration(color: Tokens.colours(DarkStyle.plum).$1) : Tokens.backdropDecoration(backdrop, angle, glow),
      child: DecoratedBox(
        decoration: flat ? const BoxDecoration() : Tokens.backdropGlowDecoration(backdrop, angle, glow),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 5),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [box(34, 4, .9), const Spacer(), box(6, 6, .3)]),
              const SizedBox(height: 5),
              Container(
                height: 23,
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(color: Tokens.cream.withValues(alpha: .09), borderRadius: BorderRadius.circular(5)),
                child: Row(
                  children: [
                    Container(
                      width: 26,
                      decoration: BoxDecoration(color: accent.withValues(alpha: .85), borderRadius: BorderRadius.circular(3)),
                      child: const Icon(Icons.play_arrow_rounded, size: 11, color: Tokens.cream),
                    ),
                    const SizedBox(width: 5),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [box(40, 3, .8), const SizedBox(height: 3), box(26, 2, .4)],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 5),
              Row(
                children: [
                  for (var i = 0; i < 3; i++) ...[if (i > 0) const SizedBox(width: 4), Expanded(child: box(0, 17, .11, r: 4))],
                ],
              ),
              const Spacer(),
              Center(
                child: Container(
                  height: 9,
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  decoration: BoxDecoration(color: Colors.black.withValues(alpha: .35), borderRadius: BorderRadius.circular(9)),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      box(9, 4, 1, colour: accent),
                      for (var i = 0; i < 3; i++) ...[const SizedBox(width: 6), box(4, 4, .45)],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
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
