import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:showbo/engine/playback_engine.dart';
import 'package:showbo/library/library.dart';
import 'package:showbo/music/music_controller.dart';
import 'package:showbo/platform/device.dart';
import 'package:showbo/store/app_store.dart';
import 'package:showbo/ui/library_screen.dart';
import 'package:showbo/ui/music_screen.dart';
import 'package:showbo/ui/player_screen.dart';
import 'package:showbo/ui/tokens.dart';

import 'fake_engine_bits.dart';

/// Reports a pause a moment after it is asked for, like the real engine.
class _Engine extends ChangeNotifier with EngineBits implements PlaybackEngine {
  @override
  final ValueNotifier<Duration> position = ValueNotifier(Duration.zero);
  @override
  Duration get duration => const Duration(minutes: 10);
  @override
  bool playing = false;
  @override
  String? error;
  void report(String? e) {
    error = e;
    notifyListeners();
  }

  @override
  Future<void> playOrPause() async {
    playing = !playing;
    await Future<void>.delayed(Duration.zero);
    notifyListeners();
  }

  @override
  Future<void> open(Uri uri, {String? title, Duration? start}) async {
    playing = true;
    notifyListeners();
  }

  @override
  Future<Map<String, String>> tags() async => const {};
  @override
  bool? get isLandscape => null;
  @override
  bool get hasMedia => true;
  @override
  bool get buffering => false;
  @override
  bool get muted => false;
  @override
  bool get completed => false;
  @override
  double get rate => 1;
  @override
  String? get subtitleId => null;
  @override
  String? get secondarySubtitleId => null;
  @override
  List<EngineTrack> get audioTracks => const [];
  @override
  List<EngineTrack> get subtitleTracks => const [];
  @override
  void setDeveloperOptions({DecodeMode decoding = DecodeMode.auto, int readAheadMb = 32, int spareFrames = 0}) {}
  @override
  Widget buildView({required SubtitleLook look, required BoxFit fit}) => const SizedBox.expand();
  @override
  dynamic noSuchMethod(Invocation i) => Future<void>.value();
}

const _video = VideoItem(id: 1, uri: 'content://v/1', name: 'a.mp4', folder: 'f', duration: Duration(minutes: 10), size: 1, width: 1, height: 1);
const _song = SongItem(id: 1, uri: 'content://a/1', title: 'Song', artist: 'Singer', album: 'Album', albumId: 0, duration: Duration(minutes: 3), size: 1);

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final calls = <String>[], turns = <Object?>[];
  late Directory dir;

  setUp(() {
    calls.clear();
    turns.clear();
    dir = Directory.systemTemp.createTempSync('showbo_test');
    final m = binding.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('showbo/device'), (c) async {
      calls.add(c.method);
      return switch (c.method) {
        'filesDir' => dir.path,
        'getVolume' || 'getBrightness' => .5,
        'brightnessSupported' || 'deleteIsTrash' => true,
        'hasAccess' => false,
        _ => null,
      };
    });
    m.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'SystemChrome.setPreferredOrientations') turns.add(c.arguments);
      return null;
    });
  });
  tearDown(() {
    Device.pretendDesktop = null;
    dir.deleteSync(recursive: true);
  });

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 10)); // let the timers run out
  }

  Future<_Engine> open(WidgetTester t, AppStore s) async {
    Device.pretendDesktop = false;
    t.view.physicalSize = const Size(900, 420);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final e = _Engine(), nav = GlobalKey<NavigatorState>();
    await t.pumpWidget(MaterialApp(navigatorKey: nav, theme: Tokens.theme(Brightness.dark, s), home: const Text('home')));
    nav.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => PlayerScreen(engine: e, store: s, library: Library(s), items: const [_video], index: 0),
      ),
    );
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    return e;
  }

  test('a save that fails is reported, and the next one still saves everything', () async {
    final s = await AppStore.load();
    final block = Directory('${dir.path}/showbo.json.tmp')..createSync(); // makes the write fail
    s.set(S.skipSeconds, 20);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(s.saveFailed.value, isTrue);
    block.deleteSync();
    s.createGroup('Kids');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(s.saveFailed.value, isFalse);
    final j = jsonDecode(File('${dir.path}/showbo.json').readAsStringSync()) as Map;
    expect((j['settings'] as Map)['skipSeconds'], 20);
    expect(j['groups'], hasLength(1));
  });

  test('a short clip is watched at its end, not as soon as it opens', () {
    final s = AppStore.memory();
    const clip = Duration(seconds: 12);
    expect(s.savePosition('c', const Duration(seconds: 1), clip), isFalse);
    expect(s.isWatched('c'), isFalse);
    expect(s.savePosition('c', clip, clip), isTrue);
    expect(s.savePosition('film', const Duration(minutes: 89, seconds: 50), const Duration(minutes: 90)), isTrue);
  });

  testWidgets('the Portrait setting turns the phone upright', (t) async {
    await open(t, AppStore.memory()..set(S.orientation, VideoOrientation.portrait));
    expect(turns, [
      ['DeviceOrientation.portraitUp'],
    ]);
    await close(t);
  });

  testWidgets('closing the video notification keeps it closed until the video plays again', (t) async {
    final e = await open(t, AppStore.memory());
    calls.clear();
    Device.mediaHandler!('stop', Duration.zero);
    await t.pump(const Duration(milliseconds: 50));
    expect(e.playing, isFalse);
    expect(calls.where((c) => c.startsWith('media')).last, 'mediaStop');
    e.report(null); // any later news from the engine
    expect(calls.where((c) => c.startsWith('media')).last, 'mediaStop');
    e.playOrPause();
    await t.pump(const Duration(milliseconds: 50));
    expect(calls.where((c) => c.startsWith('media')).last, 'mediaUpdate');
    await close(t);
  });

  testWidgets('Back does nothing while the controls are locked, and works after unlocking', (t) async {
    await open(t, AppStore.memory());
    await t.tap(find.byTooltip('Lock controls'));
    await t.pump(const Duration(milliseconds: 300));
    await binding.handlePopRoute();
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(PlayerScreen), findsOneWidget);
    await t.tap(find.byTooltip('Unlock controls'));
    await t.pump(const Duration(milliseconds: 300));
    await binding.handlePopRoute();
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(PlayerScreen), findsNothing);
    await close(t);
  });

  testWidgets('a song that cannot play says so, and the message goes once a song plays', (t) async {
    final s = AppStore.memory(), e = _Engine(), m = MusicController(e, s);
    await t.pumpWidget(
      MaterialApp(
        theme: Tokens.theme(Brightness.dark, s),
        home: Scaffold(body: MiniPlayer(music: m)),
      ),
    );
    await m.play(const [_song], 0);
    await t.pump();
    expect(find.text('Singer'), findsOneWidget);
    e.report('Failed to open');
    e.report(null); // the engine drops its message after a few seconds; the song still isn't playing
    await t.pump();
    expect(find.text("This song can't be played"), findsOneWidget);
    e.position.value = const Duration(seconds: 1);
    e.report(null);
    await t.pump();
    expect(find.text('Singer'), findsOneWidget);
    m.stop();
    await close(t);
  });

  testWidgets('the home screen warns when saving fails', (t) async {
    final s = AppStore.memory(), e = _Engine();
    await t.pumpWidget(
      MaterialApp(
        theme: Tokens.theme(Brightness.dark, s),
        home: LibraryScreen(engine: e, store: s, library: Library(s), music: MusicController(e, s)),
      ),
    );
    s.saveFailed.value = true;
    await t.pump();
    expect(find.textContaining("Couldn't save your latest changes"), findsOneWidget);
    await close(t);
  });

  for (final desktop in [true, false]) {
    testWidgets('delete says where the file goes on ${desktop ? 'a computer' : 'a phone'}', (t) async {
      Device.pretendDesktop = desktop;
      final s = AppStore.memory();
      late BuildContext ctx;
      await t.pumpWidget(
        MaterialApp(
          theme: Tokens.theme(Brightness.dark, s),
          home: Scaffold(
            body: Builder(
              builder: (c) {
                ctx = c;
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      deleteVideos(ctx, Library(s), const [_video]);
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(find.textContaining('Recycle Bin'), desktop ? findsOneWidget : findsNothing);
      expect(find.textContaining('Android'), desktop ? findsNothing : findsOneWidget);
      await close(t);
    });
  }
}
