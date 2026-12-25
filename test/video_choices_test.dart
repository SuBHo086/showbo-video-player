import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:showbo/engine/playback_engine.dart';
import 'package:showbo/library/library.dart';
import 'package:showbo/platform/device.dart';
import 'package:showbo/store/app_store.dart';
import 'package:showbo/ui/player_screen.dart';
import 'package:showbo/ui/tokens.dart';

import 'fake_engine_bits.dart';

/// A player that lists its tracks a moment after opening, like the real one, and starts every file on its own defaults.
class _Engine extends ChangeNotifier with EngineBits implements PlaybackEngine {
  @override
  final ValueNotifier<Duration> position = ValueNotifier(const Duration(minutes: 1));
  @override
  Duration duration = Duration.zero, audioDelay = Duration.zero, subtitleDelay = Duration.zero;
  @override
  List<EngineTrack> audioTracks = const [], subtitleTracks = const [];
  @override
  String? audioId, subtitleId, secondarySubtitleId;
  @override
  double rate = 1;
  @override
  Future<void> open(Uri uri, {String? title, Duration? start}) async {
    duration = audioDelay = subtitleDelay = Duration.zero;
    audioTracks = subtitleTracks = const [];
    audioId = subtitleId = secondarySubtitleId = null;
  }

  void loaded() {
    duration = const Duration(minutes: 10);
    audioTracks = const [EngineTrack('1', 'Hindi', null), EngineTrack('2', 'English', null)];
    subtitleTracks = const [EngineTrack('1', 'English', null), EngineTrack('2', 'Bengali', null)];
    audioId = subtitleId = '1';
    notifyListeners();
  }

  @override
  Future<void> setRate(double r) async => rate = r;
  @override
  Future<void> selectAudio(String id) async => audioId = id;
  @override
  Future<void> selectSubtitle(String? id) async => subtitleId = id;
  @override
  Future<void> selectSecondarySubtitle(String? id) async => secondarySubtitleId = id;
  @override
  Future<void> setAudioDelay(Duration d) async => audioDelay = d;
  @override
  Future<void> setSubtitleDelay(Duration d) async => subtitleDelay = d;
  @override
  Future<void> setFrameMode(bool on) async {}
  @override
  Future<void> setGain(double gain) async {}
  @override
  Future<void> setSound(SoundSettings sound) async {}
  @override
  Future<void> setPicture({required int brightness, required int contrast, required int saturation, required int gamma, required int hue}) async {}
  @override
  void setDeveloperOptions({DecodeMode decoding = DecodeMode.auto, int readAheadMb = 32, int spareFrames = 0}) {}
  @override
  Future<void> close() async {}
  @override
  bool get hasMedia => true;
  @override
  bool get playing => false;
  @override
  bool get buffering => false;
  @override
  bool get muted => false;
  @override
  bool get completed => false;
  @override
  bool? get isLandscape => true;
  @override
  String? get error => null;
  @override
  Widget buildView({required SubtitleLook look, required BoxFit fit}) => const ColoredBox(color: Color(0xFF000000));
  @override
  Widget buildSubtitles({required SubtitleLook look, required Size area}) => const SizedBox.shrink();
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  VideoItem video(String n) => VideoItem(id: 1, uri: 'file:///$n.mp4', name: '$n.mp4', folder: '', duration: Duration.zero, size: 0, width: 0, height: 0);

  Future<_Engine> watch(WidgetTester tester, AppStore store, String name, {bool load = true}) async {
    tester.view.physicalSize = const Size(1600, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('showbo/device'), (call) async => null);
    final engine = _Engine();
    await tester.pumpWidget(
      MaterialApp(
        theme: Tokens.theme(Brightness.dark, store),
        home: PlayerScreen(key: UniqueKey(), engine: engine, store: store, library: Library(store), items: [video(name)], index: 0),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    if (load) engine.loaded();
    await tester.pump(const Duration(milliseconds: 100));
    return engine;
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  }

  testWidgets('speed, tracks and sync come back for the same video, also after a restart, and not for another', (tester) async {
    var store = AppStore.memory();
    final a = await watch(tester, store, 'a');
    a
      ..rate = 1.5
      ..audioId = '2'
      ..subtitleId = '2'
      ..secondarySubtitleId = '1'
      ..audioDelay = const Duration(milliseconds: 200)
      ..subtitleDelay = const Duration(milliseconds: -300);
    await leave(tester);

    store = AppStore.memory(store.toJson());
    final again = await watch(tester, store, 'a');
    expect(
      (again.rate, again.audioId, again.subtitleId, again.secondarySubtitleId, again.audioDelay.inMilliseconds, again.subtitleDelay.inMilliseconds),
      (1.5, '2', '2', '1', 200, -300),
    );
    again.subtitleId = null;
    await leave(tester);

    // Left before the tracks were listed: nothing is lost.
    await watch(tester, store, 'a', load: false);
    await leave(tester);

    final off = await watch(tester, store, 'a');
    expect((off.rate, off.audioId, off.subtitleId), (1.5, '2', null), reason: 'subtitles stay off');
    await leave(tester);

    final b = await watch(tester, store, 'b');
    expect((b.rate, b.audioId, b.subtitleId), (1.0, '1', '1'));
    await leave(tester);
  });

  testWidgets('an untouched video follows a new starting speed; private mode, clearing and deleting forget', (tester) async {
    final store = AppStore.memory();
    await watch(tester, store, 'a');
    await leave(tester);
    store.set(S.defaultSpeed, 1.25);
    expect((await watch(tester, store, 'a')).rate, 1.25);
    await leave(tester);

    const min = Duration(minutes: 1), ten = Duration(minutes: 10);
    store.savePosition('v', min, ten, choices: {'speed': 2.0});
    store.forget(['v']);
    expect(store.choicesOf('v'), isEmpty);
    store.savePosition('v', min, ten, choices: {'speed': 2.0});
    store.clearHistory();
    expect(store.choicesOf('v'), isEmpty);
    store.set(S.history, false);
    store.savePosition('v', min, ten, choices: {'speed': 2.0});
    expect(store.choicesOf('v'), isEmpty);
  });

  test('damaged saved choices are skipped', () {
    final s = AppStore.memory({
      'version': 3,
      'choices': {
        'v': {'speed': 99, 'audio': 5, 'sub': '2', 'subMs': 'x'},
        'w': 3,
      },
    });
    expect(s.choicesOf('v'), {'sub': '2'});
    expect(s.choicesOf('w'), isEmpty);
  });

  test('200% volume is on by default, reaches older installs once, and stays off when turned off', () {
    expect(AppStore.memory().get(S.volumeBoost), isTrue);
    final old = AppStore.memory({
      'version': 2,
      'settings': {'volumeBoost': false, 'skipSeconds': 15},
    });
    expect((old.get(S.volumeBoost), old.get(S.skipSeconds)), (true, 15));
    old.set(S.volumeBoost, false);
    expect(AppStore.memory(old.toJson()).get(S.volumeBoost), isFalse);
  });
}
