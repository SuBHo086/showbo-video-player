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
  SubtitleLook? lastLook;
  Size lastArea = Size.zero;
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
  Future<void> seek(Duration to) async {
    seeks++;
    lastSeek = to;
  }

  Duration? lastSeek;
  @override
  Future<void> playOrPause() async {}
  @override
  bool get hasMedia => true;
  @override
  bool playing = false;
  @override
  bool get buffering => false;
  @override
  bool get muted => false;
  @override
  double rate = 1;
  @override
  String? get error => null;
  @override
  String? get subtitleId => 'a';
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
  Future<void> setRate(double r) async => rate = r;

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
  Widget buildSubtitles({required SubtitleLook look, required Size area}) {
    lastLook = look;
    lastArea = area;
    return const SizedBox(key: ValueKey('sub'), width: 300, height: 60);
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

Future<(_Engine, AppStore)> _open(WidgetTester tester, {Size size = const Size(1600, 720), AppStore? store}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('showbo/device'), (call) async => null);
  store ??= AppStore.memory();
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
  return (engine, store);
}

/// A tap with real timestamps, like a phone sends them.
var _clock = Duration.zero;
Future<void> _tap(WidgetTester tester, Offset at) async {
  final p = TestPointer(1);
  await tester.sendEventToBinding(p.down(at, timeStamp: _clock));
  _clock += const Duration(milliseconds: 40);
  await tester.sendEventToBinding(p.up(timeStamp: _clock));
}

double _opacity(WidgetTester tester) => tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity).first).opacity;

Future<void> _done(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 10));
}

/// How far the subtitle block sits above where its saved position puts it (the push from the controls), measured on screen.
double _raise(WidgetTester tester, _Engine engine) {
  final bottom = tester.getBottomLeft(find.byKey(const ValueKey('sub'))).dy;
  return engine.lastArea.height - bottom - 8 - 24 - engine.lastArea.height * engine.lastLook!.lift / 100;
}

void main() {
  testWidgets('a slow double tap (the wait already ran out) still leaves the controls as they were', (tester) async {
    await _open(tester);
    await _tap(tester, const Offset(1300, 300));
    await tester.pump(const Duration(milliseconds: 250));
    _clock += const Duration(milliseconds: 250);
    await tester.pump(const Duration(milliseconds: 300));
    expect(_opacity(tester), 0, reason: 'toggled by the first tap');
    await _tap(tester, const Offset(1300, 300));
    await tester.pump(const Duration(seconds: 1));
    expect(_opacity(tester), 1, reason: 'undone by the second');
    await _done(tester);
  });

  Future<void> hold(WidgetTester tester, Offset at, {int ms = 700}) async {
    final p = TestPointer(2);
    await tester.sendEventToBinding(p.down(at, timeStamp: _clock));
    await tester.pump(Duration(milliseconds: ms));
    _clock += Duration(milliseconds: ms);
    await tester.sendEventToBinding(p.up(timeStamp: _clock));
    await tester.pump();
  }

  testWidgets('holding the right side plays fast, and letting go brings the speed back', (tester) async {
    final (engine, _) = await _open(tester);
    engine.playing = true;
    final p = TestPointer(3);
    await tester.sendEventToBinding(p.down(const Offset(1300, 300), timeStamp: _clock));
    await tester.pump(const Duration(milliseconds: 700));
    expect(engine.rate, 2, reason: 'fast while held');
    expect(find.byIcon(Icons.fast_forward_rounded), findsOneWidget, reason: 'says so');
    await tester.sendEventToBinding(p.up(timeStamp: _clock + const Duration(milliseconds: 700)));
    await tester.pump(const Duration(milliseconds: 100));
    expect(engine.rate, 1, reason: 'back to normal');
    expect(find.byIcon(Icons.fast_forward_rounded), findsNothing);
    await _done(tester);
  });

  testWidgets('the held speed follows the setting, and a hold on the left side does nothing', (tester) async {
    final (engine, _) = await _open(tester, store: AppStore.memory()..set(S.holdSpeed, 3));
    engine.playing = true;
    await hold(tester, const Offset(300, 300));
    expect(engine.rate, 1);
    final p = TestPointer(4);
    await tester.sendEventToBinding(p.down(const Offset(1300, 300), timeStamp: _clock));
    await tester.pump(const Duration(milliseconds: 700));
    expect(engine.rate, 3);
    await tester.sendEventToBinding(p.up(timeStamp: _clock + const Duration(milliseconds: 700)));
    await tester.pump();
    await _done(tester);
  });

  testWidgets('nothing speeds up while paused or with gestures off', (tester) async {
    final (engine, _) = await _open(tester);
    await hold(tester, const Offset(1300, 300));
    expect(engine.rate, 1, reason: 'paused');
    await _done(tester);
    final (engine2, _) = await _open(tester, store: AppStore.memory()..set(S.gestures, false));
    engine2.playing = true;
    await hold(tester, const Offset(1300, 300));
    expect(engine2.rate, 1, reason: 'gestures off');
    await _done(tester);
  });

  for (final secs in [1, 3, 10]) {
    testWidgets('the subtitles come back down when the controls hide after the chosen $secs s', (tester) async {
      final store = AppStore.memory()..set(S.autoHide, secs);
      final (engine, _) = await _open(tester, store: store);
      engine.playing = true;
      // ignore: invalid_use_of_protected_member
      engine.notifyListeners();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(_raise(tester, engine), greaterThan(20), reason: 'lifted while the controls are shown');
      await tester.pump(Duration(milliseconds: secs * 1000 - 900));
      expect(_raise(tester, engine), greaterThan(20), reason: 'still lifted just before the time is up');
      await tester.pump(const Duration(milliseconds: 1500));
      await tester.pump(const Duration(milliseconds: 600));
      expect(_opacity(tester), 0, reason: 'controls hidden');
      expect(_raise(tester, engine), closeTo(0, 0.5), reason: 'subtitles back in place with them');
      await _done(tester);
    });
  }

  testWidgets('with auto-hide on never the controls and the lifted subtitles stay', (tester) async {
    final store = AppStore.memory()..set(S.autoHide, 0);
    final (engine, _) = await _open(tester, store: store);
    engine.playing = true;
    // ignore: invalid_use_of_protected_member
    engine.notifyListeners();
    await tester.pump(const Duration(seconds: 30));
    expect(_opacity(tester), 1);
    expect(_raise(tester, engine), greaterThan(20));
    await _done(tester);
  });

  testWidgets('a single tap shows or hides the controls after a short wait for a second tap', (tester) async {
    await _open(tester);
    expect(_opacity(tester), 1);
    await _tap(tester, const Offset(500, 300));
    await tester.pump(const Duration(milliseconds: 100));
    expect(_opacity(tester), 1, reason: 'waits a moment in case a second tap follows');
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 250));
    expect(_opacity(tester), 0, reason: 'hidden once no second tap came');
    await tester.pump(const Duration(seconds: 1));
    _clock += const Duration(seconds: 1);
    await _tap(tester, const Offset(500, 300));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 250));
    expect(_opacity(tester), 1, reason: 'shown once no second tap came');
    await tester.pump(const Duration(seconds: 1));
    _clock += const Duration(seconds: 1);
    expect(_opacity(tester), 1, reason: 'the delayed tap does not toggle it a second time');
    await _done(tester);
  });

  testWidgets('skipping several times in a row adds up from where the last skip was aimed, though the picture lags behind', (tester) async {
    final (engine, store) = await _open(tester);
    final step = store.get(S.skipSeconds);
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight); // the position stays at 1:00, like a picture that lags behind
      await tester.pump(const Duration(milliseconds: 80));
    }
    expect(engine.lastSeek, const Duration(minutes: 1) + Duration(seconds: step * 3), reason: 'three skips in a row: three steps, not one');
    await _done(tester);
  });

  for (final startShown in [true, false]) {
    testWidgets('a double tap (fast-forward) leaves the controls as they were, starting ${startShown ? 'shown' : 'hidden'}', (tester) async {
      await _open(tester);
      if (!startShown) {
        await _tap(tester, const Offset(500, 300));
        await tester.pump(const Duration(seconds: 1));
        _clock += const Duration(seconds: 1);
      }
      expect(_opacity(tester), startShown ? 1 : 0);
      await _tap(tester, const Offset(1300, 300));
      await tester.pump(const Duration(milliseconds: 50));
      _clock += const Duration(milliseconds: 50);
      await _tap(tester, const Offset(1300, 300));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(seconds: 1));
      _clock += const Duration(seconds: 1);
      expect(_opacity(tester), startShown ? 1 : 0, reason: 'unchanged by the double tap');
      await _done(tester);
    });
  }

  testWidgets('with double-tap gestures off, every tap toggles the controls', (tester) async {
    final (_, store) = await _open(tester, store: AppStore.memory()..set(S.gestures, false));
    expect(store.get(S.gestures), isFalse);
    await _tap(tester, const Offset(500, 300));
    await tester.pump(const Duration(milliseconds: 50));
    _clock += const Duration(milliseconds: 50);
    await _tap(tester, const Offset(500, 300));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(seconds: 1));
    _clock += const Duration(seconds: 1);
    expect(_opacity(tester), 1, reason: 'hidden, then shown again');
    await _done(tester);
  });

  for (final (name, size) in [('desktop', const Size(1600, 720)), ('phone landscape', const Size(800, 360)), ('phone upright', const Size(360, 800))]) {
    testWidgets('subtitles rise above the controls and glide back when they hide ($name)', (tester) async {
      final (engine, _) = await _open(tester, size: size);
      await tester.pump(const Duration(seconds: 1));
      _clock += const Duration(seconds: 1);
      final up = _raise(tester, engine);
      expect(up, greaterThan(20), reason: 'clear of the panel while it is shown');
      await _tap(tester, Offset(size.width / 4, size.height / 2 - 60)); // beside the play button in the middle
      await tester.pump(const Duration(milliseconds: 220)); // the wait for a second tap
      await tester.pump(); // the glide starts on this frame
      await tester.pump(const Duration(milliseconds: 100));
      final mid = _raise(tester, engine);
      expect(mid, lessThan(up), reason: 'moving down');
      expect(mid, greaterThan(0), reason: 'smoothly, not in one jump');
      await tester.pump(const Duration(seconds: 1));
      _clock += const Duration(seconds: 1);
      expect(_raise(tester, engine), closeTo(0, 0.5), reason: 'back in place');
      await _done(tester);
    });
  }

  testWidgets('subtitles the user placed high stay put when the controls appear', (tester) async {
    final (engine, _) = await _open(tester, store: AppStore.memory()..set(S.subtitleLift, 70));
    await tester.pump(const Duration(seconds: 1));
    _clock += const Duration(seconds: 1);
    expect(_raise(tester, engine), closeTo(0, 0.5));
    await _done(tester);
  });

  testWidgets('holding the subtitles and sliding moves them up and down, and it is kept', (tester) async {
    final (engine, store) = await _open(tester);
    await _tap(tester, const Offset(500, 300)); // controls away
    await tester.pump(const Duration(seconds: 1));
    _clock += const Duration(seconds: 1);
    final start = store.get(S.subtitleLift);
    await tester.dragFrom(tester.getCenter(find.byKey(const ValueKey('sub'))), const Offset(0, -200)); // hold the lines themselves
    await tester.pump(const Duration(milliseconds: 300));
    expect(store.get(S.subtitleLift), closeTo(start + 200 / 720 * 100, 3), reason: 'moved up by the distance dragged');
    expect(engine.lastLook!.lift, closeTo(store.get(S.subtitleLift), 0.01));
    final high = store.get(S.subtitleLift);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.dragFrom(tester.getCenter(find.byKey(const ValueKey('sub'))), const Offset(0, 100));
    await tester.pump(const Duration(milliseconds: 300));
    expect(store.get(S.subtitleLift), lessThan(high), reason: 'and back down');
    await _done(tester);
  });

  testWidgets('grabbing the subtitles while the controls are up keeps the saved position, not the pushed-up one', (tester) async {
    final (engine, store) = await _open(tester);
    await tester.pump(const Duration(seconds: 1)); // controls are showing and the lines have risen
    _clock += const Duration(seconds: 1);
    final start = store.get(S.subtitleLift);
    final risen = _raise(tester, engine);
    expect(risen, greaterThan(720 * 0.02), reason: 'the lines are above the controls');
    final y = 720 - (24 + 720 * start / 100 + risen) - 20; // on the lines, which sit above the controls
    await tester.dragFrom(Offset(800, y), const Offset(0, -100));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      store.get(S.subtitleLift),
      closeTo(start + (100 - 18) / 720 * 100, 1.5),
      reason: 'the push from the controls is not saved (the first 18 px of the drag are touch slop)',
    );
    await _done(tester);
  });

  testWidgets('the side volume and brightness bars follow a swipe on the picture', (tester) async {
    await _open(tester, store: AppStore.memory()..set(S.sideSliders, true));
    await tester.pump(const Duration(seconds: 1)); // controls shown
    final bars = find.byType(LevelBar);
    expect(bars, findsWidgets);
    final before = [for (final b in bars.evaluate()) (b.widget as LevelBar).fill];
    await tester.dragFrom(const Offset(1300, 400), const Offset(0, -150)); // right half: volume
    await tester.pump(const Duration(milliseconds: 100));
    final after = [for (final b in bars.evaluate()) (b.widget as LevelBar).fill];
    expect(after, isNot(before), reason: 'the bar moved with the swipe');
    await _done(tester);
  });

  testWidgets('a swipe away from the subtitles still changes the volume, not the subtitles', (tester) async {
    final (_, store) = await _open(tester);
    await _tap(tester, const Offset(500, 300));
    await tester.pump(const Duration(seconds: 1));
    _clock += const Duration(seconds: 1);
    final start = store.get(S.subtitleLift);
    await tester.dragFrom(const Offset(1200, 400), const Offset(0, -150));
    await tester.pump(const Duration(milliseconds: 300));
    expect(store.get(S.subtitleLift), start);
    await _done(tester);
  });
}
