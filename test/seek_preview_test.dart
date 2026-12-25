import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:showbo/engine/playback_engine.dart';
import 'package:showbo/library/library.dart';
import 'package:showbo/platform/device.dart';
import 'package:showbo/store/app_store.dart';
import 'package:showbo/ui/format.dart';
import 'package:showbo/ui/player_screen.dart';
import 'package:showbo/ui/tokens.dart';
import 'package:showbo/ui/widgets.dart';

import 'fake_engine_bits.dart';

class _Engine extends ChangeNotifier with EngineBits implements PlaybackEngine {
  @override
  final ValueNotifier<Duration> position = ValueNotifier(const Duration(seconds: 10));
  @override
  Duration get duration => const Duration(minutes: 10);
  Duration? sought;
  @override
  Future<void> seek(Duration to) async => sought = to;
  int scrubs = 0;
  @override
  Future<void> scrub(Duration to) async => scrubs++;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  fullScreenTest();
  hoverTest();
  for (final curved in [false, true]) {
    testWidgets('dragging the ${curved ? 'curved' : 'straight'} bar shows the time above it', (tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('showbo/device'),
        (call) async => null, // no picture: the time still shows
      );
      final store = AppStore.memory();
      final engine = _Engine();
      await tester.pumpWidget(
        MaterialApp(
          theme: Tokens.theme(Brightness.dark, store),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: SizedBox(
                width: 600,
                child: AnimatedOpacity(
                  opacity: 1,
                  duration: const Duration(milliseconds: 200),
                  child: Glass(
                    child: PlayerTimeline(engine: engine, store: store, onScrub: () {}, curved: curved, previewUri: 'file:///x.mp4'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final bar = tester.getRect(find.byType(PlayerTimeline));
      final g = await tester.startGesture(Offset(bar.left + 40, bar.top + 20));
      await g.moveBy(const Offset(150, 0));
      await tester.pump();
      await g.moveBy(const Offset(100, 0));
      await tester.pump();
      final shown = find.textContaining(':');
      expect(shown.evaluate().length, greaterThanOrEqualTo(3), reason: 'two time labels under the bar plus the preview');
      final above = [for (var i = 0; i < shown.evaluate().length; i++) tester.getRect(shown.at(i))].where((r) => r.bottom <= bar.top + 1 && r.top >= 0);
      expect(above, isNotEmpty, reason: 'the preview sits above the bar, on screen');
      expect(engine.scrubs, greaterThan(0), reason: 'the picture follows the finger during the drag');
      expect(engine.sought, isNull, reason: 'the exact seek waits for the release');
      await g.up();
      await tester.pump();
      expect(engine.sought, isNotNull);
      // The player hasn't reported the new place yet: the bar stays where it was let go instead of bouncing back first.
      final labels = [for (final e in find.textContaining(':').evaluate()) (e.widget as Text).data];
      expect(labels, contains(formatTime(engine.sought!)), reason: 'the time shown is the place let go, not the old one');
    });
  }
}

class _FullEngine extends _Engine {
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
  Future<void> setFrameMode(bool on) async {}
  @override
  Future<void> close() async {}
  @override
  Widget buildView({required SubtitleLook look, required BoxFit fit}) => const ColoredBox(color: Color(0xFF000000));
  @override
  Widget buildSubtitles({required SubtitleLook look, required Size area}) => const SizedBox.shrink();
}

void fullScreenTest() {
  testWidgets('the preview shows on screen in the real player', (tester) async {
    tester.view.physicalSize = const Size(1600, 720);
    tester.view.devicePixelRatio = 1;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('showbo/device'), (call) async => null);
    final store = AppStore.memory();
    final engine = _FullEngine();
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
    final bar = tester.getRect(find.byType(PlayerTimeline));
    final g = await tester.startGesture(Offset(bar.left + 60, bar.top + 20));
    await g.moveBy(const Offset(150, 0));
    await tester.pump();
    await g.moveBy(const Offset(100, 0));
    await tester.pump();
    final shown = find.textContaining(':');
    final rects = [for (var i = 0; i < shown.evaluate().length; i++) tester.getRect(shown.at(i))];
    expect(rects.where((r) => r.bottom <= bar.top + 1 && r.top >= 0), isNotEmpty);
    await g.up();
    await tester.pump(const Duration(seconds: 10));
  });
}

void hoverTest() {
  testWidgets('pointing the mouse at the bar shows the preview there, without seeking', (tester) async {
    tester.view.physicalSize = const Size(1600, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('showbo/device'), (call) async => null);
    final store = AppStore.memory();
    final engine = _FullEngine();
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
    final bar = tester.getRect(find.byType(PlayerTimeline));
    final labelsBefore = find.textContaining(':').evaluate().length;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(Offset(bar.left + bar.width * 0.75, bar.top + 20));
    await tester.pump();
    final shown = find.textContaining(':');
    expect(shown.evaluate().length, labelsBefore + 1, reason: 'a time label appears for the pointed spot');
    final above = [for (var i = 0; i < shown.evaluate().length; i++) tester.getRect(shown.at(i))].where((r) => r.bottom <= bar.top + 1 && r.top >= 0);
    expect(above, isNotEmpty, reason: 'it sits above the bar, on screen');
    final times = [for (final e in shown.evaluate()) (e.widget as Text).data ?? ''];
    expect(times.any((t) => t.startsWith('7:')), isTrue, reason: 'three quarters into a 10-minute video, where the mouse is (got $times)');
    expect(engine.sought, isNull, reason: 'pointing does not seek');
    await mouse.moveTo(Offset(bar.left + 40, bar.top - 200));
    await tester.pump();
    expect(find.textContaining(':').evaluate().length, labelsBefore, reason: 'leaving the bar hides it');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });
}
