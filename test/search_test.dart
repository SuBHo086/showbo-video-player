import 'package:flutter/material.dart' hide Thumb;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:showbo/library/library.dart';
import 'package:showbo/library/search.dart';
import 'package:showbo/platform/device.dart';
import 'package:showbo/store/app_store.dart';
import 'package:showbo/ui/library_screen.dart' show VideoList;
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
    store.setWatched([videos[0].uri], true);
    expect(run('', {SearchFilter.unwatched}).videos.map((v) => v.id), [3, 2, 4]);
  });

  test('sorting', () {
    List<String> by(SortBy s, List<VideoItem> l) => [for (final v in sortVideos(l, s, store)) v.name];
    final eps = [_v(1, 'Episode 10', mins: 5), _v(2, 'episode 2', mins: 9), _v(3, 'Episode 1', mins: 7, gb: 2)];
    expect(by(SortBy.name, eps), ['Episode 1', 'episode 2', 'Episode 10'], reason: 'numbers by value');
    expect(by(SortBy.nameDown, eps).first, 'Episode 10');
    expect(by(SortBy.newest, eps).first, 'Episode 10', reason: "the device's order");
    expect(by(SortBy.oldest, eps).first, 'Episode 1');
    expect(by(SortBy.longest, eps).first, 'episode 2');
    expect(by(SortBy.shortest, eps).first, 'Episode 10');
    expect(by(SortBy.largest, eps).first, 'Episode 1');
    store.savePosition(eps[1].uri, const Duration(minutes: 3), const Duration(minutes: 9));
    expect(by(SortBy.played, eps), ['episode 2', 'Episode 1', 'Episode 10']);
    expect(eps.where((v) => SearchFilter.started.accepts(v, store)).map((v) => v.id), [2]);
    expect(searchLibrary(query: 'spider', filters: const {}, kind: SearchKind.music, videos: videos, songs: songs, store: store).videos, isEmpty);
    expect(searchLibrary(query: '', filters: const {}, kind: SearchKind.places, videos: videos, songs: songs, store: store).folders.length, 3);
  });

  test('one filter from each group, and dates', () {
    var on = SearchFilter.uhd.toggledIn({});
    on = SearchFilter.long.toggledIn(SearchFilter.hd.toggledIn(on));
    expect(on, {SearchFilter.hd, SearchFilter.long});
    expect(SearchFilter.hd.toggledIn(on), {SearchFilter.long});
    VideoItem at(int days) =>
        VideoItem.fromMap({'id': days, 'uri': 'u$days', 'modified': DateTime.now().subtract(Duration(days: days)).millisecondsSinceEpoch ~/ 1000});
    expect([1, 20, 200, 500].where((d) => SearchFilter.month.accepts(at(d), store)), [1, 20]);
    expect(SearchFilter.week.accepts(videos.first, store), isFalse, reason: 'no date known');
  });

  testWidgets('a folder keeps the chosen order and can be filtered', (tester) async {
    tester.view.physicalSize = const Size(400, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('showbo/device'), (call) async => null);
    await tester.pumpWidget(
      MaterialApp(
        theme: Tokens.theme(Brightness.dark, store),
        home: Scaffold(
          body: VideoList(items: videos, store: store, library: Library(store), onPlay: (_, _, _) {}, empty: 'none', sortable: true),
        ),
      ),
    );
    await tester.tap(find.text('Newest first'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sort by'));
    await tester.pumpAndSettle();
    expect(find.text('Best match'), findsNothing, reason: 'only means something in a search');
    await tester.tap(find.text('Name, A to Z'));
    await tester.pumpAndSettle();
    expect(store.get(S.videoSort), SortBy.name);
    await tester.tap(find.text('Length'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Under 10 min').last);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(200, 5));
    await tester.pumpAndSettle();
    expect(find.text('Holiday clip.mp4'), findsOneWidget);
    expect(find.text('Iron_Man-2008.mp4'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the search screen finds as you type and opens what you tap', (tester) async {
    tester.view.physicalSize = const Size(400, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('showbo/device'), (call) async => null);
    final lib = Library(store)
      ..everything = videos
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
    await tester.tap(find.text('Best match'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sort by'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Longest first').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Quality'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('4K').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Longest first'), findsOneWidget, reason: 'the button names the order');
    expect(find.text('Music · 1'), findsNothing, reason: 'filters are for videos');
    expect(find.text('Videos · 1'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove'));
    await tester.pumpAndSettle();
    expect(find.text('Videos · 2'), findsOneWidget, reason: 'the filter came off');
    await tester.enterText(find.byType(TextField), 'zzzz');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('Nothing matches'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
