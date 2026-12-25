import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';

import '../engine/playback_engine.dart';
import '../library/library.dart';
import '../platform/device.dart';
import '../store/app_store.dart';
import 'choice_previews.dart';
import 'equalizer_sheet.dart';
import 'visualizer.dart';
import '../version.dart';
import 'locked_videos.dart';
import 'player_actions.dart';
import 'tokens.dart';
import 'speed_sheet.dart';
import 'subtitle_folders.dart';
import 'widgets.dart';
import 'lang.dart';

/// Every option, the same on every platform. Changes apply immediately and are saved on the device.
class SettingsList extends StatelessWidget {
  const SettingsList({super.key, required this.store, this.engine, this.library, this.bottomPadding = 0});
  final AppStore store;
  final Library? library; // for hidden folders, locked videos and the backup; the player's own settings page has none
  final PlaybackEngine? engine; // for the developer tools that read the engine
  final double bottomPadding;

  Future<void> _pickMusicPicture(BuildContext context) async {
    final files = await FilePicker.pickFiles(dialogTitle: tr('Choose a background picture'), type: FileType.image);
    final src = files.isEmpty ? null : files.first.xFile.path;
    if (src == null) return;
    final dot = src.lastIndexOf('.');
    final dest =
        '${await Device.filesDir()}${Platform.pathSeparator}music_background_${DateTime.now().millisecondsSinceEpoch}${dot < 0 ? '.jpg' : src.substring(dot)}';
    await File(src).copy(dest);
    final old = store.get(S.musicBackdropPicture);
    store.set(S.musicBackdropPicture, dest);
    if (old.isNotEmpty) File(old).delete().ignore(); // only our own earlier copy, never the user's file
  }

  Future<void> _showExits(BuildContext context) async {
    final exits = await Device.lastExits();
    if (!context.mounted) return;
    await showPanel<void>(context, (_) {
      final text = exits == null ? null : exits.join('\n\n');
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeader('Why ShowBo last closed', icon: Icons.history_rounded),
          Expanded(
            child: text == null || text.isEmpty
                ? ListView(children: [Note(exits == null ? 'Android 10 and older do not keep this.' : 'Nothing recorded yet.')])
                : ListView(
                    padding: const EdgeInsets.symmetric(horizontal: Tokens.pad),
                    children: [SelectableText(text, style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5, height: 1.4))],
                  ),
          ),
          if (text != null && text.isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(Tokens.pad),
              child: FilledButton.tonalIcon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: text));
                  _say(context, 'Copied');
                },
                icon: const Icon(Icons.copy_rounded),
                label: const Text('Copy'),
              ),
            ),
        ],
      );
    });
  }

  Future<void> _saveBackup(BuildContext context) async {
    final day = DateTime.now().toIso8601String().substring(0, 10);
    try {
      final saved = await FilePicker.saveFile(
        fileName: 'ShowBo backup $day.json',
        bytes: utf8.encode(store.exportAll(library!.files)),
        mimeType: 'application/json',
        dialogTitle: tr('Save the backup'),
      );
      if (saved != null && context.mounted) _say(context, 'Backup saved');
    } catch (_) {
      if (context.mounted) _say(context, 'The backup could not be saved there');
    }
  }

  Future<void> _loadBackup(BuildContext context) async {
    final files = await FilePicker.pickFiles(dialogTitle: tr('Choose a ShowBo backup'));
    if (files.isEmpty || !context.mounted) return;
    if (!await confirm(context, 'Use this backup?', 'Settings, history, groups and playlists here are replaced by the ones in the file.', 'Replace')) return;
    var ok = false;
    try {
      ok = store.importAll(utf8.decode(await files.first.xFile.readAsBytes()), library!.files);
    } catch (_) {
      ok = false; // not text at all
    }
    if (context.mounted) _say(context, ok ? 'Backup restored' : 'That file is not a ShowBo backup');
  }

  void _hiddenFolders(BuildContext context) => showPanel<void>(
    context,
    (_) => ListenableBuilder(
      listenable: store,
      builder: (context, _) => ListView(
        shrinkWrap: true,
        children: [
          const SectionHeader('Hidden folders', icon: Icons.folder_off_outlined),
          if (store.hiddenFolders.isEmpty) const Note('None. The ⋮ menu on a folder hides it.'),
          for (final f in store.hiddenFolders)
            ListTile(
              leading: const Icon(Icons.folder_off_outlined),
              title: Text(f),
              trailing: TextButton(onPressed: () => store.setFolderHidden(f, false), child: const Text('Show again')),
            ),
        ],
      ),
    ),
  );

  void _layouts(BuildContext context) => showPanel<void>(
    context,
    (_) => ListenableBuilder(
      listenable: store,
      builder: (context, _) => ListView(
        shrinkWrap: true,
        children: [
          const SectionHeader('Saved layouts', icon: Icons.bookmark_border_rounded),
          const Note("A layout keeps the player's controls as they are now: their style, places, buttons and look."),
          for (final n in store.layouts.keys)
            ListTile(
              leading: const Icon(Icons.dashboard_outlined),
              title: Text(n),
              onTap: () {
                store.useLayout(n);
                _say(context, 'Layout in use');
              },
              trailing: IconButton(tooltip: tr('Remove'), icon: const Icon(Icons.close_rounded), onPressed: () => store.deleteLayout(n)),
            ),
          ListTile(
            leading: const Icon(Icons.add_rounded),
            title: const Text('Save the layout as it is now'),
            onTap: () async {
              final n = await askName(context, 'Name this layout');
              if (n != null) store.saveLayout(n);
            },
          ),
        ],
      ),
    ),
  );

  void _showLog(BuildContext context) => showPanel<void>(context, (_) {
    final lines = engine!.logLines;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader('Engine log', icon: Icons.receipt_long_outlined),
        Expanded(
          child: lines.isEmpty
              ? ListView(
                  children: const [Note('Nothing yet. Play a video, then look again. Warnings and errors always appear; turn on the detailed log for more.')],
                )
              : ListView(
                  padding: const EdgeInsets.symmetric(horizontal: Tokens.pad),
                  children: [for (final l in lines) SelectableText(l, style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5, height: 1.4))],
                ),
        ),
        if (lines.isNotEmpty)
          Padding(
            padding: const EdgeInsets.all(Tokens.pad),
            child: FilledButton.tonalIcon(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: lines.join('\n')));
                _say(context, 'Log copied');
              },
              icon: const Icon(Icons.copy_rounded),
              label: const Text('Copy the log'),
            ),
          ),
      ],
    );
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: store, builder: (context, _) => _layout(context, _children(context)));

  List<Widget> _children(BuildContext context) {
    final t = Theme.of(context);
    String pct(double v) => '${(v * 100).round()}%';
    Widget toggle(BoolSetting s, String title, [String? sub]) =>
        SwitchListTile(title: Text(title), subtitle: sub == null ? null : Text(sub), value: store.get(s), onChanged: (v) => store.set(s, v));
    final top = store.get(S.controlsPosition) == ControlsPosition.top, curved = store.get(S.progressStyle) == ProgressStyle.curved;
    return [
      // ---------------- Look & feel
      const SectionHeader('Appearance', icon: Icons.palette_outlined),
      ChoiceRow<Language>(
        label: 'Language',
        value: store.get(S.language),
        options: [for (final l in Language.values) (l, l.label)],
        onChanged: (v) => store.set(S.language, v),
      ),
      PictureChoice<ThemeMode>(
        label: 'Mode',
        value: store.get(S.themeMode),
        options: [
          (ThemeMode.system, 'System', themeSketch(store.get(S.darkStyle), split: true)),
          (ThemeMode.dark, 'Dark', themeSketch(store.get(S.darkStyle))),
          (ThemeMode.light, 'Light', themeSketch(null)),
        ],
        onChanged: (v) => store.set(S.themeMode, v),
      ),
      PictureChoice<DarkStyle>(
        label: 'Dark style',
        value: store.get(S.darkStyle),
        options: [
          (DarkStyle.plum, 'Plum', themeSketch(DarkStyle.plum)),
          (DarkStyle.oled, 'OLED black', themeSketch(DarkStyle.oled)),
          (DarkStyle.contrast, 'High contrast', themeSketch(DarkStyle.contrast)),
        ],
        onChanged: (v) => store.set(S.darkStyle, v),
      ),
      if (store.get(S.darkStyle) == DarkStyle.plum) ...[
        PictureChoice<Backdrop>(
          label: 'Dark background',
          value: store.get(S.backdrop),
          options: [
            for (final b in Backdrop.values)
              (
                b,
                b == Backdrop.flat ? 'Flat' : b.name[0].toUpperCase() + b.name.substring(1),
                BackdropSketch(b, angle: store.get(S.backdropAngle), glow: store.get(S.backdropGlow)),
              ),
          ],
          onChanged: (v) => store.set(S.backdrop, v),
        ),
        if (store.get(S.backdrop) != Backdrop.flat) ...[
          SliderRow(
            label: 'Gradient angle',
            value: store.get(S.backdropAngle),
            min: 0,
            max: 360,
            divisions: 24,
            fallback: 180,
            format: (v) => '${v.round()}°',
            onChanged: (v) => store.set(S.backdropAngle, v),
          ),
          SliderRow(
            label: 'Glow',
            value: store.get(S.backdropGlow),
            min: 0,
            max: 0.4,
            divisions: 20,
            fallback: 0.16,
            format: (v) => '${(v / 0.4 * 100).round()}%',
            onChanged: (v) => store.set(S.backdropGlow, v),
          ),
        ],
      ],
      ChoiceRow<Doodle>(
        label: 'Doodles',
        value: store.get(S.doodle),
        options: const [(Doodle.off, 'Off'), (Doodle.media, 'Media'), (Doodle.shapes, 'Shapes')],
        onChanged: (v) => store.set(S.doodle, v),
      ),
      if (store.get(S.doodle) != Doodle.off)
        SliderRow(
          label: 'Doodle strength',
          value: store.get(S.doodleStrength),
          min: 0.02,
          max: 0.25,
          divisions: 23,
          fallback: 0.08,
          format: (v) => '${(v / 0.25 * 100).round()}%',
          onChanged: (v) => store.set(S.doodleStrength, v),
        ),
      const ListTile(title: Text('Accent colour'), subtitle: Text('Buttons, progress, highlights. Pick a preset or any colour.')),
      ColorChooser(value: Color(store.get(S.accent)), presets: Tokens.accents, onChanged: (c) => store.set(S.accent, c.toARGB32())),
      SliderRow(
        label: 'Text size',
        value: store.get(S.uiScale),
        min: 0.85,
        max: 1.3,
        divisions: 9,
        fallback: 1,
        format: pct,
        onChanged: (v) => store.set(S.uiScale, v),
      ),
      ChoiceRow<Motion>(
        label: 'Animations',
        value: store.get(S.motion),
        options: const [(Motion.smooth, 'Smooth'), (Motion.reduced, 'Reduced')],
        onChanged: (v) => store.set(S.motion, v),
      ),

      const SectionHeader('Player controls', icon: Icons.tune_rounded),
      ChoiceRow<PanelLook>(
        label: 'Panel look',
        detail: 'What the controls sit on over the picture. Glass, Frosted and Dark glass have an opacity you can set.',
        value: store.get(S.panelLook),
        options: const [
          (PanelLook.glass, 'Glass'),
          (PanelLook.frosted, 'Frosted'),
          (PanelLook.clear, 'Clear'),
          (PanelLook.dark, 'Dark glass'),
          (PanelLook.solid, 'Solid'),
          (PanelLook.darkSolid, 'Dark solid'),
        ],
        onChanged: (v) => store.set(S.panelLook, v),
      ),
      if (store.get(S.panelLook) case PanelLook.frosted)
        SliderRow(
          label: 'Panel opacity',
          value: store.get(S.frost),
          min: 0.05,
          max: 0.9,
          divisions: 85,
          fallback: S.frost.fallback,
          format: pct,
          preview: PanelPreview(store),
          onChanged: (v) => store.set(S.frost, v),
        )
      else if (store.get(S.panelLook) case PanelLook.glass || PanelLook.dark)
        SliderRow(
          label: 'Panel opacity',
          value: store.get(S.glass),
          min: 0.3,
          max: 1,
          divisions: 14,
          fallback: S.glass.fallback,
          format: pct,
          preview: PanelPreview(store),
          onChanged: (v) => store.set(S.glass, v),
        ),
      toggle(S.blur, 'Frosted blur behind panels', 'Turn off on slower phones'),
      SliderRow(
        label: 'Corner roundness',
        value: store.get(S.radius),
        min: 0,
        max: 28,
        divisions: 14,
        fallback: 18,
        format: (v) => '${v.round()}',
        onChanged: (v) => store.set(S.radius, v),
      ),
      SliderRow(
        label: 'Button size',
        value: store.get(S.iconSize),
        min: 20,
        max: 32,
        divisions: 6,
        fallback: 24,
        format: (v) => '${v.round()}',
        onChanged: (v) => store.set(S.iconSize, v),
      ),
      PictureChoice<ProgressStyle>(
        label: 'Progress bar',
        value: store.get(S.progressStyle),
        options: [
          (ProgressStyle.straight, 'Straight', PlayerSketch(layout: store.get(S.barLayout))),
          (ProgressStyle.curved, 'Curved', PlayerSketch(layout: store.get(S.barLayout), curved: true)),
        ],
        onChanged: (v) => store.set(S.progressStyle, v),
      ),
      SliderRow(
        label: 'Progress bar thickness',
        value: store.get(S.timeline),
        min: 2,
        max: 10,
        divisions: 8,
        fallback: 4,
        format: (v) => '${v.round()}',
        onChanged: (v) => store.set(S.timeline, v),
      ),
      PictureChoice<BarLayout>(
        label: 'Play controls',
        value: store.get(S.barLayout),
        options: [
          for (final (l, name) in const [
            (BarLayout.classic, 'Classic'),
            (BarLayout.floating, 'Floating'),
            (BarLayout.stacked, 'Stacked'),
            (BarLayout.centre, 'Centre'),
            (BarLayout.video, 'Video site'),
            (BarLayout.rail, 'Side rail'),
            (BarLayout.free, 'Free'),
            (BarLayout.studio, 'Studio'),
          ])
            (l, name, PlayerSketch(layout: l, top: top, curved: curved)),
        ],
        onChanged: (v) => store.set(S.barLayout, v),
      ),
      if (store.get(S.barLayout) == BarLayout.rail) toggle(S.railLeft, 'Side rail on the left'),
      if (store.get(S.barLayout) == BarLayout.free)
        const Note('In the player, open More and tap "Arrange the controls" to drag them anywhere.')
      else if (store.get(S.barLayout) == BarLayout.studio)
        const Note('Studio needs a large screen: the list, an inspector and a wide timeline around the picture. On small screens it looks like Stacked.'),
      ListTile(
        leading: const Icon(Icons.dashboard_customize_outlined),
        title: const Text('Player buttons'),
        subtitle: const Text('Which buttons the panel has, and their order'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => showPanel<void>(context, (_) => PlayerButtonsList(store: store)),
      ),
      ListTile(
        leading: const Icon(Icons.bookmark_border_rounded),
        title: const Text('Saved layouts'),
        subtitle: Text(store.layouts.isEmpty ? 'Keep the controls as they are now, under a name' : store.layouts.keys.join(', ')),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => _layouts(context),
      ),
      PictureChoice<ControlsPosition>(
        label: 'Control panel',
        value: store.get(S.controlsPosition),
        options: [
          (ControlsPosition.bottom, 'Bottom', PlayerSketch(layout: store.get(S.barLayout), curved: curved)),
          (ControlsPosition.top, 'Top', PlayerSketch(layout: store.get(S.barLayout), top: true, curved: curved)),
        ],
        onChanged: (v) => store.set(S.controlsPosition, v),
      ),
      ChoiceRow<int>(
        label: 'Hide controls after',
        value: store.get(S.autoHide),
        options: const [(2, '2 s'), (3, '3 s'), (5, '5 s'), (8, '8 s'), (0, 'Never')],
        onChanged: (v) => store.set(S.autoHide, v),
      ),
      ChoiceRow<TimeDisplay>(
        label: 'Time on the right',
        value: store.get(S.timeDisplay),
        options: const [(TimeDisplay.total, 'Total length'), (TimeDisplay.remaining, 'Time left')],
        onChanged: (v) => store.set(S.timeDisplay, v),
      ),
      toggle(S.sideSliders, 'Volume & brightness sliders', 'Shown at the screen edges with the controls'),
      toggle(S.screenshotAsk, 'Ask where to save pictures', 'Off: a screenshot goes straight into Pictures/ShowBo. On: you choose the place each time.'),
      toggle(S.screenshotJpeg, 'Smaller screenshots (JPEG)', 'Off: lossless PNG, sharpest. On: JPEG, much smaller files.'),
      toggle(
        S.volumeBoost,
        'Volume up to 200%',
        'Lets the volume go past the maximum for quiet videos. Loud sound can distort and hurt your ears, so turn it up slowly.',
      ),
      ChoiceRow<SkipAnimation>(
        label: 'Skip animation',
        value: store.get(S.skipAnimation),
        options: const [
          (SkipAnimation.ripple, 'Ripple'),
          (SkipAnimation.arrows, 'Arrows'),
          (SkipAnimation.pulse, 'Pulse'),
          (SkipAnimation.simple, 'Simple'),
          (SkipAnimation.off, 'Off'),
        ],
        onChanged: (v) => store.set(S.skipAnimation, v),
      ),
      Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(onPressed: () => store.reset(S.look), icon: const Icon(Icons.restart_alt_rounded), label: const Text('Restore default look')),
      ),

      // ---------------- Playback
      const SectionHeader('Playback', icon: Icons.play_circle_outline_rounded),
      toggle(S.resume, 'Continue where you left off', 'Every video, in folders and groups'),
      toggle(S.autoplayNext, 'Play the next video automatically', 'Next in the same folder or group'),
      ChoiceRow<LoopMode>(
        label: 'Repeat videos',
        value: store.get(S.videoRepeat),
        options: const [(LoopMode.off, 'Off'), (LoopMode.one, 'The same video'), (LoopMode.all, 'The whole folder or group')],
        onChanged: (v) => store.set(S.videoRepeat, v),
      ),
      if (!Device.isDesktop) ...[
        toggle(S.backgroundPlay, 'Keep videos playing in the background', 'The sound goes on when you leave ShowBo or lock the phone'),
        toggle(S.pipOnLeave, 'Small window when leaving', 'A playing video shrinks to a small window over other apps instead of stopping'),
      ],
      toggle(S.evenVolume, 'Even out loudness', 'Quiet talking up, loud scenes down. Starts a little after a video opens, once its sound has been measured'),
      ChoiceRow<int>(
        label: 'Skip step',
        value: store.get(S.skipSeconds),
        options: const [(5, '5 s'), (10, '10 s'), (15, '15 s'), (30, '30 s'), (60, '60 s')],
        onChanged: (v) => store.set(S.skipSeconds, v),
      ),
      SliderRow(
        label: 'Starting speed',
        value: store.get(S.defaultSpeed),
        min: minSpeed,
        max: maxSpeed,
        divisions: 75,
        fallback: 1,
        format: formatSpeed,
        onChanged: (v) => store.set(S.defaultSpeed, roundSpeed(v)),
      ),
      SliderRow(
        label: 'Speed while holding',
        value: store.get(S.holdSpeed),
        min: 1.25,
        max: maxSpeed,
        divisions: 55,
        fallback: 2,
        format: formatSpeed,
        onChanged: (v) => store.set(S.holdSpeed, roundSpeed(v)),
      ),
      toggle(S.askDeleteWhenDone, 'Offer to delete a video when it ends', 'Asks every time; nothing is deleted without your OK'),

      if (Device.isDesktop) ...[
        const SectionHeader('Mouse & keyboard', icon: Icons.mouse_outlined),
        toggle(
          S.gestures,
          'Mouse gestures',
          'Double-click for full screen. Hold the right half for fast playback. Drag sideways to seek, up or down for volume (and brightness on the left, where the screen allows)',
        ),
        ListTile(
          leading: const Icon(Icons.keyboard_outlined),
          title: const Text('Keyboard shortcuts'),
          subtitle: const Text('See and change every key. In the player, Ctrl+K searches all actions'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => showPanel<void>(context, (_) => ShortcutsList(store: store)),
        ),
      ] else ...[
        const SectionHeader('Screen & gestures', icon: Icons.screen_rotation_rounded),
        for (final (o, label, detail) in [
          (VideoOrientation.auto, 'Match the video', 'Wide videos open in landscape, tall ones in portrait'),
          (VideoOrientation.landscape, 'Always landscape', null),
          (VideoOrientation.portrait, 'Always portrait', null),
          (VideoOrientation.phone, 'Follow the phone', 'Uses your phone\'s auto-rotate setting'),
        ])
          RadioRow(label, store.get(S.orientation) == o, () => store.set(S.orientation, o), detail: detail),
        toggle(
          S.gestures,
          'Gestures',
          'Double-tap the sides to skip, the middle to pause. Hold the right side for fast playback. Swipe sideways to seek, up or down on the left for brightness and on the right for volume',
        ),
      ],

      if (Device.isDesktop || isWide(context)) ...[
        const SectionHeader('Desktop layout', icon: Icons.dashboard_customize_outlined),
        DesktopLayoutOptions(store: store, header: false),
      ],

      // ---------------- Sound & music
      const SectionHeader('Sound & music', icon: Icons.graphic_eq_rounded),
      ListTile(
        leading: const Icon(Icons.equalizer_rounded),
        title: const Text('Equalizer'),
        subtitle: Text(store.get(S.eqOn) ? '10 bands, 16 presets + yours, bass, treble, balance, width, mono' : 'Off'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => EqualizerSheet.show(context, store, () async {}), // applied when the next video or song opens
      ),
      ChoiceRow<VisualizerStyle>(
        label: 'Music visualizer',
        detail: 'Moves with the real sound of each song',
        value: store.get(S.visualizer),
        options: [for (final e in visualizerNames.entries) (e.key, e.value)],
        onChanged: (v) => store.set(S.visualizer, v),
      ),
      ChoiceRow<CoverShape>(
        label: 'Cover shape',
        detail: 'The picture in the middle of Now playing',
        value: store.get(S.coverShape),
        options: [for (final e in coverShapeNames.entries) (e.key, e.value)],
        onChanged: (v) => store.set(S.coverShape, v),
      ),
      ChoiceRow<MusicBackdrop>(
        label: 'Song background',
        detail: 'Behind the visualizer in Now playing',
        value: store.get(S.musicBackdrop),
        options: [for (final e in musicBackdropNames.entries) (e.key, e.value)],
        onChanged: (v) => store.set(S.musicBackdrop, v),
      ),
      if (store.get(S.musicBackdrop) == MusicBackdrop.picture)
        ListTile(
          leading: const Icon(Icons.image_outlined),
          title: const Text('Choose a picture'),
          subtitle: Text(
            store.get(S.musicBackdropPicture).isEmpty
                ? 'None chosen yet: the blurred cover shows instead'
                : 'A copy is kept inside ShowBo; your original is not touched',
          ),
          onTap: () => _pickMusicPicture(context),
        ),
      SwitchListTile(
        title: const Text('Use my accent colour'),
        subtitle: const Text('Paint every visualizer in your accent colour instead of its own'),
        value: store.get(S.visualizerAccent),
        onChanged: (v) => store.set(S.visualizerAccent, v),
      ),
      toggle(S.lightEffects, 'Light effects', 'Simpler glow at 30 frames a second, smoother on slower phones'),
      SliderRow(
        label: 'Visualizer intensity',
        value: store.get(S.visualizerIntensity),
        min: 0.4,
        max: 2,
        divisions: 16,
        fallback: 1,
        format: pct,
        onChanged: (v) => store.set(S.visualizerIntensity, v),
      ),

      // ---------------- Subtitles
      const SectionHeader('Subtitles', icon: Icons.closed_caption_outlined),
      _SubtitlePreview(store: store),
      PictureChoice<SubtitleFont>(
        label: 'Font',
        value: store.get(S.subtitleFont),
        options: [
          for (final f in SubtitleFont.values)
            (
              f,
              f.label,
              Center(
                child: Text('Aa Bb', style: TextStyle(fontSize: 26, fontFamily: f.family)),
              ),
            ),
        ],
        onChanged: (v) => store.set(S.subtitleFont, v),
      ),
      SliderRow(
        label: 'Size',
        value: store.get(S.subtitleScale),
        min: 0.5,
        max: 2.5,
        divisions: 20,
        fallback: 1,
        format: pct,
        onChanged: (v) => store.set(S.subtitleScale, v),
      ),
      const ListTile(title: Text('Colour')),
      ColorChooser(value: Color(store.get(S.subtitleColor)), presets: Tokens.subtitleColors, onChanged: (c) => store.set(S.subtitleColor, c.toARGB32())),
      SliderRow(
        label: 'Background',
        value: store.get(S.subtitleBg),
        min: 0,
        max: 1,
        divisions: 20,
        fallback: 0.55,
        format: pct,
        onChanged: (v) => store.set(S.subtitleBg, v),
      ),
      SliderRow(
        label: 'Height from bottom',
        value: store.get(S.subtitleLift),
        min: 0,
        max: 85,
        divisions: 85,
        fallback: 4,
        format: (v) => '${v.round()}%',
        onChanged: (v) => store.set(S.subtitleLift, v),
      ),
      toggle(S.subtitleBold, 'Bold text'),
      toggle(S.styledSubs, "Subtitles' own style", 'ASS subtitles keep the colours, fonts and places their maker gave them'),
      if (!Device.isDesktop)
        ListTile(
          leading: const Icon(Icons.folder_open_rounded),
          title: const Text('Folders with subtitle files'),
          subtitle: const Text('Android hides subtitle files from players. Allow a folder once, and files named like the video load by themselves'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => showPanel<void>(context, (_) => const SubtitleFolders()),
        ),

      // ---------------- Privacy
      const SectionHeader('Privacy', icon: Icons.shield_outlined),
      const ListTile(
        leading: Icon(Icons.wifi_off_rounded),
        title: Text('No internet access'),
        subtitle: Text('ShowBo has no permission to go online. Your history and groups leave this device only in a backup file you save yourself.'),
      ),
      toggle(S.history, 'Remember what I watch', 'Off = private mode: no progress, watched marks or choices like speed are saved'),
      ListTile(
        leading: const Icon(Icons.history_toggle_off_rounded),
        title: const Text('Clear watch history'),
        subtitle: const Text('Forget progress, watched marks and choices like speed. Groups are kept.'),
        onTap: () async {
          if (await confirm(context, 'Clear watch history?', 'Every video will start from the beginning and lose its watched mark.', 'Clear')) {
            store.clearHistory();
          }
        },
      ),
      if (library != null) ...[
        ListTile(
          leading: const Icon(Icons.folder_off_outlined),
          title: const Text('Hidden folders'),
          subtitle: Text(store.hiddenFolders.isEmpty ? 'None' : '${store.hiddenFolders.length}'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => _hiddenFolders(context),
        ),
        ListTile(
          leading: const Icon(Icons.lock_outline_rounded),
          title: const Text('Locked videos'),
          subtitle: const Text("Opens with this device's own lock: PIN, fingerprint or face"),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => LockedVideos.open(context, library!),
        ),
        const SectionHeader('Backup', icon: Icons.save_outlined),
        ListTile(
          leading: const Icon(Icons.save_alt_rounded),
          title: const Text('Save a backup'),
          subtitle: const Text('Settings, history, groups, playlists and bookmarks in one file. Not the videos themselves.'),
          onTap: () => _saveBackup(context),
        ),
        ListTile(
          leading: const Icon(Icons.settings_backup_restore_rounded),
          title: const Text('Restore a backup'),
          subtitle: const Text('From this or another device. Files with the same name and size are matched.'),
          onTap: () => _loadBackup(context),
        ),
      ],

      // ---------------- About
      const SectionHeader('About', icon: Icons.info_outline_rounded),
      Padding(
        padding: const EdgeInsets.fromLTRB(Tokens.pad * 1.5, Tokens.gap, Tokens.pad * 1.5, Tokens.pad * 2),
        child: DecoratedBox(
          decoration: BoxDecoration(color: t.colorScheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(ShowBoStyle.of(context).radius)),
          child: Padding(
            padding: const EdgeInsets.all(Tokens.pad * 1.5),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('ShowBo', style: t.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600, letterSpacing: -0.3)),
                _VersionTap(
                  store: store,
                  child: Text('Video Player · Version $appVersion', style: TextStyle(color: t.colorScheme.onSurfaceVariant)),
                ),
                const SizedBox(height: Tokens.pad),
                Text(
                  'A private media player. Everything stays on your device: no internet, no ads, no tracking.',
                  style: t.textTheme.bodyMedium?.copyWith(height: 1.5, color: t.colorScheme.onSurface.withValues(alpha: 0.8)),
                ),
                const SizedBox(height: Tokens.pad * 1.5),
                _rule(t.colorScheme),
                const SizedBox(height: Tokens.pad),
                Text('CRAFTED BY', style: t.textTheme.labelSmall?.copyWith(letterSpacing: 1.6, color: t.colorScheme.onSurfaceVariant)),
                const SizedBox(height: 2),
                Text(
                  'SuBHo',
                  style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600, color: t.colorScheme.primary),
                ),
                const SizedBox(height: Tokens.gap),
                ActionChip(
                  avatar: const Icon(Icons.open_in_new_rounded, size: 16),
                  label: const Text('Instagram · @subho.dev_86'),
                  onPressed: () async {
                    // The only thing here that leaves the app: your browser opens the page, ShowBo sends nothing.
                    if (!await Device.openUrl('https://www.instagram.com/subho.dev_86/') && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No browser found to open the link.')));
                    }
                  },
                ),
              ],
            ),
          ),
        ),
      ),

      // ---------------- Developer (hidden until the version number is tapped 7 times)
      if (store.get(S.devMode)) ...[
        const SectionHeader('Developer', icon: Icons.code_rounded),
        const Note('For finding out why a file misbehaves. Auto and the normal values are what ShowBo uses otherwise. Nothing here leaves your device.'),
        toggle(S.devStats, 'Stats overlay', 'Codec, frame rate, bitrate, dropped frames, decoder and memory over the video, with a copy button'),
        ChoiceRow<DecodeMode>(
          label: 'Decoding',
          detail: 'From the next video. Auto tries again in software if a hardware decoder fails; software uses far more of the processor.',
          value: store.get(S.devDecoding),
          options: const [(DecodeMode.auto, 'Auto'), (DecodeMode.hardware, 'Hardware'), (DecodeMode.software, 'Software')],
          onChanged: (v) => store.set(S.devDecoding, v),
        ),
        ChoiceRow<double>(
          label: 'Read ahead',
          detail: 'How much of the file is read in advance. More rides out a slow disk; less saves memory.',
          value: store.get(S.devReadAhead),
          options: const [(16.0, '16 MB'), (32.0, '32 MB'), (64.0, '64 MB'), (128.0, '128 MB')],
          onChanged: (v) => store.set(S.devReadAhead, v),
        ),
        ChoiceRow<int>(
          label: 'Spare frames',
          detail: 'Frames the graphics decoder keeps ready. Fewer saves memory on 4K but can drop frames.',
          value: store.get(S.devSpareFrames),
          options: const [(0, 'Normal'), (2, '2'), (3, '3'), (4, '4'), (6, '6')],
          onChanged: (v) => store.set(S.devSpareFrames, v),
        ),
        toggle(S.devVerboseLog, 'Detailed engine log', 'Also keeps the engine\'s information messages. Applies the next time ShowBo starts'),
        if (engine != null)
          ListTile(
            leading: const Icon(Icons.receipt_long_outlined),
            title: const Text('Engine log'),
            subtitle: const Text('The latest messages from the player engine, kept in memory only'),
            onTap: () => _showLog(context),
          ),
        if (!Device.isDesktop)
          ListTile(
            leading: const Icon(Icons.history_rounded),
            title: const Text('Why ShowBo last closed'),
            subtitle: const Text('What Android recorded about the last few runs: a crash, running out of memory, or a normal close'),
            onTap: () => _showExits(context),
          ),
        ListTile(
          leading: const Icon(Icons.copy_rounded),
          title: const Text('Copy settings backup'),
          subtitle: const Text('Every setting as text, to keep or paste on another device. No videos or history.'),
          onTap: () {
            Clipboard.setData(ClipboardData(text: store.exportSettings()));
            _say(context, 'Settings copied');
          },
        ),
        ListTile(
          leading: const Icon(Icons.content_paste_rounded),
          title: const Text('Paste settings backup'),
          subtitle: const Text('Applies a backup you copied'),
          onTap: () async {
            final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
            final n = text == null ? null : store.importSettings(text);
            if (context.mounted) _say(context, n == null ? 'The clipboard does not hold a ShowBo settings backup' : 'Applied $n settings');
          },
        ),
        ListTile(
          leading: const Icon(Icons.restart_alt_rounded),
          title: const Text('Reset all settings'),
          subtitle: const Text('Back to how ShowBo first looked. Your videos, history and groups stay.'),
          onTap: () async {
            if (await confirm(context, 'Reset all settings?', 'Every option goes back to its normal value.', 'Reset')) {
              store.reset([
                for (final s in S.all)
                  if (s != S.devMode) s,
              ]);
            }
          },
        ),
        ListTile(
          leading: const Icon(Icons.visibility_off_outlined),
          title: const Text('Hide developer settings'),
          subtitle: const Text('Your choices here stop applying. Tap the version number 7 times to bring them back.'),
          onTap: () => store.set(S.devMode, false),
        ),
      ],
    ];
  }

  /// Phone: collapsible sections. Large screen: sections down the left, the chosen section on the right.
  Widget _layout(BuildContext context, List<Widget> children) => isWide(context)
      ? _SectionedSettings(bottomPadding: bottomPadding, children: children)
      : CategorySettings(
          bottomPadding: bottomPadding,
          children: children,
          pageBuilder: (title, names) => ListenableBuilder(
            listenable: store,
            builder: (context, _) {
              final all = _children(context), mine = <Widget>[];
              var on = false;
              for (final w in all) {
                if (w is SectionHeader) on = names.contains(w.text);
                if (on) mine.add(w);
              }
              return CategoryPage(title: title, children: mine);
            },
          ),
        );
}

/// The one thin line between settings rows, so every list and card has the same strength.
Widget _rule(ColorScheme cs, {double indent = 0}) => Divider(height: 1, indent: indent, color: cs.onSurface.withValues(alpha: .1));

/// The groups on the phone's settings home: what they're called, what's in them, and which sections they hold.
const _categories = <(String, IconData, String, List<String>)>[
  ('Look', Icons.palette_outlined, 'Theme, colours, layout', ['Appearance']),
  (
    'Player',
    Icons.play_circle_outline_rounded,
    'Controls, gestures, screen',
    ['Player controls', 'Playback', 'Mouse & keyboard', 'Screen & gestures', 'Desktop layout'],
  ),
  ('Sound and music', Icons.graphic_eq_rounded, 'Equalizer, volume, music screen', ['Sound & music']),
  ('Subtitles', Icons.closed_caption_outlined, 'Size, colour, position', ['Subtitles']),
  ('Privacy', Icons.shield_outlined, 'History, locked videos, backup', ['Privacy', 'Backup']),
  ('About', Icons.info_outline_rounded, 'Version, who made it', ['About']),
  ('Developer', Icons.code_rounded, 'For finding out why a file misbehaves', ['Developer']),
];

/// Each group's own colour, from the accent presets.
final _tints = <String, Color>{
  for (final (name, i) in const [('Look', 7), ('Player', 0), ('Sound and music', 4), ('Subtitles', 2), ('Privacy', 3), ('About', 5), ('Developer', 6)])
    name: Color(Tokens.accents[i]),
};

/// The picture beside a setting, chosen by a word in its name. Earlier words win.
const _rowIcons = <(String, IconData)>[
  ('font', Icons.font_download_outlined),
  ('screenshot', Icons.photo_camera_outlined),
  ('pictures', Icons.photo_camera_outlined),
  ('rotation', Icons.screen_rotation_outlined),
  ('volume', Icons.volume_up_outlined),
  ('gesture', Icons.swipe_outlined),
  ('play controls', Icons.play_circle_outline_rounded),
  ('progress', Icons.linear_scale_rounded),
  ('opacity', Icons.opacity_rounded),
  ('blur', Icons.blur_on_rounded),
  ('look', Icons.layers_outlined),
  ('corner', Icons.rounded_corner_rounded),
  ('button', Icons.radio_button_checked_rounded),
  ('glow', Icons.auto_awesome_rounded),
  ('gradient', Icons.gradient_rounded),
  ('background', Icons.wallpaper_rounded),
  ('doodle', Icons.draw_outlined),
  ('accent', Icons.palette_outlined),
  ('colour', Icons.palette_outlined),
  ('dark', Icons.dark_mode_outlined),
  ('mode', Icons.contrast_rounded),
  ('motion', Icons.animation_rounded),
  ('continue', Icons.restore_rounded),
  ('next', Icons.skip_next_rounded),
  ('skip', Icons.forward_10_rounded),
  ('speed', Icons.speed_rounded),
  ('equalizer', Icons.equalizer_rounded),
  ('cover', Icons.album_outlined),
  ('visual', Icons.graphic_eq_rounded),
  ('music', Icons.music_note_outlined),
  ('song', Icons.music_note_outlined),
  ('size', Icons.format_size_rounded),
  ('position', Icons.vertical_align_bottom_rounded),
  ('height from', Icons.vertical_align_bottom_rounded),
  ('bold', Icons.format_bold_rounded),
  ('watch', Icons.history_rounded),
];

Widget _rowIcon(String title, Color tint, ColorScheme cs) {
  final t = title.toLowerCase();
  final icon = _rowIcons.where((e) => t.contains(e.$1)).firstOrNull?.$2 ?? Icons.tune_rounded;
  return DecoratedBox(
    decoration: BoxDecoration(color: tint.withValues(alpha: .16), borderRadius: BorderRadius.circular(Tokens.radiusSm + 3)),
    child: SizedBox(width: 40, height: 40, child: Icon(icon, size: 21, color: Color.lerp(tint, cs.onSurface, .2))),
  );
}

/// A switch or plain row with its picture added, when it doesn't bring one of its own.
Widget _withIcon(Widget r, Color tint, ColorScheme cs) => switch (r) {
  SwitchListTile(secondary: null, title: Text(data: final title)) => SwitchListTile(
    secondary: _rowIcon(title, tint, cs),
    title: r.title,
    subtitle: r.subtitle,
    value: r.value,
    onChanged: r.onChanged,
  ),
  ListTile(leading: null, title: Text(data: final title)) => ListTile(
    leading: _rowIcon(title, tint, cs),
    title: r.title,
    subtitle: r.subtitle,
    trailing: r.trailing,
    onTap: r.onTap,
  ),
  _ => r,
};

/// The title a row shows, so the search box can find it.
String? _titleOf(Widget w) {
  String? text(Widget? t) => t is Text ? t.data : null;
  return switch (w) {
    SwitchListTile() => text(w.title),
    ListTile() => text(w.title),
    ChoiceRow() => w.label,
    PictureChoice() => w.label,
    SliderRow() => w.label,
    RadioRow() => w.label,
    _ => null,
  };
}

/// Phone: a short home (search and seven groups); each group opens its own page, with its sections folded under headers.
class CategorySettings extends StatefulWidget {
  const CategorySettings({super.key, required this.children, required this.pageBuilder, this.bottomPadding = 0});
  final List<Widget> children;
  final Widget Function(String title, List<String> sections) pageBuilder; // rebuilds with fresh rows when a setting changes
  final double bottomPadding;
  @override
  State<CategorySettings> createState() => _CategorySettingsState();
}

class _CategorySettingsState extends State<CategorySettings> {
  String _q = '';

  List<(SectionHeader, List<Widget>)> get _sections {
    final sections = <(SectionHeader, List<Widget>)>[];
    for (final w in widget.children) {
      if (w is SectionHeader) {
        sections.add((w, []));
      } else if (sections.isNotEmpty) {
        sections.last.$2.add(w);
      }
    }
    return sections;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context);
    final have = {for (final (h, _) in _sections) h.text};
    final q = _q.trim().toLowerCase();
    final hits = <Widget>[];
    if (q.isNotEmpty) {
      for (final (_, rows) in _sections) {
        for (final r in rows) {
          final title = _titleOf(r);
          if (title != null && (title.toLowerCase().contains(q) || tr(title).toLowerCase().contains(q))) hits.add(r);
        }
      }
    }
    return ListView(
      padding: EdgeInsets.only(top: Tokens.pad, bottom: widget.bottomPadding),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Tokens.pad),
          child: TextField(
            onChanged: (v) => setState(() => _q = v),
            decoration: InputDecoration(
              hintText: tr('Search settings'),
              prefixIcon: const Icon(Icons.search_rounded),
              filled: true,
              fillColor: cs.surfaceContainerHigh,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(Tokens.radiusSm * 2), borderSide: BorderSide.none),
              contentPadding: const EdgeInsets.symmetric(vertical: Tokens.pad),
            ),
          ),
        ),
        const SizedBox(height: Tokens.pad),
        if (q.isNotEmpty)
          if (hits.isEmpty) const Note('Nothing matches that.') else ...hits
        else
          for (final (i, (name, icon, sub, sections)) in _categories.where((c) => c.$4.any(have.contains)).indexed) ...[
            if (i > 0) _rule(cs, indent: Tokens.pad * 6.5),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: Tokens.gap),
              leading: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [_tints[name]!, Color.lerp(_tints[name], Tokens.plum, .35)!],
                  ),
                  borderRadius: BorderRadius.circular(Tokens.pad + 2),
                ),
                child: SizedBox(width: 46, height: 46, child: Icon(icon, size: 23, color: Colors.white)),
              ),
              title: Text(name, style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
              subtitle: Text(name == 'About' ? 'Version $appVersion' : sub),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => widget.pageBuilder(name, sections))),
            ),
          ],
      ],
    );
  }
}

/// One group's page: each section is a small heading over full-width rows; pickers and sliders drop down in place. Rows that don't fit the screen fold under "More options".
class CategoryPage extends StatefulWidget {
  const CategoryPage({super.key, required this.title, required this.children});
  final String title;
  final List<Widget> children; // the group's sections: headers and their rows
  @override
  State<CategoryPage> createState() => _CategoryPageState();
}

class _CategoryPageState extends State<CategoryPage> {
  static const _rowHeight = 72.0, _chrome = 170.0; // a closed drop-down, and the app bar plus heading above the rows
  static const _everyday = {
    'Play controls',
    'Panel look',
    'Panel opacity',
    'Volume & brightness sliders',
    'Volume up to 200%',
    'Gestures',
    'Rotation',
    'Ask where to save pictures',
    'Smaller screenshots (JPEG)',
    'Remember what I watch',
    'Equalizer',
    'Use my accent colour',
  };
  static const _never = {'Privacy', 'Backup', 'About', 'Developer'}; // short or tool-like sections show every row
  final _open = <String>{};

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context);
    final sections = <(SectionHeader, List<Widget>)>[];
    for (final w in widget.children) {
      if (w is SectionHeader) {
        sections.add((w, []));
      } else if (sections.isNotEmpty) {
        sections.last.$2.add(w);
      }
    }
    final st = ShowBoStyle.of(context);
    final tint = _tints[widget.title] ?? cs.primary, accent = Color.lerp(tint, cs.onSurface, .2)!;
    final bold = t.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600);
    // A picker or slider becomes "name, what it is now" and drops down in place when tapped.
    Widget drop(String section, String title, String? now, List<Widget> body) => ExpansionTile(
      key: PageStorageKey('$section/$title'),
      leading: _rowIcon(title, tint, cs),
      title: Text(title),
      subtitle: now == null
          ? null
          : Text(
              now,
              style: TextStyle(color: accent, fontWeight: FontWeight.w600),
            ),
      backgroundColor: cs.onSurface.withValues(alpha: .04),
      shape: const Border(),
      collapsedShape: const Border(),
      expansionAnimationStyle: st.animate
          ? const AnimationStyle(curve: Curves.easeInOutCubic, duration: Duration(milliseconds: 260))
          : AnimationStyle.noAnimation,
      children: [
        PageStorage(
          bucket: PageStorageBucket(),
          child: Unlabelled(child: Column(children: body)),
        ),
      ], // own storage: the tile's open flag must not reach the scrollers inside
    );
    String? nowOf(Widget w) {
      final d = w as dynamic;
      final o = (d.options as List).where((o) => (o as dynamic).$1 == d.value);
      return o.isEmpty ? null : (o.first as dynamic).$2 as String;
    }

    // The rows of a section as (row, everyday, starts a new setting); consecutive radio buttons (rotation) become one drop-down.
    List<(Widget, bool, bool)> tiles(String section, List<Widget> rows) {
      final out = <(Widget, bool, bool)>[];
      for (var i = 0; i < rows.length; i++) {
        final r = rows[i], title = _titleOf(r);
        if (r is RadioRow) {
          final group = <RadioRow>[];
          while (i < rows.length && rows[i] is RadioRow) {
            group.add(rows[i++] as RadioRow);
          }
          i--;
          final name = group.any((g) => g.label == 'Match the video') ? 'Rotation' : group.first.label;
          out.add((drop(section, name, group.where((g) => g.selected).firstOrNull?.label, group), _everyday.contains(name), true));
        } else if (r is ChoiceRow || r is PictureChoice || r is SliderRow) {
          final now = r is SliderRow ? r.format(r.value) : nowOf(r);
          out.add((drop(section, title!, now, [r]), _everyday.contains(title), true));
        } else {
          out.add((r, title != null && _everyday.contains(title), title != null));
        }
      }
      return out;
    }

    return PageScaffold(
      appBar: AppBar(),
      body: SliderTheme(
        data: Theme.of(context).sliderTheme.copyWith(
          trackHeight: 8,
          activeTrackColor: tint,
          thumbColor: Colors.white,
          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 11, elevation: 3),
          overlayColor: tint.withValues(alpha: .18),
        ),
        child: ListTileTheme.merge(
          titleTextStyle: bold,
          child: ListView(
            padding: const EdgeInsets.only(bottom: Tokens.pad * 3),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, Tokens.pad),
                child: Text(widget.title, style: t.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -.5)),
              ),
              for (final (h, rows) in sections) ...[
                if (sections.length > 1)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, Tokens.pad * 1.5, 16, Tokens.gap),
                    child: Row(
                      children: [
                        Text(
                          tr(h.text).toUpperCase(),
                          style: t.textTheme.labelSmall?.copyWith(letterSpacing: 1.6, fontWeight: FontWeight.w700, color: accent),
                        ),
                        const SizedBox(width: Tokens.pad),
                        Expanded(child: _rule(cs)),
                      ],
                    ),
                  ),
                if (sections.length == 1) const SizedBox(height: Tokens.gap),
                Builder(
                  builder: (context) {
                    final all = _never.contains(h.text) ? [for (final r in rows) (r, true, _titleOf(r) != null)] : tiles(h.text, rows);
                    final main = all.where((e) => e.$2).toList(), rest = all.where((e) => !e.$2).toList();
                    // Fold only what doesn't fit the screen: fill it first, everyday settings at the top.
                    final fits = ((MediaQuery.sizeOf(context).height - _chrome) / _rowHeight).floor().clamp(4, all.length + 4);
                    final ordered = [...main, ...rest], cut = ordered.length <= fits + 1 ? ordered.length : fits;
                    final first = ordered.take(cut).toList(), more = ordered.skip(cut).toList();
                    final open = _open.contains(h.text), fold = more.isNotEmpty;
                    final shown = [...first, if (open) ...more];
                    return AnimatedSize(
                      duration: st.fade,
                      curve: Curves.easeInOutCubic,
                      alignment: Alignment.topCenter,
                      child: Column(
                        children: [
                          for (final (i, e) in shown.indexed) ...[if (i > 0 && e.$3) _rule(cs, indent: Tokens.pad * 6), _withIcon(e.$1, tint, cs)],
                          if (fold) ...[
                            if (shown.isNotEmpty) _rule(cs),
                            ListTile(
                              leading: SizedBox(width: 40, child: Icon(Icons.more_horiz_rounded, color: cs.onSurfaceVariant)),
                              title: Text(open ? 'Fewer options' : 'More options'),
                              subtitle: open ? null : Text('${more.length} more'),
                              trailing: Icon(open ? Icons.expand_less_rounded : Icons.expand_more_rounded),
                              onTap: () => setState(() => open ? _open.remove(h.text) : _open.add(h.text)),
                            ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Each section is a header that folds its rows away. Opened, a section shows exactly the rows it always had.
/// Which sections are open is kept while the app runs, so changing a setting doesn't fold the list shut.
class CollapsibleSettings extends StatefulWidget {
  const CollapsibleSettings({super.key, required this.children, this.bottomPadding = 0});
  final List<Widget> children;
  final double bottomPadding;
  @visibleForTesting
  static final openSections = <String>{};
  @override
  State<CollapsibleSettings> createState() => _CollapsibleSettingsState();
}

class _CollapsibleSettingsState extends State<CollapsibleSettings> {
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final sections = <(SectionHeader, List<Widget>)>[];
    for (final w in widget.children) {
      if (w is SectionHeader) {
        sections.add((w, []));
      } else if (sections.isNotEmpty) {
        sections.last.$2.add(w);
      }
    }
    return ListView(
      padding: EdgeInsets.only(bottom: widget.bottomPadding),
      children: [
        for (final (h, rows) in sections) ...[
          InkWell(
            onTap: () => setState(
              () => CollapsibleSettings.openSections.contains(h.text)
                  ? CollapsibleSettings.openSections.remove(h.text)
                  : CollapsibleSettings.openSections.add(h.text),
            ),
            child: Row(
              children: [
                Expanded(child: h),
                Padding(
                  padding: const EdgeInsets.only(right: Tokens.pad * 2),
                  child: Icon(
                    CollapsibleSettings.openSections.contains(h.text) ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (CollapsibleSettings.openSections.contains(h.text)) ...rows,
        ],
      ],
    );
  }
}

class _SectionedSettings extends StatefulWidget {
  const _SectionedSettings({required this.children, required this.bottomPadding});
  final List<Widget> children;
  final double bottomPadding;
  @override
  State<_SectionedSettings> createState() => _SectionedSettingsState();
}

class _SectionedSettingsState extends State<_SectionedSettings> {
  int _at = 0;

  /// A section's colour is that of the group it belongs to on the phone.
  static Color _tintOf(String section) => _tints[_categories.firstWhere((c) => c.$4.contains(section), orElse: () => _categories.first).$1]!;

  /// The section's rows as cards: each setting with whatever belongs under it (swatches, notes, the rest of its radio buttons).
  static List<(List<Widget>, double)> _cards(List<Widget> rows) {
    final out = <(List<Widget>, double)>[];
    for (final r in rows) {
      final title = _titleOf(r);
      final joins = out.isNotEmpty && ((title == null && r is! DesktopLayoutOptions) || (r is RadioRow && out.last.$1.last is RadioRow));
      // A rough height, only to keep the two columns about even.
      final h = switch (r) {
        PictureChoice() => 190.0,
        ChoiceRow() => 60.0 + 52 * r.options.length,
        SliderRow() => 100.0,
        DesktopLayoutOptions() => 620.0,
        RadioRow() => 56.0,
        _ => 76.0,
      };
      if (joins) {
        out.last = (out.last.$1..add(r), out.last.$2 + h);
      } else {
        out.add(([r], h));
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context), st = ShowBoStyle.of(context);
    final sections = <(SectionHeader, List<Widget>)>[];
    for (final w in widget.children) {
      if (w is SectionHeader) {
        sections.add((w, []));
      } else if (sections.isNotEmpty) {
        sections.last.$2.add(w);
      }
    }
    if (sections.isEmpty) return ListView(children: widget.children);
    final at = _at.clamp(0, sections.length - 1);
    final (header, rows) = sections[at];
    final tint = _tintOf(header.text);
    Widget card((List<Widget>, double) c) => Padding(
      padding: const EdgeInsets.only(bottom: Tokens.pad),
      child: Material(
        color: cs.surfaceContainerHigh.withValues(alpha: .86), // a little of the page background shows through
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(st.radius),
          side: BorderSide(color: cs.onSurface.withValues(alpha: .07)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: Tokens.gap),
          child: Column(children: [for (final r in c.$1) _withIcon(r, tint, cs)]),
        ),
      ),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 260,
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: Tokens.pad),
            children: [
              for (final (i, (h, _)) in sections.indexed)
                Padding(
                  padding: const EdgeInsets.only(bottom: Tokens.gap / 2),
                  child: ListTile(
                    selected: i == at,
                    selectedColor: cs.onSurface,
                    selectedTileColor: _tintOf(h.text).withValues(alpha: 0.18),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Tokens.radiusSm + 3)),
                    leading: DecoratedBox(
                      decoration: BoxDecoration(
                        color: _tintOf(h.text).withValues(alpha: i == at ? 1 : .16),
                        borderRadius: BorderRadius.circular(Tokens.radiusSm),
                      ),
                      child: SizedBox(
                        width: 32,
                        height: 32,
                        child: Icon(h.icon ?? Icons.tune_rounded, size: 18, color: i == at ? Tokens.plum : _tintOf(h.text)),
                      ),
                    ),
                    title: Text(h.text, style: TextStyle(fontWeight: i == at ? FontWeight.w700 : FontWeight.w500)),
                    onTap: () => setState(() => _at = i),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              final cards = _cards(rows), two = box.maxWidth >= 860 && cards.length > 1;
              final columns = [<Widget>[], <Widget>[]], heights = [0.0, 0.0];
              for (final c in cards) {
                final i = two && heights[1] < heights[0] ? 1 : 0;
                columns[i].add(card(c));
                heights[i] += c.$2;
              }
              return ListView(
                key: ValueKey(at),
                padding: EdgeInsets.fromLTRB(Tokens.pad, 0, Tokens.pad * 2, widget.bottomPadding + Tokens.pad),
                children: [
                  Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1400),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(bottom: Tokens.pad),
                            child: Text(header.text, style: t.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
                          ),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(child: Column(children: columns[0])),
                              if (two) ...[const SizedBox(width: Tokens.pad), Expanded(child: Column(children: columns[1]))],
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Large screens: how the sidebar and video grid look. Also opened by right-clicking the sidebar.
class DesktopLayoutOptions extends StatelessWidget {
  const DesktopLayoutOptions({super.key, required this.store, this.header = true});
  final AppStore store;
  final bool header; // off inside Settings, which gives it a section of its own

  static const _all = {
    'home': (Icons.home_rounded, 'Home'),
    'folders': (Icons.folder_rounded, 'Folders'),
    'videos': (Icons.video_library_rounded, 'Videos'),
    'music': (Icons.library_music_rounded, 'Music'),
    'groups': (Icons.bookmarks_rounded, 'Groups'),
  };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      final shown = [
        for (final k in store.get(S.deskSections).split(','))
          if (_all.containsKey(k)) k,
      ];
      final order = [
        ...shown,
        for (final k in _all.keys)
          if (!shown.contains(k)) k,
      ];
      void save(List<String> order, Set<String> on) => store.set(S.deskSections, order.where(on.contains).join(','));
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (header) const SectionHeader('Desktop layout', icon: Icons.dashboard_customize_outlined),
          SwitchListTile(title: const Text('Sidebar on the right'), value: store.get(S.deskSidebarRight), onChanged: (v) => store.set(S.deskSidebarRight, v)),
          SwitchListTile(
            title: const Text('Compact sidebar'),
            subtitle: const Text('Icons only, more room for videos'),
            value: store.get(S.deskCompact),
            onChanged: (v) => store.set(S.deskCompact, v),
          ),
          PictureChoice<TileSize>(
            label: 'Thumbnail size',
            value: store.get(S.deskTile),
            options: [
              for (final (t, name) in const [(TileSize.small, 'Small'), (TileSize.medium, 'Medium'), (TileSize.large, 'Large')]) (t, name, TileSketch(t)),
            ],
            onChanged: (v) => store.set(S.deskTile, v),
          ),
          const ListTile(title: Text('Sidebar sections'), subtitle: Text('Tick the ones to show; drag to reorder. Settings is always at the foot.')),
          ReorderableListView(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            onReorderItem: (from, to) {
              final next = [...order];
              next.insert(to, next.removeAt(from));
              save(next, shown.toSet());
            },
            children: [
              for (final (i, k) in order.indexed)
                CheckboxListTile(
                  key: ValueKey(k),
                  controlAffinity: ListTileControlAffinity.leading,
                  value: shown.contains(k),
                  // At least one section stays, so the sidebar is never empty.
                  onChanged: shown.length == 1 && shown.contains(k) ? null : (v) => save(order, v! ? ({...shown, k}) : ({...shown}..remove(k))),
                  title: Row(
                    children: [
                      Icon(_all[k]!.$1, size: 20),
                      const SizedBox(width: Tokens.pad),
                      Text(_all[k]!.$2),
                    ],
                  ),
                  secondary: ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_indicator_rounded)),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.all(Tokens.pad),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => store.reset(S.desktop),
                icon: const Icon(Icons.restart_alt_rounded),
                label: const Text('Reset desktop layout'),
              ),
            ),
          ),
        ],
      );
    },
  );
}

class _SubtitlePreview extends StatelessWidget {
  const _SubtitlePreview({required this.store});
  final AppStore store;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: Tokens.pad * 2, vertical: Tokens.gap),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(ShowBoStyle.of(context).radius),
      child: Container(
        height: 120,
        color: const Color(0xFF2A3A4A),
        alignment: Alignment(0, 0.8 - store.get(S.subtitleLift) / 85 * 1.6),
        child: Text(
          'This is how subtitles look',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 16 * store.get(S.subtitleScale),
            fontFamily: store.get(S.subtitleFont).family,
            color: Color(store.get(S.subtitleColor)),
            fontWeight: store.get(S.subtitleBold) ? FontWeight.w700 : FontWeight.normal,
            backgroundColor: Color.fromRGBO(0, 0, 0, store.get(S.subtitleBg)),
          ),
        ),
      ),
    ),
  );
}

void _say(BuildContext context, String text) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text)));

/// Tapping the version number seven times turns the developer settings on, like Android's build number.
class _VersionTap extends StatefulWidget {
  const _VersionTap({required this.store, required this.child});
  final AppStore store;
  final Widget child;
  @override
  State<_VersionTap> createState() => _VersionTapState();
}

class _VersionTapState extends State<_VersionTap> {
  int _taps = 0;

  void _tap() {
    if (widget.store.get(S.devMode)) return _say(context, 'Developer settings are on. They are at the bottom of Settings.');
    _taps++;
    final left = 7 - _taps;
    if (left <= 0) {
      widget.store.set(S.devMode, true);
      _say(context, 'Developer settings are on. They are at the bottom of Settings.');
    } else if (left <= 3) {
      _say(context, left == 1 ? '1 more tap to turn on developer settings' : '$left more taps to turn on developer settings');
    }
  }

  @override
  Widget build(BuildContext context) => GestureDetector(behavior: HitTestBehavior.opaque, onTap: _tap, child: widget.child);
}
