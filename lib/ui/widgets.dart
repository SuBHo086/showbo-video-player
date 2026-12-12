import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import 'tokens.dart';

/// A frosted panel over the picture; opacity, blur and corners follow the user's settings.
class Glass extends StatelessWidget {
  const Glass({super.key, required this.child, this.padding = const EdgeInsets.all(Tokens.gap / 2), this.circle = false});
  final Widget child;
  final EdgeInsets padding;
  final bool circle;
  @override
  Widget build(BuildContext context) {
    final st = ShowBoStyle.of(context);
    final shape = circle ? const StadiumBorder() : RoundedRectangleBorder(borderRadius: BorderRadius.circular(st.radius));
    Widget box = DecoratedBox(
      decoration: ShapeDecoration(color: st.glass, shape: shape),
      child: Padding(padding: padding, child: child),
    );
    if (st.blur) {
      final blur = ImageFilter.blur(sigmaX: 14, sigmaY: 14);
      // Inside a BackdropGroup (the player) all panels share one read of the picture behind them.
      box = BackdropGroup.of(context) == null ? BackdropFilter(filter: blur, child: box) : BackdropFilter.grouped(filter: blur, child: box);
    }
    return ClipPath(
      clipper: ShapeBorderClipper(shape: shape),
      child: box,
    );
  }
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
            Text(text.toUpperCase(), style: style),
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
      leading: Icon(selected ? Icons.radio_button_checked : Icons.radio_button_unchecked),
      title: Text(label),
      subtitle: detail == null ? null : Text(detail!),
      onTap: onTap,
    ),
  );
}

/// A labelled row of segments for a small set of choices.
class ChoiceRow<T> extends StatelessWidget {
  const ChoiceRow({super.key, required this.label, required this.value, required this.options, required this.onChanged, this.detail});
  final String label;
  final String? detail;
  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;
  @override
  Widget build(BuildContext context) => ListTile(
    title: Text(label),
    subtitle: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (detail != null) Text(detail!),
        const SizedBox(height: Tokens.gap),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SegmentedButton<T>(
            showSelectedIcon: false,
            segments: [for (final (v, l) in options) ButtonSegment(value: v, label: Text(l))],
            selected: {value},
            onSelectionChanged: (s) => onChanged(s.first),
          ),
        ),
      ],
    ),
  );
}

/// A labelled slider with its value and a reset.
class SliderRow extends StatelessWidget {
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
  });
  final String label;
  final double value, min, max;
  final double? fallback;
  final int? divisions;
  final ValueChanged<double> onChanged;
  final String Function(double) format;
  @override
  Widget build(BuildContext context) => ListTile(
    title: Row(
      children: [
        Expanded(child: Text(label)),
        Text(format(value), style: TextStyle(color: Theme.of(context).colorScheme.primary)),
        if (fallback != null && value != fallback)
          IconButton(tooltip: 'Reset $label', icon: const Icon(Icons.restart_alt_rounded, size: 20), onPressed: () => onChanged(fallback!)),
      ],
    ),
    subtitle: Slider(value: value.clamp(min, max), min: min, max: max, divisions: divisions, label: format(value), onChanged: onChanged),
  );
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
        label: label ?? '#${_toHex(c)}',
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
          decoration: const InputDecoration(hintText: 'Name'),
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
    return Semantics(label: widget.text, excludeSemantics: true, child: body);
  }
}
