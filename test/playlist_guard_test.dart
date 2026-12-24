import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:showbo/engine/playlist_guard.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('showbo_guard'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<bool> refused(List<int> bytes) {
    final f = File('${dir.path}${Platform.pathSeparator}movie.mp4')..writeAsBytesSync(bytes);
    return isNotMedia(f.uri);
  }

  const m3u = '#EXTM3U\n#EXTINF:5,x\nhttp://127.0.0.1/x\n';
  List<int> id3(int n, List<int> body) => [0x49, 0x44, 0x33, 4, 0, 0, 0, 0, n >> 7, n & 127, ...List.filled(n, 0), ...body];

  test('playlists, manifests and cue sheets are refused, whatever they are called', () async {
    for (final t in [
      m3u,
      '  $m3u',
      '#EXTM3U\n#\u0001\nhttp://127.0.0.1/x\n', // binary data after the first word
      '\n\n[PlayList]\n;\u0001\nFile1=http://127.0.0.1/x\n',
      '[Reference]\r\nRef1=http://127.0.0.1/x\r\n',
      '[InternetShortcut]\r\nURL=http://127.0.0.1/x\r\n',
      '# mpv EDL v0\nhttp://127.0.0.1/x\n',
      "ffconcat version 1.0\nfile 'http://127.0.0.1/x'\n",
      'REM \u0001\nFILE "x.wav" WAVE\n',
      '<?xml version="1.0"?>\n<MPD profiles="urn:mpeg:dash:profile:isoff-live:2011"></MPD>',
    ]) {
      expect(await refused(utf8.encode(t)), isTrue, reason: t);
    }
    expect(await refused([0xEF, 0xBB, 0xBF, ...utf8.encode(m3u)]), isTrue, reason: 'UTF-8 mark');
    expect(
      await refused([
        0xFF,
        0xFE,
        for (final c in m3u.codeUnits) ...[c, 0],
      ]),
      isTrue,
      reason: 'UTF-16 LE',
    );
    expect(
      await refused([
        0xFE,
        0xFF,
        for (final c in m3u.codeUnits) ...[0, c],
      ]),
      isTrue,
      reason: 'UTF-16 BE',
    );
    expect(await refused(id3(9000, utf8.encode(m3u))), isTrue, reason: 'behind a song tag');
  });

  test('archives are refused, also a ZIP with something in front of it', () async {
    final end = [0x50, 0x4B, 5, 6, ...List.filled(18, 0)];
    expect(await refused([0x50, 0x4B, 3, 4, 0, 0]), isTrue);
    expect(await refused([...'Rar!'.codeUnits, 0x1A, 7, 0]), isTrue);
    expect(await refused([0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]), isTrue);
    expect(await refused([...List.filled(12000, 1), ...end]), isTrue);
    expect(await refused([...List.filled(32769, 0), ...'CD001'.codeUnits, 1, 0]), isTrue, reason: 'disc image');
  });

  test('addresses that are not a file on this device are refused', () async {
    for (final u in ['http://127.0.0.1/x.mp4', 'rtsp://127.0.0.1/x', 'edl://x', 'archive://x']) {
      expect(await isNotMedia(Uri.parse(u)), isTrue, reason: u);
    }
  });

  test('real media, empty and missing files go to the engine', () async {
    expect(await refused([0, 0, 0, 24, ...'ftypmp42'.codeUnits, 0, 0, 0, 0]), isFalse);
    expect(await refused(id3(300, [0xFF, 0xFB, 0x90, 0, 0, 0])), isFalse, reason: 'an MP3 with a tag');
    expect(await refused(const []), isFalse);
    expect(await isNotMedia(Uri.file('${dir.path}${Platform.pathSeparator}gone.mp4')), isFalse);
  });

  test('a file that cannot be read is left to the engine', () async {
    expect(await leadsElsewhere((_, _) async => null), isFalse);
    expect(looksLikeText(Uint8List(0)), isFalse);
  });
}
