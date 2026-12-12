import 'package:flutter_test/flutter_test.dart';
import 'package:showbo/library/auto_groups.dart';
import 'package:showbo/music/lyrics.dart';
import 'package:showbo/platform/device.dart';

VideoItem v(String name) => VideoItem(id: 0, uri: name, name: name, folder: '', duration: Duration.zero, size: 0, width: 0, height: 0);

void main() {
  test('synced lyrics: timestamps, repeats, offset, word stamps, current line', () {
    final l = Lyrics.parse('[ar:Someone]\n[offset:500]\n[00:10.50]Hello\n[00:05.00][00:20.00]Chorus <00:21.00>line\n')!;
    expect(l.synced, isTrue);
    expect([for (final x in l.lines) x.text], ['Chorus line', 'Hello', 'Chorus line']);
    expect(l.lines.first.time, const Duration(milliseconds: 4500));
    expect(l.indexAt(const Duration(seconds: 1)), -1);
    expect(l.indexAt(const Duration(seconds: 11)), 1);
    expect(l.indexAt(const Duration(minutes: 5)), 2);
  });

  test('plain lyrics keep their lines; empty text is none', () {
    final l = Lyrics.parse('\nFirst line\n\nSecond line\n\n')!;
    expect(l.synced, isFalse);
    expect([for (final x in l.lines) x.text], ['First line', '', 'Second line']);
    expect(Lyrics.parse(' \n \n'), isNull);
  });

  test('auto groups find series and film sets, not camera files', () {
    final g = suggestGroups([
      v('The.Hunger.Games.2012.1080p.BluRay.mkv'),
      v('The Hunger Games Catching Fire (2013).mp4'),
      v('The Hunger Games - Mockingjay Part 1.mkv'),
      v('The Hunger Games - Mockingjay Part 2.mkv'),
      v('[SubsPlease] One Piece - 1001 (1080p) [ABCD].mkv'),
      v('One Piece Episode 1002.mp4'),
      v('One_Piece_E1003.mp4'),
      v('one piece 1004.mkv'),
      v('VID_20240101_123456.mp4'),
      v('VID_20240102_120000.mp4'),
      v('Avengers Endgame.mp4'),
      v('Avengers Infinity War.mp4'),
      v('Harry Potter and the Philosopher Stone.mp4'),
      v('Harry Potter and the Chamber of Secrets.mp4'),
      v('Harry and Meghan.mp4'),
      v('Holiday.mp4'),
    ]);
    expect(g.keys.toSet(), {'Hunger Games', 'One Piece', 'Avengers', 'Harry Potter'});
    expect(g['Hunger Games'], hasLength(4));
    expect(g['One Piece'], hasLength(4));
    expect(g['Harry Potter'], hasLength(2));
  });
}
