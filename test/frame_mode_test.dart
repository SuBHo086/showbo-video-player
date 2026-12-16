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

/// A player whose frame steps take a while, like decoding a frame backwards in a real file.
class _Engine extends ChangeNotifier implements PlaybackEngine {
  @override
  final ValueNotifier<Duration> position = ValueNotifier(const Duration(minutes: 1));
  @override
  Duration get duration => const Duration(minutes: 10);
  int steps = 0, seeks = 0, overlapping = 0, running = 0;
  bool? frameMode;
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
  void setDeveloperOptions({DecodeMode decoding = DecodeMode.auto, int readAheadMb = 32, int spareFrames = 0}) {}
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

void main() {
  testWidgets('frame mode: arrows step frames one at a time, silently, and never jump 10 s', (tester) async {
    tester.view.physicalSize = const Size(1600, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('showbo/device'), (call) async => null);
    final store = AppStore.memory(), engine = _Engine();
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
    expect(engine.frameMode, isFalse, reason: 'a new video starts with sound');

    await tester.tap(find.byTooltip('Frame by frame'));
    await tester.pump();
    expect(engine.frameMode, isTrue, reason: 'frame mode silences the player');

    // Holding the key: one press and many repeats arrive before the first frame is shown.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
    for (var i = 0; i < 15; i++) {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowLeft);
    }
    expect(engine.steps, 1, reason: 'repeats wait for the frame instead of piling up');
    await tester.pump(const Duration(milliseconds: 150));
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump(const Duration(milliseconds: 150));
    expect(engine.steps, 2, reason: 'once the frame is shown, the held key steps again');
    expect(engine.overlapping, 0);
    expect(engine.seeks, 0, reason: 'arrows step frames in frame mode, not 10 s');

    await tester.tap(find.text('Done'));
    await tester.pump();
    expect(engine.frameMode, isFalse, reason: 'leaving frame mode brings the sound back');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('side sliders sit on the same sides as the swipes: brightness left, volume right', (tester) async {
    tester.view.physicalSize = const Size(1600, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('showbo/device'),
      (call) async => call.method == 'brightnessSupported' ? true : null,
    );
    final store = AppStore.memory(), engine = _Engine();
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
    double xOf(String label) {
      final s = find.byWidgetPredicate((w) => w is Slider && w.semanticFormatterCallback?.call(0).startsWith(label) == true);
      expect(s, findsOneWidget, reason: label);
      return tester.getCenter(s).dx;
    }

    final width = tester.view.physicalSize.width;
    expect(xOf('Brightness'), lessThan(width / 2));
    expect(xOf('Volume'), greaterThan(width / 2));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });
}
