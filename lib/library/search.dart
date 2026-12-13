import 'dart:math' as math;

import '../platform/device.dart';
import '../store/app_store.dart';

/// Narrows the video results. They only apply to videos, so songs, folders and groups drop out while one is on.
enum SearchFilter {
  uhd('4K'),
  hd('1080p or more'),
  short('Under 10 min'),
  long('Over 1 hour'),
  big('Over 1 GB'),
  unwatched('Not watched yet');

  const SearchFilter(this.label);
  final String label;

  bool accepts(VideoItem v, AppStore store) {
    final side = math.min(v.width, v.height); // the shorter side, so portrait clips count the same
    return switch (this) {
      uhd => side >= 2160,
      hd => side >= 1080,
      short => v.duration > Duration.zero && v.duration < const Duration(minutes: 10),
      long => v.duration >= const Duration(hours: 1),
      big => v.size >= 1024 * 1024 * 1024,
      unwatched => !store.isWatched(v.uri),
    };
  }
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
String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ');

/// Every word typed has to appear, in any order, in a video's name or folder, a song's title, artist or album,
/// or a folder's or group's name. With no words but a filter on, it lists the videos that pass the filter.
SearchResults searchLibrary({
  required String query,
  required Set<SearchFilter> filters,
  required List<VideoItem> videos,
  required List<SongItem> songs,
  required AppStore store,
}) {
  final words = _norm(query).split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty && filters.isEmpty) return const SearchResults();
  bool hit(String text) {
    final t = _norm(text);
    return words.every(t.contains);
  }

  int rank(String name) => words.isNotEmpty && _norm(name).startsWith(words.first) ? 0 : 1; // names that start with it first
  int byName(String a, String b) => a.toLowerCase().compareTo(b.toLowerCase());

  final v = videos.where((v) => hit('${v.name} ${v.folder}') && filters.every((f) => f.accepts(v, store))).toList()
    ..sort((a, b) => rank(a.name) != rank(b.name) ? rank(a.name) - rank(b.name) : byName(a.name, b.name));
  if (filters.isNotEmpty) return SearchResults(videos: v);

  final count = <String, int>{};
  for (final x in videos) {
    count[x.folder] = (count[x.folder] ?? 0) + 1;
  }
  final folders = [
    for (final e in count.entries)
      if (hit(e.key)) (e.key, e.value),
  ]..sort((a, b) => rank(a.$1) != rank(b.$1) ? rank(a.$1) - rank(b.$1) : byName(a.$1, b.$1));
  final groups = store.groups.where((g) => hit(g.name)).toList()..sort((a, b) => byName(a.name, b.name));
  final s = songs.where((s) => hit('${s.title} ${s.artist} ${s.album}')).toList()
    ..sort((a, b) => rank(a.title) != rank(b.title) ? rank(a.title) - rank(b.title) : byName(a.title, b.title));
  return SearchResults(folders: folders, groups: groups, videos: v, songs: s);
}
