import 'package:flutter/foundation.dart';

@immutable
class LyricLine {
  const LyricLine(this.time, this.text);
  final Duration? time; // null for plain (unsynced) lyrics
  final String text;
}

/// Song lyrics: synced (.lrc timestamps, highlighted line by line) or plain text.
@immutable
class Lyrics {
  Lyrics(this.lines) : synced = lines.isNotEmpty && lines.every((l) => l.time != null);
  final List<LyricLine> lines;
  final bool synced;

  static final _stamp = RegExp(r'\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]');
  static final _meta = RegExp(r'^\[([a-zA-Z]+):(.*)\]$');
  static final _wordStamp = RegExp(r'<\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?>'); // enhanced LRC, per word

  /// Null when [text] has no words.
  static Lyrics? parse(String text) {
    var offset = Duration.zero;
    final timed = <LyricLine>[];
    final plain = <String>[];
    for (final raw in text.replaceAll('\r', '').split('\n')) {
      final line = raw.trim();
      final stamps = _stamp.allMatches(line).toList();
      if (stamps.isEmpty) {
        final m = _meta.firstMatch(line);
        if (m == null) {
          plain.add(line);
        } else if (m.group(1)!.toLowerCase() == 'offset') {
          offset = Duration(milliseconds: int.tryParse(m.group(2)!.trim()) ?? 0); // positive = show earlier
        }
        continue;
      }
      final words = line.replaceAll(_stamp, '').replaceAll(_wordStamp, '').trim();
      for (final s in stamps) {
        final ms = int.parse((s.group(3) ?? '0').padRight(3, '0'));
        final t = Duration(minutes: int.parse(s.group(1)!), seconds: int.parse(s.group(2)!), milliseconds: ms) - offset;
        timed.add(LyricLine(t.isNegative ? Duration.zero : t, words));
      }
    }
    if (timed.isNotEmpty) {
      timed.sort((a, b) => a.time!.compareTo(b.time!));
      return Lyrics(timed);
    }
    while (plain.isNotEmpty && plain.first.isEmpty) {
      plain.removeAt(0);
    }
    while (plain.isNotEmpty && plain.last.isEmpty) {
      plain.removeLast();
    }
    return plain.isEmpty ? null : Lyrics([for (final l in plain) LyricLine(null, l)]);
  }

  /// The line being sung at [t], or -1 before the first.
  int indexAt(Duration t) {
    var lo = 0, hi = lines.length - 1, found = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (lines[mid].time! <= t) {
        found = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return found;
  }
}
