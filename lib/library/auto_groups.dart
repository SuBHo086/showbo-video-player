import '../platform/device.dart';

/// Suggests groups for series and movie sets, e.g. four "One Piece" episodes or the "Hunger Games" films.
/// Runs on the phone, from the video titles.
// shortcut: reads titles, not the picture. Grouping by what is on screen needs a local vision model the user imports.
Map<String, List<VideoItem>> suggestGroups(List<VideoItem> videos) {
  final byFirst = <String, List<(VideoItem, List<String>)>>{};
  for (final v in videos) {
    final w = titleWords(v.name);
    if (w.isEmpty || _junk.contains(w.first) || w.first.length < 3) continue;
    (byFirst[w.first] ??= []).add((v, w));
  }
  final out = <String, List<VideoItem>>{};
  for (final bucket in byFirst.values) {
    if (bucket.length < 2) continue;
    final prefix = _commonPrefix([for (final (_, w) in bucket) w]);
    if (prefix.length >= 2) {
      out[_title(prefix)] = [for (final (v, _) in bucket) v];
      continue;
    }
    // Different second words: keep two-word series apart ("Harry Potter" vs "Harry and Meghan").
    final byTwo = <String, List<VideoItem>>{};
    for (final (v, w) in bucket) {
      if (w.length >= 2) (byTwo['${w[0]} ${w[1]}'] ??= []).add(v);
    }
    byTwo.removeWhere((_, l) => l.length < 2);
    for (final e in byTwo.entries) {
      out[_title(e.key.split(' '))] = e.value;
    }
    final rest = [
      for (final (v, _) in bucket)
        if (!byTwo.values.any((l) => l.contains(v))) v,
    ];
    final word = prefix.single;
    if (rest.length >= 2 && word.length >= 4 && !_common.contains(word)) out[_title([word])] = rest;
  }
  return out;
}

/// The words that name the show or film: no extension, tags, years, quality, episode or part numbers.
List<String> titleWords(String fileName) {
  var s = fileName.toLowerCase().replaceFirst(RegExp(r'\.[a-z0-9]{2,4}$'), '');
  s = s.replaceAll(RegExp(r'\[[^\]]*\]|\([^)]*\)|\{[^}]*\}'), ' ').replaceAll("'", '').replaceAll(RegExp(r'[^a-z0-9]+'), ' ');
  final cut = RegExp(
    r'\b(s\d{1,2}\s?e\d{1,4}|s\d{1,2}|season|ep|episode|e\d{1,4}|\d{1,2}x\d{1,3}|part|pt|chapter|vol|volume|(19|20)\d\d|\d{3,4}p|4k|uhd|hdr|x26[45]|h26[45]|hevc|webrip|web|bluray|brrip|hdrip|dvdrip|hdtv|aac|10bit)\b',
  ).firstMatch(s);
  if (cut != null) s = s.substring(0, cut.start);
  final words = s.split(' ').where((w) => w.isNotEmpty && !w.contains(RegExp(r'\d'))).toList();
  while (words.isNotEmpty && const {'the', 'a', 'an'}.contains(words.first)) {
    words.removeAt(0);
  }
  return words;
}

List<String> _commonPrefix(List<List<String>> all) {
  final first = all.first;
  var n = first.length;
  for (final w in all.skip(1)) {
    var i = 0;
    while (i < n && i < w.length && w[i] == first[i]) {
      i++;
    }
    n = i;
  }
  return first.sublist(0, n);
}

String _title(List<String> words) => [for (final w in words) w[0].toUpperCase() + w.substring(1)].join(' ');

// Camera, screen-recorder and messenger file names share a prefix but aren't a series.
const _junk = {
  'vid',
  'video',
  'img',
  'mov',
  'pxl',
  'dsc',
  'gopr',
  'screenrecorder',
  'screen',
  'record',
  'recording',
  'whatsapp',
  'wa',
  'telegram',
  'signal',
  'snapchat',
  'capture',
  'clip',
  'trim',
  'output',
  'export',
  'movie',
  'film',
  'new',
};
const _common = {
  'how',
  'what',
  'when',
  'why',
  'who',
  'my',
  'your',
  'our',
  'this',
  'that',
  'love',
  'best',
  'top',
  'first',
  'last',
  'live',
  'official',
  'full',
  'and',
  'from',
  'with',
};
