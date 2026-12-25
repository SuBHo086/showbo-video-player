import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';

import '../engine/playback_engine.dart';
import '../platform/device.dart';
import 'format.dart';
import 'tokens.dart';
import 'widgets.dart';
import 'lang.dart';

/// What is known about one video: where it is, its size and length, and, while it plays, its formats.
class FileDetails extends StatefulWidget {
  const FileDetails({super.key, required this.item, this.engine});
  final VideoItem item;
  final PlaybackEngine? engine; // set when this video is open

  @override
  State<FileDetails> createState() => _FileDetailsState();
}

class _FileDetailsState extends State<FileDetails> {
  late final Future<({String path, DateTime? modified})> _where = Device.whereIs(widget.item.uri);
  late final Future<Map<String, String>> _stats = widget.engine?.stats() ?? Future.value(const {});

  static String? _rate(String? bits) {
    final n = double.tryParse(bits ?? '');
    if (n == null || n <= 0) return null;
    return n >= 1e6 ? '${(n / 1e6).toStringAsFixed(1)} Mbit/s' : '${(n / 1e3).round()} kbit/s';
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.item;
    return FutureBuilder(
      future: (_where, _stats).wait,
      builder: (context, snap) {
        final where = snap.data?.$1, s = snap.data?.$2 ?? const <String, String>{};
        final w = v.width > 0 ? '${v.width}' : s['video-params/w'], h = v.height > 0 ? '${v.height}' : s['video-params/h'];
        final length = v.duration > Duration.zero ? v.duration : widget.engine?.duration ?? Duration.zero;
        final fps = double.tryParse(s['container-fps'] ?? '');
        final rows = <(String, String?)>[
          ('Name', v.name),
          ('Folder', v.folder.isEmpty ? null : v.folder),
          ('Location', where?.path),
          ('Size', v.size > 0 ? formatSize(v.size) : null),
          ('Length', length > Duration.zero ? formatTime(length) : null),
          ('Changed', where?.modified == null ? null : MaterialLocalizations.of(context).formatShortDate(where!.modified!)),
          ('Picture', w == null || h == null ? null : '$w × $h'),
          ('Frame rate', fps == null ? null : '${fps.toStringAsFixed(fps == fps.roundToDouble() ? 0 : 2)} fps'),
          ('Video format', s['video-codec']),
          ('Video data rate', _rate(s['video-bitrate'])),
          ('Audio format', s['audio-codec-name']?.toUpperCase()),
          ('Audio data rate', _rate(s['audio-bitrate'])),
          ('File type', s['file-format']),
        ];
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: Tokens.pad),
            children: [
              const SectionHeader('File details', icon: Icons.info_outline_rounded),
              for (final (label, value) in rows)
                if (value != null && value.isNotEmpty) ListTile(dense: true, title: Text(label), subtitle: SelectableText(value)),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Tokens.pad, vertical: Tokens.gap),
                child: Wrap(
                  spacing: Tokens.gap,
                  runSpacing: Tokens.gap,
                  children: [
                    FilledButton.tonalIcon(onPressed: () => Device.share([v.uri]), icon: const Icon(Icons.share_outlined), label: const Text('Share')),
                    if (Device.isDesktop)
                      OutlinedButton.icon(
                        onPressed: () => Device.showInFolder(v.uri),
                        icon: const Icon(Icons.folder_open_rounded),
                        label: const Text('Show in folder'),
                      ),
                    if (where != null && where.path.isNotEmpty)
                      OutlinedButton.icon(
                        onPressed: () => Clipboard.setData(ClipboardData(text: where.path)),
                        icon: const Icon(Icons.copy_rounded),
                        label: const Text('Copy location'),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
