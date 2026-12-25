import 'dart:async';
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
import 'package:showbo/ui/music_screen.dart';
import 'package:showbo/ui/tokens.dart';
import 'package:showbo/ui/widgets.dart';

import 'fake_engine_bits.dart';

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

SongItem _song(int i, {String album = 'Album'}) =>
    SongItem(id: i, uri: 'file:///$i.mp3', title: 'Song $i', artist: 'Singer', album: album, albumId: 0, duration: const Duration(minutes: 3), size: 0);

VideoItem _video(int i, {String folder = 'Films'}) =>
    VideoItem(id: i, uri: 'file:///$i.mp4', name: '$i.mp4', folder: folder, duration: const Duration(minutes: 9), size: 1, width: 1920, height: 1080);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  final calls = <String>[];
  Future<Object?> Function(MethodCall c)? answer;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('showbo_test');
    calls.clear();
    answer = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('showbo/device'), (c) async {
      calls.add(c.method);
      return c.method == 'filesDir' ? dir.path : await answer?.call(c);
    });
  });
  tearDown(() => dir.deleteSync(recursive: true));
  File file([String end = '']) => File('${dir.path}/showbo.json$end');

  test('a damaged save file goes back to the last good copy, not to nothing', () async {
    final a = await AppStore.load();
    a.savePosition('v', const Duration(minutes: 3), const Duration(minutes: 40));
    a.createGroup('Kids');
    await a.flush();
    await AppStore.load(); // a normal start keeps a copy
    await Future<void>.delayed(const Duration(milliseconds: 100));
    file().writeAsStringSync('{"settings": {"sk');
    final b = await AppStore.load();
    expect(b.positionOf('v'), const Duration(minutes: 3));
    expect(b.groups.single.name, 'Kids');
    expect(file('.damaged').existsSync(), isTrue);
  });

  test('clearing the history clears it from the copies too', () async {
    final a = await AppStore.load();
    a.savePosition('secret', const Duration(minutes: 3), const Duration(minutes: 40));
    await a.flush();
    final b = await AppStore.load();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(file('.bak').readAsStringSync(), contains('secret'));
    b.clearHistory();
    await b.flush();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    for (final f in dir.listSync().whereType<File>()) {
      expect(f.readAsStringSync(), isNot(contains('secret')), reason: f.path);
    }
  });

  test('dragging a slider is saved in a few writes, and closing the app writes the rest', () async {
    final s = await AppStore.load();
    var writes = 0;
    final watch = dir.watch(events: FileSystemEvent.move | FileSystemEvent.create).listen((e) => writes += e.path.endsWith('.tmp') ? 1 : 0);
    for (var i = 0; i < 60; i++) {
      s.set(S.glass, 0.3 + i / 200);
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await s.flush();
    await watch.cancel();
    expect(writes, lessThan(12));
    expect((jsonDecode(file().readAsStringSync()) as Map)['settings']['glass'], closeTo(0.3 + 59 / 200, 1e-9));
  });

  test('looking up a video follows the library and what is hidden', () {
    final s = AppStore.memory(), lib = Library(s)..everything = [_video(1), _video(2, folder: 'Camera')];
    expect(lib.byUri('file:///2.mp4')?.id, 2);
    expect(lib.byFolder.keys, ['Camera', 'Films']);
    s.setFolderHidden('Camera', true);
    expect(lib.byUri('file:///2.mp4'), isNull);
    expect(lib.byFolder.keys, ['Films']);
    lib.everything = [_video(3)];
    expect(lib.byUri('file:///1.mp4'), isNull);
    expect(lib.byFolder['Films']!.single.id, 3);
  });

  test('a file deleted during a search of the drives does not come back', () async {
    final s = AppStore.memory(), lib = Library(s)..access = true;
    var there = [1, 2];
    var gate = Completer<void>();
    Map<String, Object> row(int i) => {
      'id': i,
      'uri': 'file:///$i.mp4',
      'name': '$i.mp4',
      'folder': 'Films',
      'durationMs': 1000,
      'size': 1,
      'width': 1,
      'height': 1,
    };
    answer = (c) async {
      if (c.method == 'delete') return true;
      if (c.method != 'library') return null;
      final seen = [for (final i in there) row(i)];
      if (!(c.arguments as Map)['quick']) await gate.future;
      return {'videos': seen, 'songs': <Object>[]};
    };
    final first = lib.scan();
    while (lib.everything.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await Future<void>.delayed(const Duration(milliseconds: 20)); // the full search has listed both files by now
    there = [2];
    await lib.delete([lib.everything.first]);
    gate.complete();
    await first;
    expect(lib.everything.map((v) => v.id), [2]);
  }, skip: !Platform.isWindows);

  testWidgets('a page under another one waits, and is up to date when seen again', (t) async {
    final n = ValueNotifier(0), nav = GlobalKey<NavigatorState>();
    var built = 0;
    await t.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        home: SeenBuilder(
          listenable: n,
          builder: (_) {
            built++;
            return Text('at ${n.value}');
          },
        ),
      ),
    );
    n.value = 1;
    await t.pump();
    expect(find.text('at 1'), findsOneWidget);
    nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Text('video')));
    await t.pumpAndSettle();
    final before = built;
    for (var i = 2; i < 10; i++) {
      n.value = i;
      await t.pump();
    }
    expect(built, before);
    nav.currentState!.pop();
    await t.pumpAndSettle();
    expect(find.text('at 9'), findsOneWidget);
  });

  testWidgets('a broken song is passed over, and a queue of only broken ones stops', (t) async {
    final e = _Engine(), m = MusicController(e, AppStore.memory()..set(S.repeat, LoopMode.all));
    await m.play([for (var i = 0; i < 3; i++) _song(i)], 0);
    e.report("can't open");
    await t.pump(const Duration(seconds: 5));
    expect(m.song!.id, 1);
    e.report(null);
    e.position.value = const Duration(seconds: 2);
    e.report(null); // this one plays
    expect(m.problem, isNull);
    e.position.value = Duration.zero;
    final passed = <int>[];
    for (var i = 0; i < 6; i++) {
      e.report("can't open");
      await t.pump(const Duration(seconds: 5));
      passed.add(m.song!.id);
    }
    expect(passed, [2, 0, 0, 0, 0, 0], reason: 'each song is tried once, then it rests');
    m.stop();
  });

  testWidgets('a song is only analysed while a visualizer is there to see', (t) async {
    final e = _Engine(), m = MusicController(e, AppStore.memory());
    await m.play([_song(1), _song(2)], 0);
    expect(calls, isNot(contains('spectrum')));
    m.watch(true);
    await t.pump();
    expect(calls.where((c) => c == 'spectrum'), hasLength(1));
    m.watch(false);
    m.next();
    await t.pump();
    expect(calls.where((c) => c == 'spectrum'), hasLength(1));
    m.stop();
  });

  testWidgets('albums stay apart where the system gives them no number', (t) async {
    final s = AppStore.memory(), e = _Engine(), lib = Library(s)..musicAccess = true;
    lib.songs = [_song(1, album: 'Blue'), _song(2, album: 'Red'), _song(3, album: 'Blue')];
    await t.pumpWidget(
      MaterialApp(
        theme: Tokens.theme(Brightness.dark, s),
        home: Scaffold(
          body: MusicTab(library: lib, music: MusicController(e, s), query: ''),
        ),
      ),
    );
    await t.tap(find.text('Albums'));
    await t.pump();
    expect(find.text('Blue'), findsOneWidget);
    expect(find.text('Red'), findsOneWidget);
  });
}
