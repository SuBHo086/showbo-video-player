import 'package:flutter/material.dart' hide Text;

import '../engine/playback_engine.dart';
import '../engine/sleep_timer.dart';
import '../platform/device.dart';
import '../store/app_store.dart';
import 'format.dart';
import 'player_actions.dart';
import 'tokens.dart';
import 'widgets.dart';
import 'lang.dart';

const repeatNames = {LoopMode.off: 'Repeat off', LoopMode.one: 'Repeat this video', LoopMode.all: 'Repeat the folder'};

/// "in 12 min", or what the sleep timer waits for.
String? sleepText() {
  if (sleepTimer.atEnd) return 'At the end';
  final at = sleepTimer.at;
  if (at == null) return null;
  final m = (at.difference(DateTime.now()).inSeconds / 60).ceil();
  return m <= 1 ? 'In 1 minute' : 'In $m minutes';
}

/// The player's less used actions, each with its state and its key.
class MoreSheet extends StatelessWidget {
  const MoreSheet({super.key, required this.store, required this.can, required this.isOn, required this.onRun, this.shown = const {}});
  final Set<PlayerAction> shown; // already a button on the screen
  final AppStore store;
  final bool Function(PlayerAction) can, isOn;
  final ValueChanged<PlayerAction> onRun;

  static const _list = [
    PlayerAction.repeat, PlayerAction.abLoop, PlayerAction.sleep, PlayerAction.chapters, PlayerAction.bookmark, PlayerAction.pip, //
    PlayerAction.background, PlayerAction.mirror, PlayerAction.frames, PlayerAction.arrange, PlayerAction.share, PlayerAction.details, PlayerAction.search,
  ];

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .85),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: Tokens.pad),
          children: [
            const SectionHeader('More', icon: Icons.more_horiz_rounded),
            for (final a in {..._list, ...PlayerAction.buttons.where((b) => !shown.contains(b))})
              if (a.here && can(a))
                ListTile(
                  leading: Icon(a.icon, color: isOn(a) ? cs.primary : null),
                  title: Text(a == PlayerAction.repeat ? repeatNames[store.get(S.videoRepeat)]! : a.label),
                  subtitle: switch (a) {
                    PlayerAction.abLoop => const Text('Press at the start, again at the end, a third time to stop'),
                    PlayerAction.background => const Text('The sound goes on when you leave ShowBo or lock the phone'),
                    PlayerAction.sleep when sleepTimer.on => Text(sleepText()!),
                    _ => null,
                  },
                  trailing: a == PlayerAction.background || a == PlayerAction.mirror
                      ? Switch(value: isOn(a), onChanged: (_) => onRun(a))
                      : Device.isDesktop
                      ? KeyChip(a.keyIn(store))
                      : null,
                  onTap: () => onRun(a),
                ),
          ],
        ),
      ),
    );
  }
}

/// Pause after a while, or at the end. [what] is "video" or "song".
class SleepSheet extends StatelessWidget {
  const SleepSheet({super.key, required this.pause, required this.what});
  final VoidCallback pause;
  final String what;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: sleepTimer,
    builder: (context, _) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: Tokens.pad),
        children: [
          const SectionHeader('Sleep timer', icon: Icons.bedtime_outlined),
          Note(sleepTimer.on ? sleepText()! : 'Pauses by itself, so you can fall asleep.'),
          for (final m in const [10, 15, 30, 45, 60, 90, 120])
            ListTile(
              leading: const Icon(Icons.timer_outlined),
              title: Text('$m minutes'),
              onTap: () {
                sleepTimer.start(Duration(minutes: m), pause);
                Navigator.pop(context);
              },
            ),
          ListTile(
            leading: const Icon(Icons.last_page_rounded),
            title: Text(what == 'song' ? 'When this song ends' : 'When this video ends'),
            onTap: () {
              sleepTimer.startAtEnd();
              Navigator.pop(context);
            },
          ),
          if (sleepTimer.on)
            ListTile(
              leading: const Icon(Icons.timer_off_outlined),
              title: const Text('Turn the timer off'),
              onTap: () {
                sleepTimer.cancel();
                Navigator.pop(context);
              },
            ),
        ],
      ),
    ),
  );
}

/// The file's chapters and the user's bookmarks: tap to go there.
class MarksSheet extends StatelessWidget {
  const MarksSheet({super.key, required this.engine, required this.store, required this.uri, this.inPanel = false});
  final PlaybackEngine engine;
  final AppStore store;
  final String uri;
  final bool inPanel; // part of the page (Studio): picking a place closes nothing

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([engine, store]),
    builder: (context, _) {
      final marks = store.bookmarksOf(uri), chapters = engine.chapters, now = chapterAt(chapters, engine.position.value);
      void go(Duration at) {
        engine.seek(at);
        if (!inPanel) Navigator.pop(context);
      }

      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .85),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: Tokens.pad),
            children: [
              const SectionHeader('Bookmarks', icon: Icons.bookmarks_outlined),
              if (marks.isEmpty) const Note('None yet. Add one to come back to a place in this video.'),
              for (final b in marks)
                ListTile(
                  leading: const Icon(Icons.bookmark_rounded),
                  title: Text(b.name.isEmpty ? formatTime(b.at) : b.name),
                  subtitle: b.name.isEmpty ? null : Text(formatTime(b.at)),
                  onTap: () => go(b.at),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: tr('Name it'),
                        icon: const Icon(Icons.edit_outlined),
                        onPressed: () async {
                          final n = await askName(context, 'Name this bookmark', initial: b.name);
                          if (n != null) store.addBookmark(uri, Bookmark(b.at, n));
                        },
                      ),
                      IconButton(tooltip: tr('Remove'), icon: const Icon(Icons.close_rounded), onPressed: () => store.removeBookmark(uri, b)),
                    ],
                  ),
                ),
              ListTile(
                leading: const Icon(Icons.bookmark_add_outlined),
                title: const Text('Bookmark this moment'),
                onTap: () => store.addBookmark(uri, Bookmark(engine.position.value)),
              ),
              const SectionHeader('Chapters', icon: Icons.segment_rounded),
              if (chapters.isEmpty) const Note('This video has no chapters of its own.'),
              for (final c in chapters)
                ListTile(
                  selected: identical(c, now),
                  leading: Icon(identical(c, now) ? Icons.play_arrow_rounded : Icons.segment_rounded),
                  title: Text(c.title),
                  trailing: Text(formatTime(c.start)),
                  onTap: () => go(c.start),
                ),
            ],
          ),
        ),
      );
    },
  );
}

/// The chapter playing at [at]; null before the first or without chapters.
Chapter? chapterAt(List<Chapter> chapters, Duration at) => chapters.where((c) => c.start <= at).lastOrNull;
