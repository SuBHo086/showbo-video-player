import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:showbo/engine/codec_sniff.dart';

/// Bytes of an MP4/MOV 'stsd' box holding one sample entry with [tag], surrounded by filler.
Uint8List mp4(List<String> tags) {
  final b = BytesBuilder()..add(List.filled(300, 7));
  for (final t in tags) {
    b
      ..add([0, 0, 0, 40])
      ..add('stsd'.codeUnits)
      ..add([0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 24])
      ..add(t.codeUnits)
      ..add(List.filled(40, 0));
  }
  return b.toBytes();
}

Uint8List mkv(List<String> ids) => Uint8List.fromList([
  ...List.filled(200, 1),
  for (final id in ids) ...[0x86, id.length, ...id.codeUnits, 0, 0],
]);

final empty = Uint8List(0);

void main() {
  test('H.264 and other 8-bit-only codecs go straight to the fast path', () {
    expect(sniffCodec(mp4(['avc1', 'mp4a']), empty), FastPath.safe);
    expect(sniffCodec(empty, mp4(['avc1', 'mp4a'])), FastPath.safe, reason: 'MP4 with its header at the end');
    expect(sniffCodec(mkv(['V_MPEG4/ISO/AVC', 'A_AAC']), empty), FastPath.safe);
    expect(sniffCodec(mkv(['V_MPEG2']), empty), FastPath.safe);
  });

  test('codecs that can be 10-bit take the copy period', () {
    expect(sniffCodec(mp4(['hvc1', 'mp4a']), empty), FastPath.unsure, reason: 'HEVC MOV from a phone');
    expect(sniffCodec(mp4(['hev1']), empty), FastPath.unsure);
    expect(sniffCodec(mp4(['dvh1']), empty), FastPath.unsure, reason: 'Dolby Vision');
    expect(sniffCodec(mp4(['av01']), empty), FastPath.unsure);
    expect(sniffCodec(mkv(['V_MPEGH/ISO/HEVC', 'A_OPUS']), empty), FastPath.unsure);
    expect(sniffCodec(mkv(['V_VP9']), empty), FastPath.unsure);
    expect(sniffCodec(mkv(['V_AV1']), empty), FastPath.unsure);
  });

  test('any doubt means the copy period', () {
    expect(sniffCodec(mp4(['avc1', 'hvc1']), empty), FastPath.unsure, reason: 'two video tracks, one HEVC');
    expect(sniffCodec(mkv(['V_MPEG4/ISO/AVC', 'V_MPEGH/ISO/HEVC']), empty), FastPath.unsure);
    expect(sniffCodec(mp4(['mp4a']), empty), FastPath.unsure, reason: 'no video found');
    expect(sniffCodec(Uint8List.fromList(List.filled(5000, 9)), empty), FastPath.unsure, reason: 'unrecognised file');
    expect(sniffCodec(empty, empty), FastPath.unsure);
  });

  test('a file that cannot be read means the copy period', () async {
    expect(await sniffFile(r'Z:\no\such\file.mp4'), FastPath.unsure);
  });
}
