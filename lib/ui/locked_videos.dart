import 'package:flutter/material.dart' hide Text, Thumb;

import '../library/library.dart';
import '../platform/device.dart';
import 'format.dart';
import 'library_screen.dart' show Thumb;
import 'tokens.dart';
import 'widgets.dart';
import 'lang.dart';

/// Videos that show only here, behind the device's own lock. The files stay where they are.
class LockedVideos extends StatefulWidget {
  const LockedVideos({super.key, required this.library});
  final Library library;

  static Future<void> open(BuildContext context, Library library) async {
    if (!await _unlock(context, 'See your locked videos') || !context.mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => LockedVideos(library: library)));
  }

  /// Hides [items] behind the lock, once it is clear what that does and does not do.
  static Future<void> lock(BuildContext context, Library library, List<VideoItem> items) async {
    final what = items.length == 1 ? '"${items.first.name}"' : '${items.length} videos';
    if (!await confirm(
      context,
      'Lock $what?',
      "It disappears from ShowBo's lists and opens only from Settings → Locked videos, with this device's own lock. The file is not moved or scrambled, so other apps can still find it.",
      'Lock',
    )) {
      return;
    }
    if (context.mounted && await _unlock(context, 'Lock $what')) library.store.setLocked([for (final v in items) v.uri], true);
  }

  static Future<bool> _unlock(BuildContext context, String why) async {
    final answer = await Device.confirmOwner(why);
    if (answer == 'none' && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(Device.isDesktop ? 'Set up Windows Hello or a PIN in Windows Settings first' : "Set a screen lock in your phone's settings first"),
        ),
      );
    }
    return answer == 'ok';
  }

  @override
  State<LockedVideos> createState() => _LockedVideosState();
}

class _LockedVideosState extends State<LockedVideos> {
  // Leaving the app locks them again, with whatever of them is open.
  late final _life = AppLifecycleListener(onPause: () => Navigator.of(context).popUntil((r) => r.isFirst));

  @override
  void initState() {
    super.initState();
    _life;
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lib = widget.library, store = lib.store;
    return ListenableBuilder(
      listenable: Listenable.merge([lib, store]),
      builder: (context, _) {
        final list = lib.lockedVideos;
        return PageScaffold(
          appBar: AppBar(title: const Text('Locked videos')),
          body: ListView(
            children: [
              if (list.isEmpty) const Note('None yet. Use "Lock" in the ⋮ menu of any video.'),
              for (final (i, v) in list.indexed)
                ListTile(
                  leading: Thumb(item: v, store: store, width: 96),
                  title: Name(v.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text(formatTime(v.duration)),
                  onTap: () => lib.onPlay?.call(context, list, i),
                  trailing: Padding(
                    padding: const EdgeInsets.only(left: Tokens.gap),
                    child: TextButton(onPressed: () => store.setLocked([v.uri], false), child: const Text('Unlock')),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
