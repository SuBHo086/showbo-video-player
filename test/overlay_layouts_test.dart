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

/// A player whose frame steps take a while, like decoding a frame backwards in a real file.
class _Engine extends ChangeNotifier with EngineBits implements PlaybackEngine {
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
  const sizes = {'phone landscape': Size(800, 360), 'phone upright': Size(360, 800), 'desktop': Size(1600, 900)};
  for (final layout in BarLayout.values) {
    for (final e in sizes.entries) {
      testWidgets('overlay draws its bottom panel: ${layout.name}, ${e.key}', (tester) async {
        Device.pretendDesktop = e.key == 'desktop';
        addTearDown(() => Device.pretendDesktop = null);
        tester.view.physicalSize = e.value;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('showbo/device'), (call) async => null);
        final store = AppStore.memory()..set(S.barLayout, layout);
        const name = 'A very long video name that never fits on one line of the player panel.mp4';
        await tester.pumpWidget(
          MaterialApp(
            theme: Tokens.theme(Brightness.dark, store),
            home: PlayerScreen(
              engine: _Engine(),
              store: store,
              library: Library(store),
              items: const [VideoItem(id: 1, uri: 'file:///x.mp4', name: name, folder: '', duration: Duration.zero, size: 0, width: 0, height: 0)],
              index: 0,
            ),
          ),
        );
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 300));
        }
        expect(tester.takeException(), isNull);
        expect(find.byTooltip('More'), findsWidgets, reason: 'the tools row is drawn');
        expect(find.byType(Slider), findsWidgets);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 10));
      });
    }
  }
}
