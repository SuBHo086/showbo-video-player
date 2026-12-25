import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart' hide Text;

import '../store/app_store.dart';
import 'tokens.dart';
import 'lang.dart';

/// A [ListenableBuilder] that waits while another page covers it, and catches up when it is seen again. The library under a playing
/// video would otherwise be drawn every few seconds for nobody.
class SeenBuilder extends StatefulWidget {
  const SeenBuilder({super.key, required this.listenable, required this.builder});
  final Listenable listenable;
  final WidgetBuilder builder;
  @override
  State<SeenBuilder> createState() => _SeenBuilderState();
}

class _SeenBuilderState extends State<SeenBuilder> {
  Widget? _last;
  @override
  Widget build(BuildContext context) {
    final seen = TickerMode.of(context); // off for a page under a full one; coming back builds this again
    return ListenableBuilder(listenable: widget.listenable, builder: (context, _) => seen || _last == null ? _last = widget.builder(context) : _last!);
  }
}

/// A frosted panel over the picture; opacity, blur and corners follow the user's settings.
class Glass extends StatelessWidget {
  const Glass({super.key, required this.child, this.padding = const EdgeInsets.all(Tokens.gap / 2), this.circle = false});
  final Widget child;
  final EdgeInsets padding;
  final bool circle;
  @override
  Widget build(BuildContext context) {
    final st = ShowBoStyle.of(context);
    final edge = switch (st.look) {
      PanelLook.frosted => const BorderSide(color: Color(0x55FFFFFF)),
      PanelLook.glass => const BorderSide(color: Color(0x2EFFFFFF)),
      _ => BorderSide.none,
    };
    final shape = circle ? StadiumBorder(side: edge) : RoundedRectangleBorder(borderRadius: BorderRadius.circular(st.radius), side: edge);
    final theme = Theme.of(context);
    Widget inner = Padding(padding: padding, child: child);
    if (st.lightInk) {
      inner = Theme(
        data: theme.copyWith(
          colorScheme: theme.colorScheme.copyWith(onSurface: Colors.white, onSurfaceVariant: const Color(0xCCFFFFFF), primary: Colors.white),
          iconTheme: const IconThemeData(color: Colors.white),
        ),
        child: inner,
      );
    }
    Widget box = DecoratedBox(
      decoration: ShapeDecoration(color: st.glass, shape: shape),
      child: inner,
    );
    if (st.blur) {
      final s = st.look == PanelLook.frosted ? 24.0 : 14.0;
      final blur = ImageFilter.blur(sigmaX: s, sigmaY: s);
      // Inside a BackdropGroup (the player) all panels share one read of the picture behind them.
      box = BackdropGroup.of(context) == null ? BackdropFilter(filter: blur, child: box) : BackdropFilter.grouped(filter: blur, child: box);
    }
    return ClipPath(
      clipper: ShapeBorderClipper(shape: shape),
      child: box,
    );
  }
}

/// The page background of the plum dark style: plum fading to a warm brown with a soft coral glow at the bottom right.
/// Other themes keep their flat colour, so this only passes the page through.
class AppBackdrop extends StatelessWidget {
  const AppBackdrop({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final st = ShowBoStyle.of(context);
    if (!st.paintsPage) return child;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: RepaintBoundary(
            child: st.glow
                ? DecoratedBox(
                    decoration: Tokens.backdropDecoration(st.backdrop, st.angle, st.glowStrength),
                    child: DecoratedBox(decoration: Tokens.backdropGlowDecoration(st.backdrop, st.angle, st.glowStrength)),
                  )
                : ColoredBox(color: st.page),
          ),
        ),
        if (st.doodle != Doodle.off)
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(painter: DoodlePainter(st.doodle, st.ink.withValues(alpha: st.doodleStrength))),
              ),
            ),
          ),
        child,
      ],
    );
  }
}

/// A page: a [Scaffold] on the theme's background (the plum style's gradient, see [AppBackdrop]).
class PageScaffold extends StatelessWidget {
  const PageScaffold({super.key, this.appBar, this.body, this.bottomNavigationBar, this.floatingActionButton, this.extendBody = false});
  final PreferredSizeWidget? appBar;
  final Widget? body, bottomNavigationBar, floatingActionButton;
  final bool extendBody;
  @override
  Widget build(BuildContext context) => AppBackdrop(
    child: Scaffold(appBar: appBar, body: body, bottomNavigationBar: bottomNavigationBar, floatingActionButton: floatingActionButton, extendBody: extendBody),
  );
}

/// Faint hand-drawn style pattern: media icons or simple shapes, tilted and jittered on a fixed grid so it never moves.
class DoodlePainter extends CustomPainter {
  DoodlePainter(this.kind, this.colour);
  final Doodle kind;
  final Color colour;

  static const _icons = [
    Icons.play_arrow_rounded,
    Icons.music_note_rounded,
    Icons.movie_outlined,
    Icons.headphones_rounded,
    Icons.queue_music_rounded,
    Icons.volume_up_rounded,
    Icons.subtitles_outlined,
    Icons.star_rounded,
  ];
  static const _cell = 84.0;

  @override
  void paint(Canvas canvas, Size size) {
    final rnd = math.Random(7);
    final stroke = Paint()
      ..color = colour
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final painters = kind == Doodle.media
        ? [
            for (final i in _icons)
              TextPainter(
                text: TextSpan(
                  text: String.fromCharCode(i.codePoint),
                  style: TextStyle(fontFamily: i.fontFamily, package: i.fontPackage, fontSize: 30, color: colour),
                ),
                textDirection: TextDirection.ltr,
              )..layout(),
          ]
        : const <TextPainter>[];
    for (var y = 0; y * _cell < size.height + _cell; y++) {
      for (var x = 0; x * _cell < size.width + _cell; x++) {
        final pick = rnd.nextInt(8), turn = (rnd.nextDouble() - 0.5) * 0.9, dx = rnd.nextDouble() * 30, dy = rnd.nextDouble() * 30;
        final c = Offset(x * _cell + dx + (y.isOdd ? _cell / 2 : 0), y * _cell + dy);
        canvas
          ..save()
          ..translate(c.dx, c.dy)
          ..rotate(turn);
        if (kind == Doodle.media) {
          final tp = painters[pick];
          tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
        } else {
          _shape(canvas, stroke, pick);
        }
        canvas.restore();
      }
    }
  }

  void _shape(Canvas canvas, Paint p, int pick) {
    switch (pick % 6) {
      case 0:
        canvas.drawCircle(Offset.zero, 9, p);
      case 1:
        canvas
          ..drawLine(const Offset(-9, 0), const Offset(9, 0), p)
          ..drawLine(const Offset(0, -9), const Offset(0, 9), p);
      case 2:
        final w = Path()..moveTo(-16, 0);
        for (var i = 0; i < 4; i++) {
          w.relativeQuadraticBezierTo(4, i.isEven ? -10 : 10, 8, 0);
        }
        canvas.drawPath(w, p);
      case 3:
        canvas.drawPath(
          Path()
            ..moveTo(-9, 8)
            ..lineTo(0, -9)
            ..lineTo(9, 8)
            ..close(),
          p,
        );
      case 4:
        final s = Path();
        for (var i = 0; i < 10; i++) {
          final r = i.isEven ? 11.0 : 4.5, a = -math.pi / 2 + i * math.pi / 5;
          i == 0 ? s.moveTo(r * math.cos(a), r * math.sin(a)) : s.lineTo(r * math.cos(a), r * math.sin(a));
        }
        canvas.drawPath(s..close(), p);
      default:
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: 16, height: 16), const Radius.circular(4)), p);
    }
  }

  @override
  bool shouldRepaint(DoodlePainter old) => old.kind != kind || old.colour != colour;
}

class SectionHeader extends StatelessWidget {
  const SectionHeader(this.text, {super.key, this.icon});
  final String text;
  final IconData? icon;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final style = t.textTheme.labelMedium?.copyWith(color: t.colorScheme.onSurfaceVariant, letterSpacing: 0.8);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Tokens.pad * 2, Tokens.pad * 1.5, Tokens.pad * 2, Tokens.gap),
      child: Semantics(
        header: true,
        child: Row(
          children: [
            if (icon != null) ...[Icon(icon, size: 16, color: style?.color), const SizedBox(width: Tokens.gap)],
            Text(tr(text).toUpperCase(), style: style),
          ],
        ),
      ),
    );
  }
}

/// One choice in a pick-one list.
class RadioRow extends StatelessWidget {
  const RadioRow(this.label, this.selected, this.onTap, {super.key, this.detail});
  final String label;
  final String? detail;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
    inMutuallyExclusiveGroup: true,
    checked: selected,
    child: ListTile(
      selected: selected,
      leading: AnimatedSwitcher(
        duration: ShowBoStyle.of(context).fade,
        transitionBuilder: (child, a) => ScaleTransition(
          scale: a,
          child: FadeTransition(opacity: a, child: child),
        ),
        child: Icon(selected ? Icons.radio_button_checked : Icons.radio_button_unchecked, key: ValueKey(selected)),
      ),
      title: Text(label),
      subtitle: detail == null ? null : Text(detail!),
      onTap: onTap,
    ),
  );
}

/// A labelled row of segments for a small set of choices.
/// Rows below this leave out their own name: the drop-down above them already shows it.
class Unlabelled extends InheritedWidget {
  const Unlabelled({super.key, required super.child});
  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<Unlabelled>() != null;
  @override
  bool updateShouldNotify(Unlabelled oldWidget) => false;
}

class ChoiceRow<T> extends StatelessWidget {
  const ChoiceRow({super.key, required this.label, required this.value, required this.options, required this.onChanged, this.detail});
  final String label;
  final String? detail;
  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;
  @override
  Widget build(BuildContext context) => ListTile(
    title: Unlabelled.of(context) ? null : Text(label),
    subtitle: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (detail != null) Text(detail!),
        const SizedBox(height: Tokens.gap),
        _OptionList(labels: [for (final (_, l) in options) l], chosen: options.indexWhere((o) => o.$1 == value), onTap: (i) => onChanged(options[i].$1)),
      ],
    ),
  );
}

/// Options as full-width rows, all in view. One highlight with its tick glides from the old choice to the new one, stretching
/// on the way. Only the highlight is redrawn while it moves (no layout, no rebuild), and it jumps when motion is reduced.
class _OptionList extends StatefulWidget {
  const _OptionList({required this.labels, required this.chosen, required this.onTap});
  final List<String> labels;
  final int chosen; // -1 for none
  final ValueChanged<int> onTap;
  @override
  State<_OptionList> createState() => _OptionListState();
}

class _OptionListState extends State<_OptionList> with SingleTickerProviderStateMixin {
  late final _move = AnimationController(vsync: this, value: 1);
  @visibleForTesting
  Animation<double> get highlight => _move;
  final _area = GlobalKey();
  List<GlobalKey> _rows = const [];
  Rect? _from; // where the highlight was when it set off, even if that was halfway

  Rect? _rectOf(int i) {
    final area = _area.currentContext?.findRenderObject();
    final row = i < 0 || i >= _rows.length ? null : _rows[i].currentContext?.findRenderObject();
    if (area is! RenderBox || row is! RenderBox || !row.attached || !row.hasSize) return null;
    return row.localToGlobal(Offset.zero, ancestor: area) & row.size;
  }

  /// The edge in front hurries ahead and the one behind catches up: that is the stretch.
  Rect? _now(int chosen) {
    final to = _rectOf(chosen), from = _from;
    if (to == null || from == null || _move.isCompleted) return to;
    final front = Curves.easeOutCubic.transform(_move.value), back = Curves.easeInOutCubic.transform(_move.value);
    final down = to.top > from.top;
    double at(double a, double b, double t) => a + (b - a) * t;
    return Rect.fromLTRB(to.left, at(from.top, to.top, down ? back : front), to.right, at(from.bottom, to.bottom, down ? front : back));
  }

  @override
  void didUpdateWidget(_OptionList old) {
    super.didUpdateWidget(old);
    if (old.chosen == widget.chosen) return;
    _from = _now(old.chosen);
    final time = ShowBoStyle.of(context).fade * 1.6;
    if (time == Duration.zero || _from == null) {
      _move.value = 1;
    } else {
      _move
        ..duration = time
        ..forward(from: 0);
    }
  }

  @override
  void dispose() {
    _move.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, radius = BorderRadius.circular(Tokens.radiusSm + 3);
    if (_rows.length != widget.labels.length) _rows = [for (final _ in widget.labels) GlobalKey()];
    return RepaintBoundary(
      child: CustomPaint(
        key: _area,
        foregroundPainter: _HighlightPainter(this, widget.chosen, cs.primary, cs.onPrimary),
        child: Column(
          children: [
            for (final (i, label) in widget.labels.indexed)
              Semantics(
                button: true,
                selected: i == widget.chosen,
                child: Padding(
                  padding: const EdgeInsets.only(top: Tokens.gap),
                  child: Material(
                    key: _rows[i],
                    color: cs.onSurface.withValues(alpha: .05),
                    borderRadius: radius,
                    child: InkWell(
                      borderRadius: radius,
                      onTap: () => widget.onTap(i),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: Tokens.pad + 2, vertical: Tokens.pad),
                        child: Row(
                          children: [
                            Icon(Icons.circle_outlined, size: _HighlightPainter.tick, color: cs.outline),
                            const SizedBox(width: Tokens.pad),
                            Expanded(
                              child: Text(
                                label,
                                style: TextStyle(color: cs.onSurface, fontWeight: i == widget.chosen ? FontWeight.w700 : FontWeight.w400),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _HighlightPainter extends CustomPainter {
  _HighlightPainter(this.list, this.chosen, this.color, this.onColor) : super(repaint: list._move);
  final _OptionListState list;
  final int chosen;
  final Color color, onColor;
  static const tick = 20.0;

  @override
  void paint(Canvas canvas, Size size) {
    final r = list._now(chosen);
    if (r == null) return;
    final shape = RRect.fromRectAndRadius(r.deflate(.75), const Radius.circular(Tokens.radiusSm + 3));
    canvas
      ..drawRRect(shape, Paint()..color = color.withValues(alpha: .13))
      ..drawRRect(
        shape,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    final c = Offset(r.left + Tokens.pad + 2 + tick / 2, r.center.dy);
    canvas
      ..drawCircle(c, tick / 2 - 1, Paint()..color = color)
      ..drawPath(
        Path()
          ..moveTo(c.dx - 4, c.dy)
          ..lineTo(c.dx - 1.2, c.dy + 3)
          ..lineTo(c.dx + 4.2, c.dy - 3),
        Paint()
          ..color = onColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
  }

  @override
  bool shouldRepaint(_HighlightPainter old) => old.chosen != chosen || old.color != color || old.onColor != onColor;
}

/// A labelled slider with its value and a reset.
class SliderRow extends StatefulWidget {
  const SliderRow({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    required this.format,
    this.divisions,
    this.fallback,
    this.preview,
  });
  final String label;
  final Widget? preview; // shown above the slider
  final double value, min, max;
  final double? fallback;
  final int? divisions;
  final ValueChanged<double> onChanged;
  final String Function(double) format;
  @override
  State<SliderRow> createState() => _SliderRowState();
}

class _SliderRowState extends State<SliderRow> {
  double? _drag; // where the finger is, while it's down: the thumb follows it, the setting takes the nearest step

  double _step(double v) {
    final n = widget.divisions, span = widget.max - widget.min;
    if (n == null) return v;
    return double.parse((widget.min + ((v - widget.min) / span * n).round() * span / n).toStringAsFixed(6));
  }

  @override
  Widget build(BuildContext context) {
    final SliderRow(:label, :value, :min, :max, :fallback, :format, :onChanged) = widget;
    final reset = fallback != null && value != fallback
        ? IconButton(tooltip: tr('Reset $label'), icon: const Icon(Icons.restart_alt_rounded, size: 20), onPressed: () => onChanged(fallback))
        : null;
    final slider = Slider(
      value: (_drag ?? value).clamp(min, max),
      min: min,
      max: max,
      onChanged: (v) {
        setState(() => _drag = v);
        if (_step(v) != widget.value) onChanged(_step(v));
      },
      onChangeEnd: (_) => setState(() => _drag = null),
    );
    if (Unlabelled.of(context)) {
      return ListTile(
        title: Column(
          children: [
            ?widget.preview,
            Row(
              children: [
                Expanded(child: slider),
                ?reset,
              ],
            ),
          ],
        ),
      );
    }
    return ListTile(
      title: Row(
        children: [
          Expanded(child: Text(label)),
          Text(format(value), style: TextStyle(color: Theme.of(context).colorScheme.primary)),
          ?reset,
        ],
      ),
      subtitle: slider,
    );
  }
}

class Note extends StatelessWidget {
  const Note(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: Tokens.pad * 2, vertical: Tokens.gap),
    child: Text(text, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
  );
}

/// Preset swatches plus a free hue / saturation / brightness picker and a hex field.
class ColorChooser extends StatefulWidget {
  const ColorChooser({super.key, required this.value, required this.presets, required this.onChanged});
  final Color value;
  final List<int> presets;
  final ValueChanged<Color> onChanged;
  @override
  State<ColorChooser> createState() => _ColorChooserState();
}

class _ColorChooserState extends State<ColorChooser> {
  bool _custom = false;
  late final _hex = TextEditingController(text: _toHex(widget.value));
  // Kept here, not re-read from the colour: white, grey and black have no hue, so re-reading snapped the slider back to 0.
  late HSVColor _hsv = HSVColor.fromColor(widget.value);

  static String _toHex(Color c) => (c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();

  @override
  void didUpdateWidget(ColorChooser old) {
    super.didUpdateWidget(old);
    final h = _toHex(widget.value);
    if (_hex.text.toUpperCase() != h) _hex.text = h;
    if (_hsv.toColor().toARGB32() != widget.value.toARGB32()) _hsv = HSVColor.fromColor(widget.value); // changed elsewhere
  }

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final hsv = _hsv;
    Widget swatch(Color c, {Widget? child, VoidCallback? onTap, String? label}) {
      final on = c.toARGB32() == widget.value.toARGB32() && child == null;
      return Semantics(
        button: true,
        selected: on,
        label: tr(label ?? '#${_toHex(c)}'),
        child: InkResponse(
          onTap: onTap ?? () => widget.onChanged(c),
          child: AnimatedContainer(
            duration: ShowBoStyle.of(context).fade,
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: c,
              shape: BoxShape.circle,
              border: Border.all(color: on ? cs.onSurface : cs.outline, width: on ? 3 : 1),
            ),
            child: child,
          ),
        ),
      );
    }

    Widget hsvSlider(String label, double v, double max, List<Color> track, HSVColor Function(double) make) => Row(
      children: [
        SizedBox(width: 82, child: Text(label)),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(trackHeight: 12, trackShape: _GradientTrack(track), thumbColor: cs.onSurface),
            child: Slider(
              value: v,
              max: max,
              onChanged: (x) {
                setState(() => _hsv = make(x));
                widget.onChanged(_hsv.toColor());
              },
            ),
          ),
        ),
      ],
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Tokens.pad * 2, vertical: Tokens.gap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: Tokens.pad,
            runSpacing: Tokens.pad,
            children: [
              for (final p in widget.presets) swatch(Color(p)),
              swatch(
                cs.surfaceContainerHighest,
                label: 'Custom colour',
                onTap: () => setState(() => _custom = !_custom),
                child: Icon(_custom ? Icons.expand_less_rounded : Icons.colorize_rounded, color: cs.onSurface),
              ),
            ],
          ),
          if (_custom) ...[
            const SizedBox(height: Tokens.pad),
            hsvSlider('Hue', hsv.hue, 360, [for (var h = 0; h <= 360; h += 60) HSVColor.fromAHSV(1, h.toDouble(), 1, 1).toColor()], (x) {
              // Hue on white, grey or black shows nothing: give it full colour so the slider visibly works.
              var c = hsv.withHue(x);
              if (c.saturation < 0.05) c = c.withSaturation(1);
              if (c.value < 0.05) c = c.withValue(1);
              return c;
            }),
            hsvSlider('Richness', hsv.saturation, 1, [hsv.withSaturation(0).toColor(), hsv.withSaturation(1).toColor()], (x) => hsv.withSaturation(x)),
            hsvSlider('Brightness', hsv.value, 1, [Colors.black, hsv.withValue(1).toColor()], (x) => hsv.withValue(x).withAlpha(1)),
            Row(
              children: [
                const SizedBox(width: 82, child: Text('Hex')),
                SizedBox(
                  width: 140,
                  child: TextField(
                    controller: _hex,
                    maxLength: 6,
                    decoration: const InputDecoration(prefixText: '#', counterText: ''),
                    onSubmitted: (t) {
                      final v = int.tryParse(t.trim(), radix: 16);
                      if (v != null && t.trim().length == 6) widget.onChanged(Color(0xFF000000 | v));
                    },
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _GradientTrack extends RoundedRectSliderTrackShape {
  const _GradientTrack(this.colors);
  final List<Color> colors;
  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) {
    final r = getPreferredRect(parentBox: parentBox, offset: offset, sliderTheme: sliderTheme);
    context.canvas.drawRRect(RRect.fromRectAndRadius(r, Radius.circular(r.height / 2)), Paint()..shader = LinearGradient(colors: colors).createShader(r));
  }
}

/// Asks for a name; null when cancelled or empty.
Future<String?> askName(BuildContext context, String title, {String initial = ''}) {
  final c = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) {
      void done() => Navigator.pop(ctx, c.text.trim().isEmpty ? null : c.text.trim());
      return AlertDialog(
        title: Text(title),
        content: TextField(
          controller: c,
          autofocus: true,
          maxLength: 60,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(hintText: tr('Name')),
          onSubmitted: (_) => done(),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: done, child: const Text('Save')),
        ],
      );
    },
  ).whenComplete(c.dispose);
}

Future<bool> confirm(BuildContext context, String title, String body, String action, {bool danger = false}) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: danger ? FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error) : null,
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

/// Computer or tablet: room for a sidebar, grids and side panels.
bool isWide(BuildContext context) => MediaQuery.sizeOf(context).width >= Tokens.wide;

/// A small card docked at the right edge over the picture (large screens and phones in landscape); the picture stays in view.
Future<T?> showSideCard<T>(BuildContext context, WidgetBuilder builder, {double width = 240}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: Colors.transparent,
    transitionDuration: ShowBoStyle.of(context).fade,
    pageBuilder: (ctx, _, _) => SafeArea(
      child: Align(
        alignment: Alignment.centerRight,
        child: Padding(
          padding: const EdgeInsets.only(right: Tokens.pad, top: Tokens.pad, bottom: Tokens.pad * 6),
          child: Material(
            elevation: 8,
            color: Theme.of(ctx).colorScheme.surfaceContainer,
            borderRadius: BorderRadius.circular(ShowBoStyle.of(ctx).radius),
            clipBehavior: Clip.antiAlias,
            child: SizedBox(width: width, child: builder(ctx)),
          ),
        ),
      ),
    ),
    transitionBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
  );
}

/// Options and lists: a sheet from the bottom on a phone, a panel from the right on a large screen.
Future<T?> showPanel<T>(BuildContext context, WidgetBuilder builder) {
  if (!isWide(context)) {
    return showModalBottomSheet<T>(context: context, isScrollControlled: true, showDragHandle: true, builder: builder);
  }
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: Colors.black26,
    transitionDuration: ShowBoStyle.of(context).fade,
    pageBuilder: (ctx, _, _) => Align(
      alignment: Alignment.centerRight,
      child: Material(
        elevation: 8,
        color: Theme.of(ctx).colorScheme.surfaceContainer,
        child: SizedBox(
          width: Tokens.panel,
          height: double.infinity,
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.only(top: Tokens.pad),
              child: builder(ctx),
            ),
          ),
        ),
      ),
    ),
    transitionBuilder: (_, a, _, child) => SlideTransition(
      position: Tween(begin: const Offset(1, 0), end: Offset.zero).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
      child: child,
    ),
  );
}

/// One line of text that scrolls sideways when it does not fit, instead of being cut off with "…".
/// Pauses at the start of each pass and loops seamlessly. [hoverOnly]: scrolls only while the mouse is over it
/// (for names in grids and lists, where hundreds moving at once would distract). Stays still, with "…", when
/// animations are off in ShowBo or in the system's accessibility settings.
class Marquee extends StatefulWidget {
  const Marquee(this.text, {super.key, this.style, this.hoverOnly = false, this.textAlign = TextAlign.start});
  final String text;
  final TextStyle? style;
  final bool hoverOnly;
  final TextAlign textAlign;
  @override
  State<Marquee> createState() => _MarqueeState();
}

class _MarqueeState extends State<Marquee> with SingleTickerProviderStateMixin {
  static const _gap = 48.0, _speed = 35.0; // px between copies; px per second
  static const _pause = Duration(seconds: 2);
  late final _c = AnimationController(vsync: this);
  bool _hover = false;
  double _run = 0; // distance of one pass: text width + gap

  void _sync(bool moving, double run) {
    if (!moving) {
      if (_c.isAnimating || _c.value != 0) _c.reset();
      return;
    }
    if (_c.isAnimating && run == _run) return;
    _run = run;
    _c.duration = _pause + Duration(milliseconds: (run / _speed * 1000).round());
    _c.repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(context).style.merge(widget.style);
    final still = Text(widget.text, maxLines: 1, overflow: TextOverflow.ellipsis, style: widget.style, textAlign: widget.textAlign);
    final allowed = ShowBoStyle.of(context).animate && !MediaQuery.disableAnimationsOf(context);
    Widget body = LayoutBuilder(
      builder: (context, c) {
        final tp = TextPainter(
          text: TextSpan(text: widget.text, style: style),
          maxLines: 1,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();
        final moving = allowed && c.maxWidth.isFinite && tp.width > c.maxWidth && (!widget.hoverOnly || _hover);
        final run = tp.width + _gap, height = tp.height;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _sync(moving, run);
        });
        tp.dispose();
        if (!moving) return still;
        final text = Text(widget.text, maxLines: 1, softWrap: false, style: widget.style);
        return ClipRect(
          child: SizedBox(
            width: c.maxWidth,
            height: height, // OverflowBox fills its parent: in a Column that height is unbounded
            child: AnimatedBuilder(
              animation: _c,
              builder: (context, child) {
                final d = _c.duration;
                if (d == null) return child!; // first frame: the loop starts right after
                final p = _pause.inMilliseconds / d.inMilliseconds, v = _c.value;
                return Transform.translate(offset: Offset(v < p ? 0 : -(v - p) / (1 - p) * run, 0), child: child);
              },
              child: OverflowBox(
                alignment: Alignment.centerLeft,
                maxWidth: double.infinity,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    text,
                    const SizedBox(width: _gap),
                    text,
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
    if (widget.hoverOnly) {
      body = MouseRegion(onEnter: (_) => setState(() => _hover = true), onExit: (_) => setState(() => _hover = false), child: body);
    }
    return Semantics(label: tr(widget.text), excludeSemantics: true, child: body);
  }
}
