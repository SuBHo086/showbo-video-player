import 'package:flutter/material.dart' hide Text;

import '../engine/playback_engine.dart';
import '../store/app_store.dart';
import 'format.dart';
import 'tokens.dart';
import 'widgets.dart';
import 'lang.dart';

/// Side rail: every control in one column down the edge, the progress bar upright in the middle of it.
class RailControls extends StatelessWidget {
  const RailControls({
    super.key,
    required this.top,
    required this.essential,
    required this.skips,
    required this.bottom,
    required this.timeline,
    required this.engine,
  });
  final List<Widget> top, essential, bottom; // [top] and [bottom] only where the screen is tall enough
  final List<Widget> skips; // left out on a sideways phone, so the timeline keeps a useful length: double-tap skips there
  final Widget timeline;
  final PlaybackEngine engine;

  static const _button = 48.0;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    return LayoutBuilder(
      builder: (context, box) {
        final tall = box.maxHeight > (top.length + essential.length + skips.length + bottom.length) * _button + 200;
        return Glass(
          padding: const EdgeInsets.symmetric(vertical: Tokens.gap, horizontal: Tokens.gap / 2),
          child: SizedBox(
            width: 64,
            child: Column(
              children: [
                if (tall) ...top,
                essential.first,
                if (box.maxHeight > 480) ...skips,
                ...essential.skip(1),
                const SizedBox(height: Tokens.gap),
                ValueListenableBuilder(
                  valueListenable: engine.position,
                  builder: (_, at, _) => FittedBox(child: Text(formatTime(at), style: style)),
                ),
                Expanded(child: RotatedBox(quarterTurns: 1, child: timeline)),
                FittedBox(child: Text(formatTime(engine.duration), style: style)),
                if (tall) ...[const SizedBox(height: Tokens.gap), ...bottom],
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Free arrangement: each group of controls sits where the user put it. Places are kept as shares of the free space, so they fit any screen.
class FreeControls extends StatefulWidget {
  const FreeControls({super.key, required this.store, required this.groups, required this.arranging, required this.onDone});
  final AppStore store;
  final Map<String, Widget> groups;
  final bool arranging;
  final VoidCallback onDone;

  static Map<String, Alignment> spots(String saved) => {
    for (final part in saved.split(';'))
      if (part.split(RegExp('[:,]')) case [final name, final x, final y] when double.tryParse(x) != null && double.tryParse(y) != null)
        name: Alignment(double.parse(x).clamp(-1.0, 1.0), double.parse(y).clamp(-1.0, 1.0)),
  };

  /// Close to the middle, a third or an edge counts as there, so groups line up without care.
  static double snap(double v) => const [-1.0, -.5, 0.0, .5, 1.0].firstWhere((s) => (v - s).abs() < .05, orElse: () => v);

  @override
  State<FreeControls> createState() => _FreeControlsState();
}

class _FreeControlsState extends State<FreeControls> {
  final _keys = <String, GlobalKey>{};
  (String, Alignment)? _drag;

  static Alignment _standard(String name, Size area) => area.width >= Tokens.roomyBar - Tokens.pad * 2
      ? switch (name) {
          'title' => const Alignment(-1, 1),
          'transport' => Alignment(0, area.height < 500 ? -.2 : 0),
          'timeline' => Alignment(0, area.height < 500 ? .45 : .8),
          _ => const Alignment(1, 1),
        }
      : switch (name) {
          'title' => const Alignment(0, .56),
          'transport' => Alignment.center,
          'timeline' => const Alignment(0, .78),
          _ => const Alignment(0, 1),
        };

  void _save(String name, Alignment at) {
    final all = {...FreeControls.spots(widget.store.get(S.freeSpots)), name: Alignment(FreeControls.snap(at.x), FreeControls.snap(at.y))};
    widget.store.set(S.freeSpots, [for (final e in all.entries) '${e.key}:${e.value.x.toStringAsFixed(3)},${e.value.y.toStringAsFixed(3)}'].join(';'));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, saved = FreeControls.spots(widget.store.get(S.freeSpots));
    return LayoutBuilder(
      builder: (context, box) {
        final area = box.biggest;
        return Stack(
          fit: StackFit.expand,
          children: [
            for (final MapEntry(key: name, value: group) in widget.groups.entries)
              Align(
                key: ValueKey(name),
                alignment: _drag?.$1 == name ? _drag!.$2 : saved[name] ?? _standard(name, area),
                child: GestureDetector(
                  onPanStart: !widget.arranging ? null : (_) => setState(() => _drag = (name, saved[name] ?? _standard(name, area))),
                  onPanUpdate: !widget.arranging
                      ? null
                      : (d) {
                          final size = _keys[name]?.currentContext?.size ?? Size.zero, free = area - size as Offset, at = _drag!.$2;
                          double move(double v, double by, double room) => room <= 1 ? v : (v + by * 2 / room).clamp(-1.0, 1.0);
                          setState(() => _drag = (name, Alignment(move(at.x, d.delta.dx, free.dx), move(at.y, d.delta.dy, free.dy))));
                        },
                  onPanEnd: !widget.arranging
                      ? null
                      : (_) {
                          _save(name, _drag!.$2);
                          setState(() => _drag = null);
                        },
                  child: MouseRegion(
                    cursor: widget.arranging ? SystemMouseCursors.move : MouseCursor.defer,
                    child: Container(
                      key: _keys.putIfAbsent(name, GlobalKey.new),
                      foregroundDecoration: widget.arranging
                          ? BoxDecoration(
                              border: Border.all(color: cs.primary, width: 2),
                              borderRadius: BorderRadius.circular(ShowBoStyle.of(context).radius),
                            )
                          : null,
                      child: AbsorbPointer(absorbing: widget.arranging, child: group),
                    ),
                  ),
                ),
              ),
            if (widget.arranging)
              Align(
                alignment: Alignment.topCenter,
                child: Glass(
                  padding: const EdgeInsets.symmetric(horizontal: Tokens.pad, vertical: Tokens.gap / 2),
                  child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    alignment: WrapAlignment.center,
                    spacing: Tokens.gap,
                    children: [
                      const Text('Drag the controls where you want them'),
                      TextButton(onPressed: () => widget.store.reset([S.freeSpots]), child: const Text('Put them back')),
                      FilledButton(onPressed: widget.onDone, child: const Text('Done')),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Studio, for large screens: the list on the left, the inspector on the right, a wide timeline below; the picture gets the rest.
/// Both side panels can be resized and folded away.
class StudioFrame extends StatefulWidget {
  const StudioFrame({super.key, required this.store, required this.top, required this.list, required this.pages, required this.deck});
  final AppStore store;
  final Widget top, list, deck;
  final List<(String, IconData, Widget)> pages; // the inspector's tabs

  static const topHeight = 64.0, deckHeight = 196.0, minPanel = 200.0, folded = 44.0;
  static double left(AppStore s) => s.get(S.studioLeft) < minPanel ? folded : s.get(S.studioLeft);
  static double right(AppStore s) => s.get(S.studioRight) < minPanel ? folded : s.get(S.studioRight);

  /// The room around the picture.
  static EdgeInsets insets(AppStore s) => EdgeInsets.fromLTRB(left(s), topHeight, right(s), deckHeight);

  @override
  State<StudioFrame> createState() => _StudioFrameState();
}

class _StudioFrameState extends State<StudioFrame> {
  int _tab = 0;
  double? _dragging; // the panel's width while its edge is dragged; saved when let go

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, store = widget.store;
    final line = BorderSide(color: cs.outlineVariant.withValues(alpha: .5));
    Widget fold(NumSetting s, IconData icon, String name) => Column(
      children: [
        IconButton(tooltip: tr('Show $name'), icon: Icon(icon), onPressed: () => store.reset([s])),
      ],
    );
    Widget side(NumSetting s, {required bool left, required IconData icon, required String name, required Widget child}) {
      final open = store.get(s) >= StudioFrame.minPanel;
      return SizedBox(
        width: left ? StudioFrame.left(store) : StudioFrame.right(store),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Material(
              color: cs.surface,
              shape: Border(left: left ? BorderSide.none : line, right: left ? line : BorderSide.none),
              child: open ? child : fold(s, icon, name),
            ),
            if (open)
              Align(
                alignment: left ? Alignment.centerRight : Alignment.centerLeft,
                child: Tooltip(
                  message: tr('Drag to resize'),
                  child: MouseRegion(
                    cursor: SystemMouseCursors.resizeColumn,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onHorizontalDragStart: (_) => _dragging = store.get(s),
                      onHorizontalDragUpdate: (d) {
                        _dragging = _dragging! + (left ? d.delta.dx : -d.delta.dx);
                        // Pulled well under the smallest useful width: fold it away.
                        store.set(s, _dragging! < StudioFrame.minPanel * .6 ? 0.0 : _dragging!.clamp(StudioFrame.minPanel, 480.0));
                      },
                      child: const SizedBox(width: Tokens.gap, height: double.infinity),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    }

    return Column(
      children: [
        SizedBox(
          height: StudioFrame.topHeight,
          child: Material(
            color: cs.surface,
            shape: Border(bottom: line),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Tokens.gap),
              child: Center(child: widget.top),
            ),
          ),
        ),
        Expanded(
          child: Row(
            children: [
              side(S.studioLeft, left: true, icon: Icons.playlist_play_rounded, name: 'the list', child: widget.list),
              const Spacer(), // the picture, drawn underneath
              side(
                S.studioRight,
                left: false,
                icon: Icons.tune_rounded,
                name: 'the inspector',
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        for (final (i, (label, icon, _)) in widget.pages.indexed)
                          IconButton(
                            tooltip: tr(label),
                            isSelected: i == _tab,
                            color: i == _tab ? cs.primary : null,
                            icon: Icon(icon),
                            onPressed: () => setState(() => _tab = i),
                          ),
                      ],
                    ),
                    Expanded(
                      child: KeyedSubtree(key: ValueKey(_tab), child: widget.pages[_tab].$3),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          height: StudioFrame.deckHeight,
          child: Material(
            color: cs.surface,
            shape: Border(top: line),
            child: Padding(padding: const EdgeInsets.all(Tokens.pad), child: widget.deck),
          ),
        ),
      ],
    );
  }
}

/// Studio's tracks under the progress bar: chapters, bookmarks and the A–B loop, each on its own lane.
class StudioLanes extends StatelessWidget {
  const StudioLanes({super.key, required this.engine, required this.marks, required this.pad});
  final PlaybackEngine engine;
  final TimelineMarks marks;
  final double pad; // the progress bar's own margin, so the lanes line up with it

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, style = Theme.of(context).textTheme.labelSmall;
    final total = engine.duration.inMilliseconds;
    if (total <= 0) return const SizedBox();
    return LayoutBuilder(
      builder: (context, box) {
        double x(Duration d) => pad + (box.maxWidth - pad * 2) * (d.inMilliseconds / total).clamp(0.0, 1.0);
        return Stack(
          children: [
            for (final (i, c) in marks.chapters.indexed)
              Positioned(
                left: x(c.start),
                width: (x(i + 1 < marks.chapters.length ? marks.chapters[i + 1].start : engine.duration) - x(c.start) - 2).clamp(0.0, double.infinity),
                top: 0,
                height: 20,
                child: Tooltip(
                  message: tr(c.title),
                  child: InkWell(
                    onTap: () => engine.seek(c.start),
                    child: DecoratedBox(
                      decoration: BoxDecoration(color: cs.primary.withValues(alpha: .18), borderRadius: BorderRadius.circular(Tokens.gap / 2)),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: Tokens.gap / 2),
                        child: Text(c.title, maxLines: 1, overflow: TextOverflow.clip, softWrap: false, style: style),
                      ),
                    ),
                  ),
                ),
              ),
            if (marks.loop case (final a, final b))
              Positioned(
                left: x(a),
                width: (x(b ?? a) - x(a)).clamp(2.0, double.infinity),
                top: 24,
                height: 6,
                child: DecoratedBox(
                  decoration: BoxDecoration(color: cs.primary, borderRadius: BorderRadius.circular(3)),
                ),
              ),
            for (final b in marks.bookmarks)
              Positioned(
                left: x(b) - 10,
                top: 30,
                child: Tooltip(
                  message: tr(formatTime(b)),
                  child: InkWell(
                    onTap: () => engine.seek(b),
                    child: Icon(Icons.bookmark_rounded, size: 20, color: cs.primary),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// What is marked along the video.
@immutable
class TimelineMarks {
  const TimelineMarks({this.chapters = const [], this.bookmarks = const [], this.loop});
  final List<Chapter> chapters;
  final List<Duration> bookmarks;
  final (Duration, Duration?)? loop; // A, and B once it is set
  bool get isEmpty => chapters.length < 2 && bookmarks.isEmpty && loop == null;
}
