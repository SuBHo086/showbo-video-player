import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

/// What a file's video codec says about copy-free decoding on Windows, read from the file's own header.
enum FastPath {
  /// Only codecs whose hardware frames are always 8-bit (H.264, MPEG-2, MPEG-4, VC-1, VP8): copy-free is safe.
  safe,

  /// HEVC, VP9 or AV1 (can be 10-bit), or nothing recognisable: open copying frames first.
  unsure,
}

/// Codec tags in MP4/MOV sample descriptions (the 4 bytes naming each track's format).
const _mp4Safe = {'avc1', 'avc2', 'avc3', 'avc4', 'mp4v', 'mp2v', 'mpg2', 'vc-1', 'wvc1', 'xvid', 'jpeg', 'mjpa', 'mjpb', 'vp08'};
const _mp4Risky = {'hvc1', 'hev1', 'dvh1', 'dvhe', 'dva1', 'dvav', 'vp09', 'av01'};

/// Matroska codec IDs (MKV, WebM).
const _mkvSafe = ['V_MPEG4/ISO/AVC', 'V_MPEG2', 'V_MPEG1', 'V_MPEG4/ISO/ASP', 'V_MPEG4/ISO/SP', 'V_MS/VFW/FOURCC', 'V_VP8', 'V_MJPEG'];
const _mkvRisky = ['V_MPEGH/ISO/HEVC', 'V_VP9', 'V_AV1'];

/// Looks at the bytes from the start (and, for MP4/MOV, the end) of a file. Safe only when a safe video codec is
/// found and no risky one is anywhere in what was read: a wrong "safe" would freeze the window on a 10-bit file.
FastPath sniffCodec(Uint8List head, Uint8List tail) => _sniff(head, tail) ?? FastPath.unsure;

/// Null when no video codec was found at all in the bytes given.
FastPath? _sniff(Uint8List head, Uint8List tail) {
  final found = <String>{};
  for (final b in [head, tail]) {
    // MP4/MOV: 'stsd' box → version/flags (4) → entry count (4) → entry size (4) → format tag (4).
    for (var i = _indexOf(b, _stsd, 0); i >= 0; i = _indexOf(b, _stsd, i + 4)) {
      if (i + 20 <= b.length) found.add(String.fromCharCodes(b.sublist(i + 16, i + 20)).toLowerCase());
    }
  }
  final mkvSafe = _mkvSafe.any((id) => _indexOf(head, id.codeUnits, 0) >= 0);
  final mkvRisky = _mkvRisky.any((id) => _indexOf(head, id.codeUnits, 0) >= 0);
  if (mkvRisky || found.any(_mp4Risky.contains)) return FastPath.unsure;
  if (mkvSafe || found.any(_mp4Safe.contains)) return FastPath.safe;
  return null;
}

/// Reads the first 1 MB of a local file (MKV, and MP4/MOV saved for streaming, name their codecs there) and,
/// only if no codec was found, the last 2 MB (MP4/MOV straight from cameras and phones). Unsure if unreadable.
Future<FastPath> sniffFile(String path) async {
  const first = 1024 * 1024, last = 2 * 1024 * 1024;
  RandomAccessFile? f;
  try {
    f = await File(path).open();
    final size = await f.length();
    final head = await f.read(first);
    // Trust the start alone only if the codec list really is there (an MKV, or an MP4 whose 'moov' header is at
    // the start); in raw video data a byte pattern could look like a codec tag by chance.
    final mkv = head.length >= 4 && head[0] == 0x1A && head[1] == 0x45 && head[2] == 0xDF && head[3] == 0xA3;
    final early = mkv || _indexOf(head, _moov, 0) >= 0 ? _sniff(head, Uint8List(0)) : null;
    if (early != null || size <= first) return early ?? sniffCodec(head, Uint8List(0));
    await f.setPosition(size - last < first ? first : size - last);
    final tail = await f.read(last);
    return await Isolate.run(() => sniffCodec(head, tail)); // a few MB of searching: off the interface thread
  } catch (_) {
    return FastPath.unsure;
  } finally {
    await f?.close();
  }
}

const _stsd = [0x73, 0x74, 0x73, 0x64]; // 'stsd'
const _moov = [0x6D, 0x6F, 0x6F, 0x76]; // 'moov'

int _indexOf(Uint8List b, List<int> p, int from) {
  outer:
  for (var i = from; i <= b.length - p.length; i++) {
    for (var j = 0; j < p.length; j++) {
      if (b[i + j] != p[j]) continue outer;
    }
    return i;
  }
  return -1;
}
