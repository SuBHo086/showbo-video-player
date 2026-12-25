import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:showbo/engine/loudness.dart';
import 'package:showbo/engine/playback_engine.dart';
import 'package:showbo/engine/sleep_timer.dart';
import 'package:showbo/library/library.dart';
import 'package:showbo/platform/device.dart';
import 'package:showbo/store/app_store.dart';
import 'package:showbo/ui/player_actions.dart';
import 'package:showbo/ui/player_layouts.dart';
import 'package:showbo/ui/player_screen.dart';
import 'package:showbo/ui/tokens.dart';

import 'fake_engine_bits.dart';

class _Engine extends ChangeNotifier with EngineBits implements PlaybackEngine {
  @override
  final ValueNotifier<Duration> position = ValueNotifier(Duration.zero);
  @override
  Duration duration = const Duration(minutes: 10);
  @override
  bool playing = true, buffering = false, completed = false, muted = false;
  @override
  double rate = 1;
  @override
  String? error, audioId, subtitleId, secondarySubtitleId;
  @override
  List<EngineTrack> audioTracks = const [], subtitleTracks = const [];
  @override
  bool? get isLandscape => true;
  @override
  bool get hasMedia => true;
  final opened = <String>[];
  @override
  Future<void> open(Uri uri, {String? title, Duration? start}) async {
    opened.add('$uri');
    completed = false;
  }

  @override
  Future<void> seek(Duration to) async {
    position.value = to;
    completed = false;
  }

  @override
  Future<void> playOrPause() async {
    playing = !playing;
    notifyListeners();
  }

  void end() {
    playing = false;
    completed = true;
    notifyListeners();
  }

  @override
  Future<void> setRate(double r) async => rate = r;
  @override
  Future<void> setMuted(bool on) async => muted = on;
  @override
  Future<void> setPicture({required int brightness, required int contrast, required int saturation, required int gamma, required int hue}) async {}
  @override
  Future<void> setSound(SoundSettings sound) async {}
  @override
  Future<void> setGain(double gain) async {}
  @override
  Future<void> setZoom(double zoom, Offset pan) async {}
  @override
  Future<void> setFrameMode(bool on) async {}
  @override
  Future<void> close() async {}
  @override
  Widget buildView({required SubtitleLook look, required BoxFit fit}) => const ColoredBox(color: Color(0xFF303840));
  @override
  Widget buildSubtitles({required SubtitleLook look, required Size area}) => const SizedBox.shrink();
  @override
  dynamic noSuchMethod(Invocation i) => i.isMethod ? Future<void>.value() : super.noSuchMethod(i);
}

void main() {
  VideoItem video(int n) =>
      VideoItem(id: n, uri: 'file:///C:/$n.mp4', name: 'Video $n.mp4', folder: 'F', duration: Duration.zero, size: 0, width: 0, height: 0);

  Future<(_Engine, AppStore)> open(WidgetTester tester, {AppStore? store, int videos = 2}) async {
    Device.pretendDesktop = true;
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() => Device.pretendDesktop = null);
    addTearDown(sleepTimer.cancel);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('showbo/device'), (_) async => null);
    final e = _Engine(), s = store ?? AppStore.memory();
    await tester.pumpWidget(
      MaterialApp(
        theme: Tokens.theme(Brightness.dark, s),
        home: PlayerScreen(engine: e, store: s, library: Library(s), items: [for (var i = 0; i < videos; i++) video(i)], index: 0),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    return (e, s);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  }

  test('no two actions share a standard key, and a key survives being saved', () {
    final keys = [for (final a in PlayerAction.values) ?a.standard];
    expect(keys.toSet().length, keys.length);
    for (final k in keys) {
      expect(KeyCombo.parse(k.saved), k);
    }
    expect(const KeyCombo(LogicalKeyboardKey.keyK, ctrl: true).label, 'Ctrl+K');
  });

  testWidgets('L marks A, then B, then stops; B bookmarks; a changed key moves the action', (tester) async {
    final (e, s) = await open(tester);
    e.position.value = const Duration(seconds: 20);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
    e.position.value = const Duration(seconds: 30);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
    expect(e.loop, (const Duration(seconds: 20), const Duration(seconds: 30)));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
    expect(e.loop, (null, null));

    await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
    expect(s.bookmarksOf('file:///C:/0.mp4').single.at, const Duration(seconds: 30));

    s.setShortcut('mute', const KeyCombo(LogicalKeyboardKey.keyB).saved); // B is mute now, no longer the bookmark
    await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
    expect((e.muted, s.bookmarksOf('file:///C:/0.mp4').length), (true, 1));
    await close(tester);
  });

  testWidgets('at the end: repeats one, goes round the folder, or stops for the sleep timer', (tester) async {
    final (e, s) = await open(tester, store: AppStore.memory()..set(S.videoRepeat, LoopMode.one));
    e.position.value = e.duration;
    e.end();
    await tester.pump();
    expect((e.playing, e.position.value, e.opened.length), (true, Duration.zero, 1));

    s.set(S.videoRepeat, LoopMode.all);
    for (final next in ['1', '0']) {
      e.end();
      await tester.pump(const Duration(milliseconds: 50));
      e.playing = true;
      expect(e.opened.last, 'file:///C:/$next.mp4');
    }

    sleepTimer.startAtEnd();
    final n = e.opened.length;
    e.end();
    await tester.pump(const Duration(milliseconds: 50));
    expect((e.opened.length, e.playing, sleepTimer.on), (n, false, false));
    await close(tester);
  });

  testWidgets('the sleep timer pauses after its time', (tester) async {
    final (e, _) = await open(tester);
    sleepTimer.start(const Duration(minutes: 10), () => e.playing ? e.playOrPause() : null);
    await tester.pump(const Duration(minutes: 9));
    expect(e.playing, isTrue);
    await tester.pump(const Duration(minutes: 2));
    expect((e.playing, sleepTimer.on), (false, false));
    await close(tester);
  });

  testWidgets('Ctrl+K finds an action by name and runs it', (tester) async {
    final (_, s) = await open(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(TextField), 'mirror');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(milliseconds: 300));
    expect(s.get(S.mirror), isTrue);
    await close(tester);
  });

  testWidgets('More holds the actions that have no button, and they work', (tester) async {
    final (_, s) = await open(tester, store: AppStore.memory()..set(S.playerTools, 'speed'));
    await tester.tap(find.byTooltip('More').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Repeat off'));
    await tester.pump();
    expect(s.get(S.videoRepeat), LoopMode.all);
    await tester.scrollUntilVisible(find.text('Screenshot'), 200, scrollable: find.byType(Scrollable).last);
    await close(tester);
  });

  testWidgets('free layout: dragging a group keeps its new place', (tester) async {
    final (_, s) = await open(tester, store: AppStore.memory()..set(S.barLayout, BarLayout.free));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Done'), findsOneWidget);
    final play = find.byTooltip('Pause');
    final before = tester.getCenter(play);
    await tester.timedDragFrom(before, const Offset(300, 0), const Duration(milliseconds: 300));
    await tester.pump();
    expect(FreeControls.spots(s.get(S.freeSpots)).keys, ['transport']);
    expect(tester.getCenter(play).dx, greaterThan(before.dx + 200));
    await tester.tap(find.text('Done'));
    await close(tester);
  });

  testWidgets('Studio: the picture sits between the panels, which fold away', (tester) async {
    final (_, s) = await open(tester, store: AppStore.memory()..set(S.barLayout, BarLayout.studio));
    final pic = find.byWidgetPredicate((w) => w is ColoredBox && w.color == const Color(0xFF303840));
    expect(tester.getRect(pic).left, S.studioLeft.fallback);
    s.set(S.studioLeft, 0.0);
    await tester.pump();
    expect(tester.getRect(pic).left, StudioFrame.folded);
    await tester.tap(find.byTooltip('Show the list'));
    await tester.pump();
    expect(tester.getRect(pic).left, S.studioLeft.fallback);
    await close(tester);
  });

  test('saved layouts and a backup bring everything back, also where files have other addresses', () {
    final a = AppStore.memory()..set(S.barLayout, BarLayout.rail);
    a.saveLayout('Mine');
    a.set(S.barLayout, BarLayout.free);
    a.useLayout('Mine');
    expect(a.get(S.barLayout), BarLayout.rail);

    a.addBookmark('content://1', const Bookmark(Duration(seconds: 5), 'x'));
    a.toggleInGroup(a.createGroup('Kids'), 'content://1');
    a.toggleInGroup(a.createGroup('Road', songs: true), 'content://9');
    a.setLocked(['content://1'], true);
    a.setFolderHidden('Camera', true);
    final text = a.exportAll({'content://1': 'f.mp4|100', 'content://9': 's.mp3|7'});

    final b = AppStore.memory();
    expect(b.importAll('{"other": 1}', const {}), isFalse);
    expect(b.importAll(text, {'file:///D:/f.mp4': 'f.mp4|100'}), isTrue);
    expect(b.bookmarksOf('file:///D:/f.mp4').single.name, 'x');
    expect(b.groups.single.uris, ['file:///D:/f.mp4']);
    expect(b.playlists.single.uris, ['content://9'], reason: 'not on this device yet: kept as it was');
    expect(b.layouts.keys, ['Mine']);
    expect(b.locked, {'file:///D:/f.mp4'});
    expect(b.hiddenFolders, {'Camera'});
    expect(b.get(S.barLayout), BarLayout.rail);
  });

  test('hidden folders and locked videos leave the lists', () {
    final s = AppStore.memory();
    final lib = Library(s)..everything = [video(0), video(1)];
    expect(lib.videos.length, 2);
    s.setLocked([video(0).uri], true);
    expect((lib.videos.single.uri, lib.lockedVideos.single.uri), (video(1).uri, video(0).uri));
    s.setFolderHidden('F', true);
    expect(lib.videos, isEmpty);
  });

  test('even loudness lifts quiet scenes and lowers loud ones, within its limits', () {
    const fps = 10, bands = 4;
    final data = Uint8List.fromList([
      for (var s = 0; s < 40; s++)
        for (var i = 0; i < fps * bands; i++) s < 20 ? 110 : 235,
    ]);
    final g = levelGains(data, fps: fps, bands: bands);
    expect(g.length, 40);
    expect(g[8], inInclusiveRange(1, 9));
    expect(g[32], inInclusiveRange(-9, 0));
    expect(g[8] - g[32], greaterThan(3));
  });
}
