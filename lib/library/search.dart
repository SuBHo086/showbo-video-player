import 'dart:math' as math;

import '../platform/device.dart';
import '../store/app_store.dart';

enum FilterGroup {
  quality('Quality'),
  length('Length'),
  size('Size'),
  date('Date'),
  watched('Watched');

  const FilterGroup(this.label);
  final String label;
}

/// Narrows the videos, one choice from each group. They only apply to videos, so songs, folders and groups drop out while one is on.
enum SearchFilter {
  uhd(FilterGroup.quality, '4K'),
  hd(FilterGroup.quality, '1080p or more'),
  sd(FilterGroup.quality, 'Below 1080p'),
  short(FilterGroup.length, 'Under 10 min'),
  medium(FilterGroup.length, '10 min to 1 hour'),
  long(FilterGroup.length, 'Over 1 hour'),
  small(FilterGroup.size, 'Under 100 MB'),
  mid(FilterGroup.size, '100 MB to 1 GB'),
  big(FilterGroup.size, 'Over 1 GB'),
  week(FilterGroup.date, 'Last 7 days'),
  month(FilterGroup.date, 'Last 30 days'),
  year(FilterGroup.date, 'Last 12 months'),
  unwatched(FilterGroup.watched, 'Not watched yet'),
  started(FilterGroup.watched, 'Started'),
  watched(FilterGroup.watched, 'Watched to the end');

  const SearchFilter(this.group, this.label);
  final FilterGroup group;
  final String label;

  static const _mb = 1024 * 1024;

  bool accepts(VideoItem v, AppStore store) {
    final side = math.min(v.width, v.height); // the shorter side, so portrait clips count the same
    bool within(int days) => v.modified != null && DateTime.now().difference(v.modified!) <= Duration(days: days);
    return switch (this) {
      uhd => side >= 2160,
      hd => side >= 1080,
      sd => side > 0 && side < 1080,
      short => v.duration > Duration.zero && v.duration < const Duration(minutes: 10),
      medium => v.duration >= const Duration(minutes: 10) && v.duration < const Duration(hours: 1),
      long => v.duration >= const Duration(hours: 1),
      small => v.size < 100 * _mb,
      mid => v.size >= 100 * _mb && v.size < 1024 * _mb,
      big => v.size >= 1024 * _mb,
      week => within(7),
      month => within(30),
      year => within(365),
      unwatched => !store.isWatched(v.uri),
      started => !store.isWatched(v.uri) && store.positionOf(v.uri) != null,
      watched => store.isWatched(v.uri),
    };
  }

  /// [now] with this one switched on (in place of another from its group) or off.
  Set<SearchFilter> toggledIn(Set<SearchFilter> now) => {
    for (final f in now)
      if (f.group != group) f,
    if (!now.contains(this)) this,
  };
}

enum SearchKind {
  all('Everything'),
  videos('Videos'),
  music('Music'),
  places('Folders and groups');

  const SearchKind(this.label);
  final String label;
}

class SearchResults {
  const SearchResults({this.folders = const [], this.groups = const [], this.videos = const [], this.songs = const []});
  final List<(String, int)> folders; // name, number of videos
  final List<VideoGroup> groups;
  final List<VideoItem> videos;
  final List<SongItem> songs;
  bool get isEmpty => folders.isEmpty && groups.isEmpty && videos.isEmpty && songs.isEmpty;
}

/// Dots, dashes, slashes and other marks read as spaces, so "spider man" finds "Spider.Man.2002.mkv" and "ac dc" finds "AC/DC".
String _norm(String s) => s.toLowerCase().replaceAll(_marks, ' ');
final _marks = RegExp(r'[^\p{L}\p{N}]+', unicode: true), _digits = RegExp(r'\d+');

/// What a search looks through for each video and song, worked out once: a library doesn't change between two letters typed.
final _texts = Expando<String>();

/// Numbers sort by value, so "Episode 2" comes before "Episode 10".
String _nameKey(String s) => s.toLowerCase().replaceAllMapped(_digits, (m) => m[0]!.padLeft(12, '0'));

List<T> _sorted<T>(Iterable<T> items, String Function(T) name, int Function(T a, T b)? first) {
  final keyed = [for (final x in items) (x, _nameKey(name(x)))];
  keyed.sort((a, b) {
    final c = first?.call(a.$1, b.$1) ?? 0;
    return c != 0 ? c : a.$2.compareTo(b.$2);
  });
  return [for (final (x, _) in keyed) x];
}

/// [list] comes newest first, as the device lists it. [SortBy.match] only means something in a search; here it is by name.
List<VideoItem> sortVideos(List<VideoItem> list, SortBy by, AppStore store) {
  List<VideoItem> on(int Function(VideoItem a, VideoItem b)? first) => _sorted(list, (v) => v.name, first);
  return switch (by) {
    SortBy.newest => list,
    SortBy.oldest => list.reversed.toList(),
    SortBy.match || SortBy.name => on(null),
    SortBy.nameDown => on(null).reversed.toList(),
    SortBy.largest => on((a, b) => b.size.compareTo(a.size)),
    SortBy.smallest => on((a, b) => a.size.compareTo(b.size)),
    SortBy.longest => on((a, b) => b.duration.compareTo(a.duration)),
    SortBy.shortest => on((a, b) => a.duration.compareTo(b.duration)),
    SortBy.played => on((a, b) => store.lastPlayedOf(b.uri).compareTo(store.lastPlayedOf(a.uri))),
  };
}

/// Every word typed has to appear, in any order, in a video's name or folder, a song's title, artist or album,
/// or a folder's or group's name. With no words but a filter or a kind chosen, it lists everything that passes.
SearchResults searchLibrary({
  required String query,
  required Set<SearchFilter> filters,
  required List<VideoItem> videos,
  required List<SongItem> songs,
  required AppStore store,
  SearchKind kind = SearchKind.all,
  SortBy sort = SortBy.match,
}) {
  final words = _norm(query).split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty && filters.isEmpty && kind == SearchKind.all) return const SearchResults();
  bool hit(String text) => words.every(_norm(text).contains);
  bool has(Object item, String Function() text) => words.isEmpty || words.every((_texts[item] ??= _norm(text())).contains);

  bool shows(SearchKind k) => kind == SearchKind.all || kind == k;
  List<T> named<T>(Iterable<T> items, String Function(T) name) {
    final out = _sorted<T>(items, name, null);
    if (sort == SortBy.nameDown) return out.reversed.toList();
    if (sort != SortBy.match || words.isEmpty) return out;
    final first = <T>[], rest = <T>[]; // names that start with it first
    for (final x in out) {
      (_norm(name(x)).startsWith(words.first) ? first : rest).add(x);
    }
    return first..addAll(rest);
  }

  final found = [
    if (shows(SearchKind.videos) || filters.isNotEmpty)
      for (final v in videos)
        if (has(v, () => '${v.name} ${v.folder}') && filters.every((f) => f.accepts(v, store))) v,
  ];
  final v = sort == SortBy.match ? named(found, (v) => v.name) : sortVideos(found, sort, store);
  if (filters.isNotEmpty) return SearchResults(videos: v);

  final count = <String, int>{};
  if (shows(SearchKind.places)) {
    for (final x in videos) {
      count[x.folder] = (count[x.folder] ?? 0) + 1;
    }
  }
  final heard = shows(SearchKind.music) ? songs.where((s) => has(s, () => '${s.title} ${s.artist} ${s.album}')).toList() : const <SongItem>[];
  List<SongItem> songsBy(int Function(SongItem a, SongItem b) first) => _sorted(heard, (s) => s.title, first);
  return SearchResults(
    folders: named([
      for (final e in count.entries)
        if (hit(e.key)) (e.key, e.value),
    ], (f) => f.$1),
    groups: shows(SearchKind.places) ? named(store.groups.where((g) => hit(g.name)), (g) => g.name) : const [],
    videos: v,
    songs: switch (sort) {
      SortBy.largest => songsBy((a, b) => b.size.compareTo(a.size)),
      SortBy.smallest => songsBy((a, b) => a.size.compareTo(b.size)),
      SortBy.longest => songsBy((a, b) => b.duration.compareTo(a.duration)),
      SortBy.shortest => songsBy((a, b) => a.duration.compareTo(b.duration)),
      _ => named(heard, (s) => s.title), // songs carry no date: by name
    },
  );
}
