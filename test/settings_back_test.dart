import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:showbo/engine/playback_engine.dart';
import 'package:showbo/library/library.dart';
import 'package:showbo/store/app_store.dart';
import 'package:showbo/music/music_controller.dart';
import 'package:showbo/ui/library_screen.dart';
import 'package:showbo/ui/search_screen.dart';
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
  for (final (name, size) in [('phone', const Size(400, 850)), ('large screen', const Size(1400, 900))]) {
    testWidgets('Settings has a Back button that returns to the page you came from ($name)', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('showbo/device'), (call) async => null);
      final store = AppStore.memory(), engine = _Engine();
      await tester.pumpWidget(
        MaterialApp(
          theme: Tokens.theme(Brightness.dark, store),
          home: LibraryScreen(engine: engine, store: store, library: Library(store), music: MusicController(engine, store)),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      final back = find.byTooltip('Back');
      expect(back, findsNothing);
      final before = find.text('Videos').evaluate().length;
      await tester.tap(find.text('Videos').first);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text('Settings').first);
      await tester.pump(const Duration(milliseconds: 500));
      expect(back, findsOneWidget);
      await tester.tap(back);
      await tester.pump(const Duration(milliseconds: 500));
      expect(back, findsNothing, reason: 'left Settings');
      expect(find.text('Videos').evaluate().length, greaterThanOrEqualTo(before), reason: 'back on Videos');

      // Android's back key does the same.
      await tester.tap(find.text('Settings').first);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 500));
      expect(back, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    });
  }

  for (final (name, size) in [('phone', const Size(400, 850)), ('large screen', const Size(1400, 900))]) {
    testWidgets('the search button opens the search on every page except Settings ($name)', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('showbo/device'), (call) async => null);
      final store = AppStore.memory(), engine = _Engine();
      await tester.pumpWidget(
        MaterialApp(
          theme: Tokens.theme(Brightness.dark, store),
          home: LibraryScreen(engine: engine, store: store, library: Library(store), music: MusicController(engine, store)),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      for (final tab in ['Videos', 'Music', 'Groups']) {
        await tester.tap(find.text(tab).first);
        await tester.pump(const Duration(milliseconds: 500));
        await tester.tap(find.ancestor(of: find.byTooltip('Search everything'), matching: find.byType(IconButton)));
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(SearchScreen), findsOneWidget, reason: tab);
        await tester.tap(find.byTooltip('Back'));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(SearchScreen), findsNothing, reason: 'closed from $tab');
      }
      await tester.tap(find.text('Settings').first);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byTooltip('Search everything'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    });
  }
}
