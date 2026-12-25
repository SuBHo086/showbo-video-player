import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';

import '../platform/device.dart';
import '../store/app_store.dart';

/// The videos on this device, kept fresh; shared by every screen.
class Library extends ChangeNotifier {
  Library(this.store);
  final AppStore store;

  /// Opens the player; set by the main screen, used by pages that only know the library.
  void Function(BuildContext, List<VideoItem>, int)? onPlay;

  bool? access; // null until checked
  bool loading = false;
  String? error;
  List<VideoItem> everything = const []; // with hidden folders and locked videos

  List<VideoItem> _seen = const [];
  Object? _seenFor;
  Map<String, VideoItem>? _byUri;
  Map<String, List<VideoItem>>? _byFolder;

  /// What the library shows: not the folders the user hid, nor the videos they locked.
  List<VideoItem> get videos {
    final now = (everything, store.hiddenRevision);
    if (_seenFor != now) {
      _seenFor = now;
      _byUri = _byFolder = null;
      _seen = store.hiddenFolders.isEmpty && store.locked.isEmpty
          ? everything
          : [
              for (final v in everything)
                if (!store.hiddenFolders.contains(v.folder) && !store.locked.contains(v.uri)) v,
            ];
    }
    return _seen;
  }

  List<VideoItem> get lockedVideos => [
    for (final v in everything)
      if (store.locked.contains(v.uri)) v,
  ];

  /// "name|size" by address, to match a backup made on another device.
  Map<String, String> get files => {for (final v in everything) v.uri: '${v.name}|${v.size}', for (final s in songs) s.uri: '${s.title}|${s.size}'};
  bool? musicAccess;
  List<SongItem> songs = const [];

  Future<void> init() async {
    access = await Device.hasAccess('video');
    musicAccess = await Device.hasAccess('audio');
    notifyListeners();
    if (access! || musicAccess!) await scan();
  }

  /// Asks for one kind at a time: videos from the video library, music from the music tab.
  /// If Android no longer shows its prompt (refused twice), opens ShowBo's settings page and checks again on return.
  Future<void> requestAccess([String kind = 'video']) async {
    if (await Device.requestAccess(kind) == 'blocked') {
      _onReturn ??= AppLifecycleListener(
        onResume: () async {
          _onReturn?.dispose();
          _onReturn = null;
          if (await Device.hasAccess(kind)) await init();
        },
      );
      await Device.openAppSettings();
      return;
    }
    await init();
  }

  AppLifecycleListener? _onReturn;

  Future<void>? _scanning;
  bool _again = false;

  /// One search at a time; a call during one makes it look once more, since what changed may already have been passed.
  Future<void> scan() {
    _again = true;
    return _scanning ??= () async {
      while (_again) {
        _again = false;
        await _scan();
      }
      _scanning = null;
    }();
  }

  Future<void> _scan() async {
    loading = true;
    notifyListeners();
    try {
      if (Platform.isWindows) {
        await _scanDesktop();
      } else {
        if (access == true) everything = await Device.videos();
        if (musicAccess == true) songs = await Device.songs();
      }
      error = null;
    } catch (e) {
      error = '$e';
    }
    loading = false;
    notifyListeners();
  }

  // Desktop has no system media index, so ShowBo keeps its own: the library saved last time shows at once, then one
  // search of the drives brings it up to date, reading details only for new or changed files. The very first time,
  // names show after the quick search and lengths fill in when the full one finishes.
  bool _shown = false;
  Future<void> _scanDesktop() async {
    final file = File('${await Device.filesDir()}${Platform.pathSeparator}library.json');
    var known = const <Object?>[];
    if (!_shown) {
      try {
        final saved = jsonDecode(await file.readAsString()) as Map<String, Object?>;
        _apply((saved['videos'] as List).cast(), (saved['songs'] as List).cast());
        known = [...(saved['videos'] as List), ...(saved['songs'] as List)];
      } catch (_) {
        _apply(const [], const []); // no saved library yet (or unreadable): list names first, details after
        final quick = await Device.library(quick: true);
        _apply(quick.videos, quick.songs);
      }
      _shown = true;
    } else {
      known = [...everything.map((v) => _raw[v.uri]), ...songs.map((s) => _raw[s.uri])].nonNulls.toList();
    }
    final full = await Device.library(known: known);
    _apply(full.videos, full.songs);
    try {
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(jsonEncode({'videos': full.videos.map(_plain).toList(), 'songs': full.songs.map(_plain).toList()}));
      await tmp.rename(file.path);
    } on FileSystemException {
      return; // only the list kept for a quick start: the next search writes it again
    }
  }

  final _raw = <String, Map<Object?, Object?>>{}; // uri -> what the search returned, kept to save and to compare next time
  static Map<String, Object?> _plain(Map<Object?, Object?> m) => {for (final e in m.entries) '${e.key}': e.value};

  void _apply(List<Map<Object?, Object?>> v, List<Map<Object?, Object?>> s) {
    _raw
      ..clear()
      ..addEntries([...v, ...s].map((m) => MapEntry(m['uri'] as String, m)));
    if (access == true) everything = [for (final m in v) VideoItem.fromMap(m)];
    if (musicAccess == true) songs = [for (final m in s) SongItem.fromMap(m)];
    loading = everything.isEmpty && songs.isEmpty; // a list on screen: show it, the update continues quietly
    notifyListeners();
  }

  VideoItem? byUri(String uri) {
    final all = videos; // first: it drops the lookup when the list has changed
    return (_byUri ??= {for (final v in all) v.uri: v})[uri];
  }

  /// By name of the folder.
  Map<String, List<VideoItem>> get byFolder {
    final all = videos;
    if (_byFolder case final m?) return m;
    final m = <String, List<VideoItem>>{};
    for (final v in all) {
      (m[v.folder] ??= []).add(v);
    }
    final names = [for (final n in m.keys) (n.toLowerCase(), n)]..sort((a, b) => a.$1.compareTo(b.$1));
    return _byFolder = {for (final (_, n) in names) n: m[n]!};
  }

  /// Deletes files the user chose. Returns true when the system confirmed.
  Future<bool> delete(List<VideoItem> items) async {
    final uris = [for (final v in items) v.uri];
    final ok = await Device.delete(uris);
    if (ok) {
      store.forget(uris);
      final gone = uris.toSet();
      everything = everything.where((v) => !gone.contains(v.uri)).toList();
      if (_scanning != null) _again = true; // that search may have seen the files before they went
      notifyListeners();
    }
    return ok;
  }
}
