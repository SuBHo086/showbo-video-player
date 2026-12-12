import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';

import '../platform/device.dart';
import '../store/app_store.dart';

enum SortBy { newest, name, size, length }

/// The videos on this device, kept fresh; shared by every screen.
class Library extends ChangeNotifier {
  Library(this.store);
  final AppStore store;

  bool? access; // null until checked
  bool loading = false;
  String? error;
  List<VideoItem> videos = const [];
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

  Future<void> scan() async {
    loading = true;
    notifyListeners();
    try {
      if (Platform.isWindows) {
        await _scanDesktop();
      } else {
        if (access == true) videos = await Device.videos();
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
      known = [...videos.map((v) => _raw[v.uri]), ...songs.map((s) => _raw[s.uri])].nonNulls.toList();
    }
    final full = await Device.library(known: known);
    _apply(full.videos, full.songs);
    await file.writeAsString(jsonEncode({'videos': full.videos.map(_plain).toList(), 'songs': full.songs.map(_plain).toList()}));
  }

  final _raw = <String, Map<Object?, Object?>>{}; // uri -> what the search returned, kept to save and to compare next time
  static Map<String, Object?> _plain(Map<Object?, Object?> m) => {for (final e in m.entries) '${e.key}': e.value};

  void _apply(List<Map<Object?, Object?>> v, List<Map<Object?, Object?>> s) {
    _raw
      ..clear()
      ..addEntries([...v, ...s].map((m) => MapEntry(m['uri'] as String, m)));
    if (access == true) videos = [for (final m in v) VideoItem.fromMap(m)];
    if (musicAccess == true) songs = [for (final m in s) SongItem.fromMap(m)];
    loading = videos.isEmpty && songs.isEmpty; // a list on screen: show it, the update continues quietly
    notifyListeners();
  }

  VideoItem? byUri(String uri) => videos.where((v) => v.uri == uri).firstOrNull;

  Map<String, List<VideoItem>> get byFolder {
    final m = <String, List<VideoItem>>{};
    for (final v in videos) {
      (m[v.folder] ??= []).add(v);
    }
    return m;
  }

  /// Deletes files the user chose. Returns true when the system confirmed.
  Future<bool> delete(List<VideoItem> items) async {
    final uris = [for (final v in items) v.uri];
    final ok = await Device.delete(uris);
    if (ok) {
      store.forget(uris);
      videos = videos.where((v) => !uris.contains(v.uri)).toList();
      notifyListeners();
    }
    return ok;
  }

  static List<VideoItem> sorted(List<VideoItem> list, SortBy by) => switch (by) {
    SortBy.newest => list, // the device index already returns newest first
    SortBy.name => [...list]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
    SortBy.size => [...list]..sort((a, b) => b.size.compareTo(a.size)),
    SortBy.length => [...list]..sort((a, b) => b.duration.compareTo(a.duration)),
  };
}
