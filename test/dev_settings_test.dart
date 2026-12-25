import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:showbo/engine/playback_engine.dart';
import 'package:showbo/library/library.dart';
import 'package:showbo/ui/settings_screen.dart';
import 'package:showbo/ui/stats_overlay.dart';
import 'package:showbo/platform/device.dart';
import 'package:showbo/store/app_store.dart';
import 'package:showbo/ui/player_screen.dart';
import 'package:showbo/ui/tokens.dart';

import 'fake_engine_bits.dart';

/// A player whose frame steps take a while, like decoding a frame backwards in a real file.
class _Engine extends ChangeNotifier with EngineBits implements PlaybackEngine {
  @override
  final ValueNotifier<Duration> position = ValueNotifier(const Duration(minutes: 1));
  @override
  Duration get duration => const Duration(minutes: 10);
  int steps = 0, seeks = 0, overlapping = 0, running = 0;
  bool? frameMode;
  (DecodeMode, int, int)? devOptions;
  @override
  void setDeveloperOptions({DecodeMode decoding = DecodeMode.auto, int readAheadMb = 32, int spareFrames = 0}) =>
      devOptions = (decoding, readAheadMb, spareFrames);
  @override
  Future<Map<String, String>> stats() async => const {
    'video-codec': 'h264 (High) (h264)',
    'video-params/w': '1920',
    'video-params/h': '1080',
    'video-params/pixelformat': 'yuv420p',
    'estimated-vf-fps': '23.976',
    'container-fps': '23.976',
    'hwdec': 'auto',
    'hwdec-current': 'd3d11va',
    'decoder-frame-drop-count': '2',
    'frame-drop-count': '0',
    'video-bitrate': '4200000',
    'audio-bitrate': '192000',
    'audio-codec-name': 'aac',
    'mpv-version': 'mpv 0.37.0',
  };
  @override
  List<String> get logLines => const ['warn ffmpeg: something odd', 'info cplayer: Playing'];
  @override
  Future<void> frameStep({required bool forward}) async {
    steps++;
    if (running++ > 0) overlapping++;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    running--;
  }

  @override
  Future<void> setFrameMode(bool on) async => frameMode = on;
  @override
  Future<void> seek(Duration to) async => seeks++;
  @override
  Future<void> playOrPause() async {}
  @override
  bool get hasMedia => true;
  @override
  bool get playing => false;
  @override
  bool get buffering => false;
  @override
  bool get muted => false;
  @override
  double get rate => 1;
  @override
  String? get error => null;
  @override
  String? get subtitleId => null;
  @override
  String? get secondarySubtitleId => null;
  @override
  List<EngineTrack> get audioTracks => const [];
  @override
  List<EngineTrack> get subtitleTracks => const [];
  @override
  bool get completed => false;
  @override
  bool? get isLandscape => true;
  @override
  Future<void> open(Uri uri, {String? title, Duration? start}) async {}
  @override
  Future<void> setPicture({required int brightness, required int contrast, required int saturation, required int gamma, required int hue}) async {}
  @override
  Future<void> setSound(SoundSettings sound) async {}
  @override
  Future<void> setRate(double rate) async {}

  @override
  Future<void> setGain(double gain) async {}
  @override
  Future<void> close() async {}
  int scrubs = 0;
  @override
  Future<void> scrub(Duration to) async => scrubs++;
  @override
  Widget buildView({required SubtitleLook look, required BoxFit fit}) => const ColoredBox(color: Color(0xFF000000));
  @override
  Widget buildSubtitles({required SubtitleLook look, required Size area}) => const SizedBox.shrink();
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

Future<_Engine> _player(WidgetTester tester, AppStore store) async {
  tester.view.physicalSize = const Size(1600, 720);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('showbo/device'), (call) async => null);
  final engine = _Engine();
  await tester.pumpWidget(
    MaterialApp(
      theme: Tokens.theme(Brightness.dark, store),
      home: PlayerScreen(
        engine: engine,
        store: store,
        library: Library(store),
        items: const [VideoItem(id: 1, uri: 'file:///x.mp4', name: 'x.mp4', folder: '', duration: Duration.zero, size: 0, width: 0, height: 0)],
        index: 0,
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump(const Duration(milliseconds: 500));
  return engine;
}

Future<void> _done(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 10));
}

Future<void> _settings(WidgetTester tester, AppStore store, {PlaybackEngine? engine}) async {
  tester.view.physicalSize = const Size(500, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: Tokens.theme(Brightness.dark, store),
      home: Scaffold(
        body: SettingsList(store: store, engine: engine),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 300));
}

/// Opens one group from the settings home (About, Developer, ...).
Future<void> _openSection(WidgetTester tester, String group) async {
  await tester.scrollUntilVisible(find.text(group), 300, scrollable: find.byType(Scrollable).first);
  await tester.tap(find.text(group));
  await tester.pump(const Duration(milliseconds: 500));
}

Future<void> _toVersion(WidgetTester tester) async {
  await _openSection(tester, 'About');
  await tester.scrollUntilVisible(find.textContaining('Video Player ·'), 400, scrollable: find.byType(Scrollable).first);
}

void main() {
  setUp(CollapsibleSettings.openSections.clear);
  group('settings backup', () {
    test('copy then paste restores every setting and the presets, and only those', () {
      final a = AppStore.memory()
        ..set(S.holdSpeed, 3)
        ..set(S.subtitleLift, 40)
        ..set(S.devDecoding, DecodeMode.software)
        ..saveEqPreset('Mine', [1, 2, 3, 4, 5, 6, 7, 8, 9, 10])
        ..setWatched(['file:///seen.mp4'], true);
      final text = a.exportSettings();
      expect(text, isNot(contains('seen.mp4')), reason: 'no history or paths');
      final b = AppStore.memory();
      expect(b.importSettings(text), greaterThan(10));
      expect(b.get(S.holdSpeed), 3);
      expect(b.get(S.subtitleLift), 40);
      expect(b.get(S.devDecoding), DecodeMode.software);
      expect(b.eqPresets['Mine'], [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]);
      expect(b.isWatched('file:///seen.mp4'), isFalse);
    });

    test('text that is not a ShowBo backup, or has bad values, changes nothing', () {
      final s = AppStore.memory();
      expect(s.importSettings('hello'), isNull);
      expect(s.importSettings('{"settings": {}}'), isNull, reason: 'not marked as ShowBo settings');
      expect(s.importSettings('[1,2]'), isNull);
      expect(s.importSettings('{"showbo":"settings","settings":{"holdSpeed": 99, "subtitleLift": "high", "devMode": true}}'), 1);
      expect(s.get(S.holdSpeed), 2, reason: 'out of range, ignored');
      expect(s.get(S.subtitleLift), 4, reason: 'wrong type, ignored');
      expect(s.get(S.devMode), isTrue);
    });
  });

  group('stats lines', () {
    test('read like a sentence per topic, and leave out what the engine did not report', () {
      final lines = statsLines(const {
        'video-codec': 'hevc (Main 10) (hevc)',
        'video-params/w': '3840',
        'video-params/h': '2160',
        'video-params/pixelformat': 'yuv420p10',
        'estimated-vf-fps': '59.94',
        'container-fps': '60',
        'video-params/gamma': 'pq',
        'hwdec': 'auto',
        'hwdec-current': 'no',
        'video-bitrate': '38500000',
        'audio-bitrate': '640000',
        'demuxer-cache-duration': '12.34',
        'avsync': '0.0123',
      }, rssBytes: 700 * 1048576);
      final m = {for (final (k, v) in lines) k: v};
      expect(m['Video'], 'hevc · 3840×2160 · yuv420p10 · 59.94 fps (file 60) · HDR (pq)');
      expect(m['Decoder'], 'software');
      expect(m['Bitrate'], 'video 38.5 Mbps · audio 640 kbps');
      expect(m['Buffer'], '12.3 s ahead');
      expect(m['A/V sync'], '+0.012 s');
      expect(m['Memory'], '700 MB');
      expect(m.containsKey('Audio'), isFalse);
      expect(m.containsKey('Output'), isFalse);
      expect(statsLines(const {}), isEmpty);
    });
  });

  testWidgets('tapping the version number 7 times turns the developer settings on, fewer does not', (tester) async {
    final store = AppStore.memory();
    await _settings(tester, store);
    expect(find.text('Developer'), findsNothing);
    await _toVersion(tester);
    for (var i = 0; i < 6; i++) {
      await tester.tap(find.textContaining('Video Player ·'));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(store.get(S.devMode), isFalse);
    expect(find.textContaining('1 more tap'), findsOneWidget);
    await tester.tap(find.textContaining('Video Player ·'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(store.get(S.devMode), isTrue);
    await tester.pageBack();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Developer'), findsOneWidget, reason: 'the group appears on the settings home');
    await _done(tester);
  });

  testWidgets('the developer rows change the settings, and Hide puts them away', (tester) async {
    final store = AppStore.memory()..set(S.devMode, true);
    await _settings(tester, store, engine: _Engine());
    await _openSection(tester, 'Developer');
    Future<void> see(Finder f) => tester.scrollUntilVisible(f, 300, scrollable: find.byType(Scrollable).first);
    await see(find.text('Software'));
    await tester.tap(find.text('Software'));
    await tester.pump();
    expect(store.get(S.devDecoding), DecodeMode.software);
    await see(find.text('64 MB'));
    await tester.tap(find.text('64 MB'));
    await tester.pump();
    expect(store.get(S.devReadAhead), 64);
    await see(find.text('Engine log'));
    await tester.tap(find.text('Engine log'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('something odd'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pump(const Duration(milliseconds: 500));
    await see(find.text('Reset all settings'));
    await tester.tap(find.text('Reset all settings'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Reset'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(store.get(S.devDecoding), DecodeMode.auto);
    expect(store.get(S.devMode), isTrue, reason: 'reset keeps the section open');
    await see(find.text('Hide developer settings'));
    await tester.tap(find.text('Hide developer settings'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(store.get(S.devMode), isFalse);
    expect(find.text('DEVELOPER'), findsNothing);
    await _done(tester);
  });

  testWidgets('the stats overlay shows only with developer settings and the stats switch on, and copies its numbers', (tester) async {
    String? copied;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    var engine = await _player(tester, AppStore.memory()..set(S.devStats, true));
    expect(find.byType(StatsOverlay), findsNothing, reason: 'developer settings are off');
    expect(engine.devOptions, (DecodeMode.auto, 32, 0));
    await _done(tester);

    final store = AppStore.memory()
      ..set(S.devMode, true)
      ..set(S.devStats, true)
      ..set(S.devDecoding, DecodeMode.software)
      ..set(S.devReadAhead, 64)
      ..set(S.devSpareFrames, 3);
    engine = await _player(tester, store);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(StatsOverlay), findsOneWidget);
    expect(find.text('hardware (d3d11va)'), findsOneWidget);
    expect(find.text('h264 · 1920×1080 · yuv420p · 23.98 fps'), findsOneWidget);
    expect(engine.devOptions, (DecodeMode.software, 64, 3), reason: 'the player passes the developer choices to the engine');
    await tester.tap(find.ancestor(of: find.byTooltip('Copy these numbers'), matching: find.byType(IconButton)));
    await tester.pump();
    expect(copied, contains('Decoder: hardware (d3d11va)'));
    expect(copied, startsWith('x.mp4'));
    await _done(tester);
  });
}
