import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';

import '../platform/device.dart';
import '../store/app_store.dart';
import 'tokens.dart';
import 'widgets.dart';
import 'lang.dart';

/// A key with its modifiers, as saved ("cs:97" is Ctrl+Shift+A) and as shown.
@immutable
class KeyCombo {
  const KeyCombo(this.key, {this.ctrl = false, this.shift = false, this.alt = false});

  /// The key just pressed with what is held down.
  factory KeyCombo.pressed(KeyEvent e) {
    final k = HardwareKeyboard.instance;
    return KeyCombo(e.logicalKey, ctrl: k.isControlPressed, shift: k.isShiftPressed, alt: k.isAltPressed);
  }

  static KeyCombo? parse(String s) {
    final parts = s.split(':'), id = parts.length == 2 ? int.tryParse(parts[1]) : null;
    if (id == null) return null;
    final key = LogicalKeyboardKey.findKeyByKeyId(id) ?? LogicalKeyboardKey(id);
    return KeyCombo(key, ctrl: parts[0].contains('c'), shift: parts[0].contains('s'), alt: parts[0].contains('a'));
  }

  final LogicalKeyboardKey key;
  final bool ctrl, shift, alt;

  String get saved => '${ctrl ? 'c' : ''}${shift ? 's' : ''}${alt ? 'a' : ''}:${key.keyId}';

  String get label => [
    if (ctrl) 'Ctrl',
    if (alt) 'Alt',
    if (shift) 'Shift',
    switch (key) {
      LogicalKeyboardKey.space => 'Space',
      LogicalKeyboardKey.arrowLeft => '←',
      LogicalKeyboardKey.arrowRight => '→',
      LogicalKeyboardKey.arrowUp => '↑',
      LogicalKeyboardKey.arrowDown => '↓',
      _ => key.keyLabel.isEmpty ? key.debugName ?? '?' : key.keyLabel.toUpperCase(),
    },
  ].join('+');

  @override
  bool operator ==(Object o) => o is KeyCombo && o.saved == saved;
  @override
  int get hashCode => saved.hashCode;
}

/// Everything the player can do. Buttons, the More menu, keyboard shortcuts and the action search all come from this list.
enum PlayerAction {
  play('Play or pause', Icons.play_arrow_rounded, KeyCombo(LogicalKeyboardKey.space)),
  back('Skip back', Icons.replay_rounded, KeyCombo(LogicalKeyboardKey.arrowLeft), repeats: true),
  forward('Skip forward', Icons.forward_rounded, KeyCombo(LogicalKeyboardKey.arrowRight), repeats: true),
  previous('Previous video', Icons.skip_previous_rounded, KeyCombo(LogicalKeyboardKey.keyN, shift: true)),
  next('Next video', Icons.skip_next_rounded, KeyCombo(LogicalKeyboardKey.keyN)),
  volumeUp('Volume up', Icons.volume_up_rounded, KeyCombo(LogicalKeyboardKey.arrowUp), repeats: true),
  volumeDown('Volume down', Icons.volume_down_rounded, KeyCombo(LogicalKeyboardKey.arrowDown), repeats: true),
  mute('Mute', Icons.volume_off_rounded, KeyCombo(LogicalKeyboardKey.keyM)),
  subtitles('Subtitles on or off', Icons.closed_caption_rounded, KeyCombo(LogicalKeyboardKey.keyC)),
  tracks('Audio & subtitles', Icons.subtitles_outlined, KeyCombo(LogicalKeyboardKey.keyV)),
  audioNext('Next audio track', Icons.multitrack_audio_rounded, KeyCombo(LogicalKeyboardKey.keyA, shift: true)),
  fullscreen('Full screen', Icons.fullscreen_rounded, KeyCombo(LogicalKeyboardKey.keyF)),
  pip('Small window', Icons.picture_in_picture_alt_rounded, KeyCombo(LogicalKeyboardKey.keyP)),
  speed('Playback speed', Icons.speed_rounded, null),
  speedUp('Faster', Icons.fast_forward_rounded, KeyCombo(LogicalKeyboardKey.bracketRight), repeats: true),
  speedDown('Slower', Icons.slow_motion_video_rounded, KeyCombo(LogicalKeyboardKey.bracketLeft), repeats: true),
  speedNormal('Normal speed', Icons.speed_rounded, KeyCombo(LogicalKeyboardKey.backspace)),
  repeat('Repeat', Icons.repeat_rounded, KeyCombo(LogicalKeyboardKey.keyR)),
  abLoop('A–B loop', Icons.repeat_on_rounded, KeyCombo(LogicalKeyboardKey.keyL)),
  bookmark('Add a bookmark', Icons.bookmark_add_outlined, KeyCombo(LogicalKeyboardKey.keyB)),
  chapters('Chapters & bookmarks', Icons.bookmarks_outlined, KeyCombo(LogicalKeyboardKey.keyG)),
  sleep('Sleep timer', Icons.bedtime_outlined, null),
  upNext('Up next', Icons.playlist_play_rounded, KeyCombo(LogicalKeyboardKey.keyQ)),
  picture('Picture & sound', Icons.tune_rounded, KeyCombo(LogicalKeyboardKey.keyE)),
  fit('Screen fit', Icons.aspect_ratio_rounded, KeyCombo(LogicalKeyboardKey.keyZ)),
  mirror('Mirror the picture', Icons.flip_rounded, null),
  rotate('Rotate', Icons.screen_rotation_rounded, null),
  zoomIn('Zoom in', Icons.zoom_in_rounded, KeyCombo(LogicalKeyboardKey.equal), repeats: true),
  zoomOut('Zoom out', Icons.zoom_out_rounded, KeyCombo(LogicalKeyboardKey.minus), repeats: true),
  zoomNormal('Normal size', Icons.zoom_out_map_rounded, KeyCombo(LogicalKeyboardKey.digit0)),
  screenshot('Screenshot', Icons.photo_camera_outlined, KeyCombo(LogicalKeyboardKey.keyS)),
  frames('Frame by frame', Icons.filter_frames_rounded, null),
  framePrevious('Previous frame', Icons.chevron_left_rounded, KeyCombo(LogicalKeyboardKey.comma), repeats: true),
  frameNext('Next frame', Icons.chevron_right_rounded, KeyCombo(LogicalKeyboardKey.period), repeats: true),
  background('Keep playing in the background', Icons.headphones_rounded, null),
  share('Share', Icons.share_outlined, null),
  details('File details', Icons.info_outline_rounded, KeyCombo(LogicalKeyboardKey.keyI)),
  arrange('Arrange the controls', Icons.dashboard_customize_outlined, KeyCombo(LogicalKeyboardKey.keyL, shift: true)),
  settings('Settings', Icons.settings_outlined, KeyCombo(LogicalKeyboardKey.comma, ctrl: true)),
  lock('Lock controls', Icons.lock_open_rounded, null),
  search('Search every action', Icons.search_rounded, KeyCombo(LogicalKeyboardKey.keyK, ctrl: true));

  const PlayerAction(this.label, this.icon, this.standard, {this.repeats = false});
  final String label;
  final IconData icon;
  final KeyCombo? standard; // its usual key
  final bool repeats; // holding the key keeps going

  /// The ones that can be a button in the control panel.
  static const buttons = [
    subtitles, mute, speed, fit, screenshot, frames, settings, lock, //
    repeat, abLoop, bookmark, chapters, sleep, pip, tracks, upNext, picture, mirror, rotate, background, share, details,
  ];
  static PlayerAction? byName(String n) => values.where((a) => a.name == n).firstOrNull;

  /// Phones have no full-screen button of their own, computers no rotation or background sound to choose.
  bool get here => Device.isDesktop ? this != rotate && this != background : this != fullscreen;

  KeyCombo? keyIn(AppStore store) => store.shortcuts.containsKey(name) ? KeyCombo.parse(store.shortcuts[name]!) : standard;
}

/// The keys as they are now, the user's own first. A key the user gave to one action no longer does what it did.
Map<KeyCombo, PlayerAction> shortcutsOf(AppStore store) {
  final out = <KeyCombo, PlayerAction>{};
  for (final own in [false, true]) {
    for (final a in PlayerAction.values) {
      final k = store.shortcuts.containsKey(a.name) == own ? a.keyIn(store) : null;
      if (k != null) out[k] = a;
    }
  }
  return out;
}

/// Type a few letters, press Enter: any action, without knowing where its button is.
Future<PlayerAction?> askAction(BuildContext context, AppStore store, bool Function(PlayerAction) can) => showDialog<PlayerAction>(
  context: context,
  builder: (_) => _ActionSearch(store: store, can: can),
);

class _ActionSearch extends StatefulWidget {
  const _ActionSearch({required this.store, required this.can});
  final AppStore store;
  final bool Function(PlayerAction) can;
  @override
  State<_ActionSearch> createState() => _ActionSearchState();
}

class _ActionSearchState extends State<_ActionSearch> {
  String _q = '';
  @override
  Widget build(BuildContext context) {
    final words = _q.toLowerCase().split(' ').where((w) => w.isNotEmpty);
    final found = [
      for (final a in PlayerAction.values)
        if (a != PlayerAction.search && a.here && widget.can(a) && words.every(a.label.toLowerCase().contains)) a,
    ];
    return Dialog(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: Tokens.panel * 1.3, maxHeight: MediaQuery.sizeOf(context).height * .7),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(Tokens.pad),
              child: TextField(
                autofocus: true,
                onChanged: (v) => setState(() => _q = v),
                onSubmitted: (_) => found.isEmpty ? null : Navigator.pop(context, found.first),
                decoration: InputDecoration(prefixIcon: const Icon(Icons.search_rounded), hintText: tr('Search every action')),
              ),
            ),
            Flexible(
              child: found.isEmpty
                  ? const Note('Nothing by that name.')
                  : ListView(
                      shrinkWrap: true,
                      children: [
                        for (final a in found)
                          ListTile(
                            dense: true,
                            leading: Icon(a.icon),
                            title: Text(a.label),
                            trailing: Device.isDesktop ? KeyChip(a.keyIn(widget.store)) : null,
                            onTap: () => Navigator.pop(context, a),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A key drawn as a small key cap.
class KeyChip extends StatelessWidget {
  const KeyChip(this.combo, {super.key});
  final KeyCombo? combo;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    if (combo == null) return const SizedBox();
    return DecoratedBox(
      decoration: BoxDecoration(color: t.colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(Tokens.radiusSm)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Tokens.gap, vertical: Tokens.gap / 4),
        child: Text(combo!.label, style: t.textTheme.labelMedium),
      ),
    );
  }
}

/// Settings: every action with its key. Tap a row, press the new key.
class ShortcutsList extends StatelessWidget {
  const ShortcutsList({super.key, required this.store});
  final AppStore store;

  Future<void> _change(BuildContext context, PlayerAction a) async {
    final k = await showDialog<Object>(
      context: context,
      builder: (ctx) => Focus(
        autofocus: true,
        onKeyEvent: (_, e) {
          if (e is! KeyDownEvent) return KeyEventResult.handled;
          final only = e.logicalKey;
          if (only == LogicalKeyboardKey.escape) {
            Navigator.pop(ctx);
          } else if (!HardwareKeyboard.instance.logicalKeysPressed.every(_modifiers.contains)) {
            Navigator.pop(ctx, KeyCombo.pressed(e));
          }
          return KeyEventResult.handled;
        },
        child: AlertDialog(
          title: Text(a.label),
          content: const Text('Press the new key, alone or with Ctrl, Shift or Alt. Esc leaves it as it is.'),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No key'))],
        ),
      ),
    );
    if (k == false) return store.setShortcut(a.name, '');
    if (k is! KeyCombo || !context.mounted) return;
    final other = shortcutsOf(store)[k];
    if (other != null && other != a) {
      if (!await confirm(context, '${k.label} is taken', 'It is the key for "${other.label}", which will have no key.', 'Use it here')) return;
      store.setShortcut(other.name, '');
    }
    store.setShortcut(a.name, k == a.standard ? null : k.saved);
  }

  static final _modifiers = {
    LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.controlRight, LogicalKeyboardKey.shiftLeft, LogicalKeyboardKey.shiftRight, //
    LogicalKeyboardKey.altLeft, LogicalKeyboardKey.altRight, LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.metaRight,
  };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) => ListView(
      children: [
        const SectionHeader('Keyboard shortcuts', icon: Icons.keyboard_outlined),
        const Note('Tap an action, then press the key you want for it.'),
        for (final a in PlayerAction.values)
          if (a.here)
            ListTile(
              dense: true,
              leading: Icon(a.icon),
              title: Text(a.label),
              trailing: a.keyIn(store) == null ? const Text('None') : KeyChip(a.keyIn(store)),
              onTap: () => _change(context, a),
            ),
        Padding(
          padding: const EdgeInsets.all(Tokens.pad),
          child: TextButton.icon(
            onPressed: store.shortcuts.isEmpty ? null : () => store.update(store.shortcuts.clear),
            icon: const Icon(Icons.restart_alt_rounded),
            label: const Text('Back to the usual keys'),
          ),
        ),
      ],
    ),
  );
}

/// Which buttons the control panel has, and in what order. More is always there, last.
class PlayerButtonsList extends StatelessWidget {
  const PlayerButtonsList({super.key, required this.store});
  final AppStore store;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      final shown = playerButtons(store);
      final order = [...shown, ...PlayerAction.buttons.where((a) => a.here && !shown.contains(a))];
      void save(Iterable<PlayerAction> l) => store.set(S.playerTools, l.map((a) => a.name).join(','));
      return ReorderableListView(
        shrinkWrap: true,
        buildDefaultDragHandles: false,
        header: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SectionHeader('Player buttons', icon: Icons.dashboard_customize_outlined),
            Note('Tick the ones to show; drag to reorder. Everything else stays under More.'),
          ],
        ),
        footer: Padding(
          padding: const EdgeInsets.all(Tokens.pad),
          child: TextButton.icon(
            onPressed: () => store.reset([S.playerTools]),
            icon: const Icon(Icons.restart_alt_rounded),
            label: const Text('Back to the usual buttons'),
          ),
        ),
        onReorderItem: (from, to) {
          final next = [...order];
          next.insert(to, next.removeAt(from));
          save(next.where(shown.contains));
        },
        children: [
          for (final (i, a) in order.indexed)
            CheckboxListTile(
              key: ValueKey(a),
              controlAffinity: ListTileControlAffinity.leading,
              value: shown.contains(a),
              onChanged: (v) => save(v! ? [...shown, a] : shown.where((x) => x != a)),
              title: Row(
                children: [
                  Icon(a.icon, size: 20),
                  const SizedBox(width: Tokens.pad),
                  Expanded(child: Text(a.label)),
                ],
              ),
              secondary: ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_indicator_rounded)),
            ),
        ],
      );
    },
  );
}

List<PlayerAction> playerButtons(AppStore store) => [
  for (final n in store.get(S.playerTools).split(','))
    if (PlayerAction.byName(n) case final a? when PlayerAction.buttons.contains(a) && a.here) a,
];
