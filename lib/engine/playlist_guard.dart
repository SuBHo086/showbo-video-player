import 'dart:io';
import 'dart:typed_data';

import '../platform/device.dart';

/// The engine also opens playlists, streaming manifests and archives, whatever the file is called, and then goes to the addresses
/// written inside: a "movie.mp4" like that made the Windows app go online. ShowBo plays media files only, so these never reach it.
const _window = 4096;

/// Whether [uri] is something other than a media file on this device. A file that can't be read is left to the engine, which says why.
Future<bool> isNotMedia(Uri uri) async {
  if (uri.isScheme('content')) return leadsElsewhere((at, n) => Device.readBytes(uri.toString(), at, n)); // no archives in Android's engine
  if (!uri.isScheme('file')) return true; // a web address, or one of the engine's own (edl://, concat:)
  RandomAccessFile? f;
  try {
    final file = f = await File(uri.toFilePath()).open();
    Future<Uint8List> read(int at, int n) async {
      await file.setPosition(at);
      return file.read(n);
    }

    if (await leadsElsewhere(read)) return true;
    final size = await file.length(), tail = size < 16384 ? size : 16384; // as far back as the engine looks for a ZIP's index
    return isArchive(await read(0, 8), await read(32769, 5), await read(size - tail, tail));
  } catch (_) {
    return false;
  } finally {
    await f?.close();
  }
}

/// The check itself, on whatever [read] (offset, length) gives.
Future<bool> leadsElsewhere(Future<Uint8List?> Function(int at, int length) read) async {
  final head = await read(0, _window);
  if (head == null) return false;
  if (looksLikeText(head)) return true;
  // The engine skips an ID3 tag before it decides what a file is, so a playlist can hide behind one.
  if (head.length < 10 || head[0] != 0x49 || head[1] != 0x44 || head[2] != 0x33) return false;
  final size = (head[6] & 0x7f) << 21 | (head[7] & 0x7f) << 14 | (head[8] & 0x7f) << 7 | (head[9] & 0x7f);
  final rest = await read(10 + size + (head[5] & 0x10 != 0 ? 10 : 0), _window);
  return rest != null && looksLikeText(rest);
}

/// ZIP, RAR, 7-Zip, gzip, bzip2 and xz, also inside a program file; [disc] is where a disc image names itself. A ZIP is read from
/// its end, so anything can stand before it.
bool isArchive(Uint8List head, Uint8List disc, Uint8List tail) {
  final h = String.fromCharCodes(head);
  const starts = ['PK', 'Rar!', 'RE~^', '7z\u00BC\u00AF', '\u001F\u008B', 'BZh', '\u00FD7zXZ', 'MZ', '\u007FELF'];
  return starts.any(h.startsWith) || String.fromCharCodes(disc) == 'CD001' || String.fromCharCodes(tail).contains('PK\u0005\u0006\u0000\u0000\u0000\u0000');
}

/// First words the engine recognises even when binary data follows them: playlists, then cue sheet commands.
final _opening = RegExp(
  r'^(#EXTM3U|# mpv EDL|ffconcat|\[reference\]|\[playlist\]|\[internetshortcut\]|'
  r'(FILE|TRACK|INDEX|TITLE|CATALOG|CDTEXTFILE|FLAGS|ISRC|PERFORMER|POSTGAP|PREGAP|REM|SONGWRITER|MESSAGE)\s)',
  caseSensitive: false,
);

/// True for a playlist, manifest or any other text. Every real video and song has control bytes near its start; text has none.
bool looksLikeText(Uint8List b) {
  if (b.isEmpty) return false;
  var s = String.fromCharCodes(b);
  if (b.length >= 2 && (b[0] == 0xFF && b[1] == 0xFE || b[0] == 0xFE && b[1] == 0xFF)) {
    final d = ByteData.sublistView(b), order = b[0] == 0xFF ? Endian.little : Endian.big; // UTF-16
    s = String.fromCharCodes([for (var i = 2; i + 1 < b.length; i += 2) d.getUint16(i, order)]);
  } else if (s.startsWith('\u00EF\u00BB\u00BF')) {
    s = s.substring(3); // UTF-8 mark
  }
  return !s.codeUnits.any((c) => c < 32 && (c < 9 || c > 13)) || _opening.hasMatch(s.replaceFirst(RegExp(r'^[\s\u00C2]+'), ''));
}
