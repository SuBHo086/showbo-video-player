import 'package:flutter/material.dart' hide Thumb;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:showbo/library/library.dart';
import 'package:showbo/library/search.dart';
import 'package:showbo/platform/device.dart';
import 'package:showbo/store/app_store.dart';
import 'package:showbo/ui/search_screen.dart';
import 'package:showbo/ui/tokens.dart';

VideoItem _v(int id, String name, {String folder = 'Movies', int w = 1920, int h = 1080, int mins = 90, int gb = 0}) => VideoItem(
  id: id,
  uri: 'file:///$name',
  name: name,
  folder: folder,
  duration: Duration(minutes: mins),
  size: gb * 1024 * 1024 * 1024,
  width: w,
  height: h,
);

SongItem _s(int id, String title, String artist, String album) =>
    SongItem(id: id, uri: 'file:///$title.mp3', title: title, artist: artist, album: album, albumId: 0, duration: const Duration(minutes: 3), size: 0);

void main() {
  final videos = [
    _v(1, 'Spider.Man.2002.mkv', folder: 'Marvel', w: 3840, h: 2160, mins: 121, gb: 4),
    _v(2, 'Iron_Man-2008.mp4', folder: 'Marvel', mins: 126),
    _v(3, 'Holiday clip.mp4', folder: 'Camera', w: 1080, h: 1920, mins: 2),
    _v(4, 'Spider documentary.mp4', folder: 'Nature', w: 1280, h: 720, mins: 50),
  ];
  final songs = [_s(1, 'Spider Dance', 'Toby', 'Undertale'), _s(2, 'Thunderstruck', 'AC/DC', 'The Razors Edge')];
  late AppStore store;
  setUp(() {
    store = AppStore.memory()..createGroup('Spider collection');
  });
  SearchResults run(String q, [Set<SearchFilter> f = const {}]) => searchLibrary(query: q, filters: f, videos: videos, songs: songs, store: store);

  test('nothing typed, nothing shown', () => expect(run('').isEmpty, isTrue));

  test('words match in any order, ignoring dots, dashes and case', () {
    expect(run('man spider').videos.map((v) => v.id), [1]);
    expect(run('iron man 2008').videos.map((v) => v.id), [2]);
    expect(run('SPIDER').videos.map((v) => v.id), [4, 1], reason: 'every video with the word, by name');
  });

  test('a search reaches folders, groups, videos and music at once', () {
    final r = run('spider');
    expect(r.folders, isEmpty);
    expect(r.groups.map((g) => g.name), ['Spider collection']);
    expect(r.videos.length, 2);
    expect(r.songs.map((s) => s.title), ['Spider Dance']);
    expect(run('marvel').folders, [('Marvel', 2)]);
    expect(run('marvel').videos.length, 2, reason: 'videos inside a matching folder too');
    expect(run('undertale').songs.length, 1, reason: 'album');
    expect(run('ac dc').songs.length, 1, reason: 'the slash reads as a space');
    expect(run('toby').songs.length, 1, reason: 'artist');
  });

  test('names that start with the word come first', () {
    final r = searchLibrary(query: 'man', filters: const {}, videos: [_v(1, 'The Man.mp4'), _v(2, 'Man of Steel.mp4')], songs: const [], store: store);
    expect(r.videos.map((v) => v.id), [2, 1]);
  });

  test('filters narrow the videos and leave out songs, folders and groups', () {
    expect(run('', {SearchFilter.uhd}).videos.map((v) => v.id), [1]);
    expect(run('', {SearchFilter.short}).videos.map((v) => v.id), [3]);
    expect(run('', {SearchFilter.long}).videos.map((v) => v.id), [2, 1]);
    expect(run('', {SearchFilter.hd}).videos.map((v) => v.id), [3, 2, 1], reason: 'a portrait 1080 clip counts as 1080p');
    expect(run('', {SearchFilter.big}).videos.map((v) => v.id), [1]);
    final r = run('spider', {SearchFilter.long});
    expect(r.videos.map((v) => v.id), [1]);
    expect(r.songs, isEmpty);
    expect(r.groups, isEmpty);
    store.setWatched(videos[0].uri, true);
    expect(run('', {SearchFilter.unwatched}).videos.map((v) => v.id), [3, 2, 4]);
  });

  testWidgets('the search screen finds as you type and opens what you tap', (tester) async {
    tester.view.physicalSize = const Size(400, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('showbo/device'), (call) async => null);
    final lib = Library(store)
      ..videos = videos
      ..songs = songs;
    List<VideoItem>? played;
    int? at;
    String? song;
    await tester.pumpWidget(
      MaterialApp(
        theme: Tokens.theme(Brightness.dark, store),
        home: SearchScreen(
          library: lib,
          store: store,
          onPlayVideo: (v, i) => (played, at) = (v, i),
          onPlaySong: (s, i) => song = s[i].title,
          onOpenFolder: (_) {},
          onOpenGroup: (_) {},
        ),
      ),
    );
    expect(find.textContaining('Type a name'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'spider');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Groups · 1'), findsOneWidget);
    expect(find.text('Videos · 2'), findsOneWidget);
    expect(find.text('Music · 1'), findsOneWidget);
    await tester.tap(find.text('Spider Dance'));
    expect(song, 'Spider Dance');
    await tester.tap(find.text('Spider documentary.mp4'));
    expect(played!.map((v) => v.name), ['Spider documentary.mp4', 'Spider.Man.2002.mkv']);
    expect(at, 0);
    await tester.tap(find.text('4K'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Music · 1'), findsNothing, reason: 'filters are for videos');
    expect(find.text('Videos · 1'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'zzzz');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('Nothing matches'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
