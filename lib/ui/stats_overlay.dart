import 'dart:async';
import 'dart:io' show ProcessInfo;

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';

import '../engine/playback_engine.dart';
import 'tokens.dart';
import 'lang.dart';

/// The lines of the stats overlay, from the engine's own property names (see [PlaybackEngine.stats]).
/// Anything the engine did not report is left out. [rssBytes] is this app's memory.
List<(String, String)> statsLines(Map<String, String> p, {int? rssBytes}) {
  String? v(String k) => p[k]?.isEmpty ?? true ? null : p[k];
  String join(List<String?> parts, [String sep = ' · ']) => parts.whereType<String>().join(sep);
  String? num1(String k, {int digits = 2}) {
    final d = double.tryParse(v(k) ?? '');
    return d == null ? null : d.toStringAsFixed(digits).replaceFirst(RegExp(r'\.?0+$'), '');
  }

  String? rate(String k) {
    final bps = double.tryParse(v(k) ?? '');
    if (bps == null || bps <= 0) return null;
    return bps >= 1e6 ? '${(bps / 1e6).toStringAsFixed(1)} Mbps' : '${(bps / 1e3).round()} kbps';
  }

  final w = v('video-params/w'), h = v('video-params/h'), fps = num1('estimated-vf-fps'), file = num1('container-fps');
  final hw = v('hwdec-current');
  final gamma = v('video-params/gamma');
  final hdr = gamma == 'pq' || gamma == 'hlg' ? 'HDR ($gamma)' : null;
  final delayed = v('vo-delayed-frame-count');
  final channels = v('audio-params/hr-channels'), hz = v('audio-params/samplerate');
  final ahead = num1('demuxer-cache-duration', digits: 1);
  final sync = double.tryParse(v('avsync') ?? '');
  return [
    if (v('video-codec') != null || w != null)
      (
        'Video',
        join([
          v('video-codec')?.split(' ').first,
          if (w != null && h != null) '$w×$h',
          v('video-params/pixelformat'),
          fps == null ? null : '$fps fps${file != null && file != fps ? ' (file $file)' : ''}',
          hdr,
        ]),
      ),
    if (v('hwdec') != null) ('Decoder', hw == null || hw == 'no' ? 'software' : 'hardware ($hw)'),
    if (v('decoder-frame-drop-count') != null || v('frame-drop-count') != null)
      ('Dropped', join(['decoder ${v('decoder-frame-drop-count') ?? 0}', 'display ${v('frame-drop-count') ?? 0}', if (delayed != null) 'late $delayed'])),
    if (rate('video-bitrate') != null || rate('audio-bitrate') != null)
      ('Bitrate', join([?_prefixed('video', rate('video-bitrate')), ?_prefixed('audio', rate('audio-bitrate'))])),
    if (v('audio-codec-name') != null) ('Audio', join([v('audio-codec-name'), if (hz != null) '$hz Hz', channels])),
    if (v('video-params/colormatrix') != null) ('Colour', join([v('video-params/colormatrix'), v('video-params/primaries'), gamma])),
    if (ahead != null) ('Buffer', '$ahead s ahead'),
    if (sync != null) ('A/V sync', '${sync >= 0 ? '+' : ''}${sync.toStringAsFixed(3)} s'),
    if (v('file-format') != null) ('Container', v('file-format')!),
    if (v('current-vo') != null || v('current-ao') != null) ('Output', join([v('current-vo'), v('current-ao')], ' / ')),
    if (rssBytes != null) ('Memory', '${(rssBytes / 1048576).round()} MB'),
    if (v('mpv-version') != null) ('Engine', join([v('mpv-version'), v('ffmpeg-version') == null ? null : 'FFmpeg ${v('ffmpeg-version')}'])),
  ];
}

String? _prefixed(String label, String? value) => value == null ? null : '$label $value';

/// Developer settings: the picture's and the engine's numbers, refreshed every second, drawn over the video.
class StatsOverlay extends StatefulWidget {
  const StatsOverlay({super.key, required this.engine, this.title});
  final PlaybackEngine engine;
  final String? title;

  @override
  State<StatsOverlay> createState() => _StatsOverlayState();
}

class _StatsOverlayState extends State<StatsOverlay> {
  List<(String, String)> _lines = const [];
  Timer? _timer;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_busy) return;
    _busy = true;
    try {
      final lines = statsLines(await widget.engine.stats(), rssBytes: ProcessInfo.currentRss);
      if (mounted) setState(() => _lines = lines);
    } finally {
      _busy = false;
    }
  }

  String get _text => [if (widget.title != null) widget.title!, for (final (k, v) in _lines) '$k: $v'].join('\n');

  @override
  Widget build(BuildContext context) {
    const mono = TextStyle(fontFamily: 'monospace', fontSize: 12, height: 1.35, color: Colors.white);
    return Container(
      constraints: const BoxConstraints(maxWidth: 420),
      padding: const EdgeInsets.fromLTRB(Tokens.pad, Tokens.gap, Tokens.gap, Tokens.gap),
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(Tokens.radiusSm)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: IgnorePointer(
              child: _lines.isEmpty
                  ? const Text('Waiting for the engine…', style: mono)
                  : Table(
                      defaultColumnWidth: const IntrinsicColumnWidth(),
                      children: [
                        for (final (k, v) in _lines)
                          TableRow(
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(right: Tokens.pad),
                                child: Text(k, style: mono.copyWith(color: Colors.white70)),
                              ),
                              Text(v, style: mono),
                            ],
                          ),
                      ],
                    ),
            ),
          ),
          IconButton(
            tooltip: tr('Copy these numbers'),
            visualDensity: VisualDensity.compact,
            iconSize: 18,
            color: Colors.white,
            icon: const Icon(Icons.copy_rounded),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: _text));
              ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Copied')));
            },
          ),
        ],
      ),
    );
  }
}
