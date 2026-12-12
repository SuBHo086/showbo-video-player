import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../engine/playback_engine.dart';
import '../store/app_store.dart';
import 'tokens.dart';
import 'widgets.dart';

SoundSettings soundFrom(AppStore s) => SoundSettings(
  on: s.get(S.eqOn),
  eq: s.get(S.eq),
  preamp: s.get(S.preamp),
  bass: s.get(S.bassBoost),
  treble: s.get(S.trebleBoost),
  balance: s.get(S.balance),
  width: s.get(S.stereoWidth),
  mono: s.get(S.mono),
  antiClip: s.get(S.antiClip),
);

const eqPresets = <String, List<double>>{
  'Flat': [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
  'Bass boost': [7, 6, 5, 2, 0, 0, 0, 0, 0, 0],
  'Bass & treble': [6, 5, 3, 0, -1, -1, 0, 3, 5, 6],
  'Rock': [5, 4, 2, -1, -2, -1, 2, 3, 4, 4],
  'Pop': [-1, 1, 3, 4, 3, 0, -1, -1, 1, 2],
  'Jazz': [3, 2, 1, 2, -1, -1, 0, 1, 2, 3],
  'Classical': [4, 3, 2, 1, -1, -1, 0, 2, 3, 4],
  'Electronic': [5, 4, 1, 0, -2, 2, 1, 1, 4, 5],
  'Hip-hop': [6, 5, 2, 3, -1, -1, 1, -1, 2, 3],
  'Acoustic': [4, 3, 2, 1, 2, 2, 3, 3, 3, 2],
  'Vocal': [-2, -3, -2, 1, 4, 5, 4, 2, 0, -1],
  'Podcast': [-4, -3, -1, 2, 4, 4, 3, 1, -1, -3],
  'Cinema': [5, 4, 2, 0, -1, 1, 2, 3, 3, 3],
  'Late night': [-3, -2, -1, 1, 3, 3, 2, 0, -2, -3],
  'Treble boost': [0, 0, 0, 0, 0, 1, 2, 4, 6, 7],
  'Loudness': [6, 4, 0, 0, -2, 0, -1, -1, 4, 6],
};

/// Full equalizer for video and music: 16 presets + your own, a live curve, 10 bands, preamp,
/// bass & treble boost, balance, stereo width, mono and distortion protection. Saved, applied everywhere.
class EqualizerSheet extends StatelessWidget {
  const EqualizerSheet({super.key, required this.store, required this.apply});
  final AppStore store;
  final Future<void> Function() apply;

  static Future<void> show(BuildContext context, AppStore store, Future<void> Function() apply) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => EqualizerSheet(store: store, apply: apply),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      final t = Theme.of(context), cs = t.colorScheme;
      final eq = store.get(S.eq);
      final on = store.get(S.eqOn);
      void set<T extends Object>(Setting<T> s, T v) {
        store.set(s, v);
        apply();
      }

      bool same(List<double> a, List<double> b) => [for (var i = 0; i < a.length; i++) (a[i] - b[i]).abs() < 0.05].every((x) => x);
      final all = {...eqPresets, ...store.eqPresets};
      final current = all.entries.where((p) => same(eq, p.value)).firstOrNull?.key;
      String db(double v) => '${v > 0 ? '+' : ''}${v.toStringAsFixed(v.abs() < 10 ? 1 : 0)} dB';
      const labels = ['31', '62', '125', '250', '500', '1k', '2k', '4k', '8k', '16k'];

      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.9),
          child: ListView(
            shrinkWrap: true,
            children: [
              SwitchListTile(
                title: Text('Equalizer', style: t.textTheme.titleLarge),
                subtitle: Text(on ? (current ?? 'Custom') : 'Off: you hear the original sound'),
                value: on,
                onChanged: (v) => set(S.eqOn, v),
              ),
              AnimatedOpacity(
                duration: ShowBoStyle.of(context).fade,
                opacity: on ? 1 : 0.4,
                child: IgnorePointer(
                  ignoring: !on,
                  child: Column(
                    children: [
                      SizedBox(
                        height: 44,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: Tokens.pad * 1.5),
                          children: [
                            for (final p in all.entries)
                              Padding(
                                padding: const EdgeInsets.only(right: Tokens.gap),
                                child: GestureDetector(
                                  onLongPress: store.eqPresets.containsKey(p.key)
                                      ? () async {
                                          if (await confirm(context, 'Delete preset "${p.key}"?', 'Only the preset is removed.', 'Delete')) {
                                            store.deleteEqPreset(p.key);
                                          }
                                        }
                                      : null,
                                  child: ChoiceChip(
                                    label: Text(p.key),
                                    avatar: store.eqPresets.containsKey(p.key) ? const Icon(Icons.person_rounded, size: 16) : null,
                                    selected: current == p.key,
                                    onSelected: (_) => set(S.eq, p.value),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(Tokens.pad * 2, Tokens.pad, Tokens.pad * 2, 0),
                        child: SizedBox(
                          height: 70,
                          child: CustomPaint(size: Size.infinite, painter: _CurvePainter(eq, cs.primary, cs.onSurfaceVariant)),
                        ),
                      ),
                      SizedBox(
                        height: 210,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: Tokens.pad),
                          child: Row(
                            children: [
                              for (var i = 0; i < 10; i++)
                                Expanded(
                                  child: Column(
                                    children: [
                                      Text(
                                        eq[i].round() == 0 ? '0' : '${eq[i] > 0 ? '+' : ''}${eq[i].round()}',
                                        style: t.textTheme.labelSmall?.copyWith(color: cs.primary),
                                      ),
                                      Expanded(
                                        child: RotatedBox(
                                          quarterTurns: 3,
                                          child: SliderTheme(
                                            data: SliderTheme.of(context)
                                                .copyWith(trackHeight: 4, thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7)),
                                            child: Slider(
                                              value: eq[i],
                                              min: -12,
                                              max: 12,
                                              divisions: 48,
                                              semanticFormatterCallback: (v) => '${labels[i]} hertz ${db(v)}',
                                              onChanged: (v) => set(S.eq, [...eq]..[i] = v),
                                            ),
                                          ),
                                        ),
                                      ),
                                      Text(labels[i], style: t.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton.icon(
                            onPressed: () async {
                              final n = await askName(context, 'Save as preset');
                              if (n != null) store.saveEqPreset(n, eq);
                            },
                            icon: const Icon(Icons.bookmark_add_outlined),
                            label: const Text('Save as preset'),
                          ),
                          TextButton.icon(
                            onPressed: () {
                              store.reset(S.sound);
                              apply();
                            },
                            icon: const Icon(Icons.restart_alt_rounded),
                            label: const Text('Reset all'),
                          ),
                          const SizedBox(width: Tokens.pad),
                        ],
                      ),
                      const SectionHeader('Tone', icon: Icons.graphic_eq_rounded),
                      SliderRow(
                        label: 'Preamp',
                        value: store.get(S.preamp),
                        min: -12,
                        max: 12,
                        divisions: 48,
                        fallback: 0,
                        format: db,
                        onChanged: (v) => set(S.preamp, v),
                      ),
                      SliderRow(
                        label: 'Bass boost',
                        value: store.get(S.bassBoost),
                        min: 0,
                        max: 12,
                        divisions: 24,
                        fallback: 0,
                        format: db,
                        onChanged: (v) => set(S.bassBoost, v),
                      ),
                      SliderRow(
                        label: 'Treble boost',
                        value: store.get(S.trebleBoost),
                        min: 0,
                        max: 12,
                        divisions: 24,
                        fallback: 0,
                        format: db,
                        onChanged: (v) => set(S.trebleBoost, v),
                      ),
                      const SectionHeader('Space', icon: Icons.surround_sound_rounded),
                      SliderRow(
                        label: 'Balance',
                        value: store.get(S.balance),
                        min: -1,
                        max: 1,
                        divisions: 40,
                        fallback: 0,
                        format: (v) => v.abs() < 0.01 ? 'Centre' : '${(v.abs() * 100).round()}% ${v < 0 ? 'left' : 'right'}',
                        onChanged: (v) => set(S.balance, v),
                      ),
                      if (!store.get(S.mono))
                        SliderRow(
                          label: 'Stereo width',
                          value: store.get(S.stereoWidth),
                          min: 0,
                          max: 1,
                          divisions: 20,
                          fallback: 0,
                          format: (v) => v < 0.01 ? 'Normal' : '+${(v * 100).round()}%',
                          onChanged: (v) => set(S.stereoWidth, v),
                        ),
                      SwitchListTile(
                        title: const Text('Mono'),
                        subtitle: const Text('Both ears hear everything: for one earbud or hearing in one ear'),
                        value: store.get(S.mono),
                        onChanged: (v) => set(S.mono, v),
                      ),
                      SwitchListTile(
                        title: const Text('Prevent distortion'),
                        subtitle: const Text('Lowers the overall level as much as you boost, so loud parts stay clean'),
                        value: store.get(S.antiClip),
                        onChanged: (v) => set(S.antiClip, v),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: Tokens.pad),
            ],
          ),
        ),
      );
    },
  );
}

/// The combined response of the bands as a smooth curve.
class _CurvePainter extends CustomPainter {
  _CurvePainter(this.eq, this.color, this.grid);
  final List<double> eq;
  final Color color, grid;
  @override
  void paint(Canvas canvas, Size size) {
    final mid = size.height / 2;
    canvas.drawLine(Offset(0, mid), Offset(size.width, mid), Paint()..color = grid.withValues(alpha: 0.3));
    final pts = [for (var i = 0; i < eq.length; i++) Offset(size.width * (i + 0.5) / eq.length, mid - eq[i] / 12 * (mid - 4))];
    final p = Path()..moveTo(0, pts.first.dy);
    p.lineTo(pts.first.dx, pts.first.dy);
    for (var i = 0; i < pts.length - 1; i++) {
      final a = pts[i], b = pts[i + 1], cx = (a.dx + b.dx) / 2;
      p.cubicTo(cx, a.dy, cx, b.dy, b.dx, b.dy);
    }
    p.lineTo(size.width, pts.last.dy);
    final fill = Path.from(p)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: 0.35), color.withValues(alpha: 0)],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      p,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..color = color
        ..strokeCap = StrokeCap.round,
    );
    for (final o in pts) {
      canvas.drawCircle(o, math.max(2, 3.0), Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_CurvePainter o) => o.eq != eq || o.color != color;
}
