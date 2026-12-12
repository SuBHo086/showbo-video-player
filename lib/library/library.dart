import 'package:flutter/foundation.dart';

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

  /// Asks once for videos and music together (Android shows one prompt per kind).
  Future<void> requestAccess() async {
    await Device.requestAccess();
    await init();
  }

  Future<void> scan() async {
    loading = true;
    notifyListeners();
    try {
      if (access == true) videos = await Device.videos();
      if (musicAccess == true) songs = await Device.songs();
      error = null;
    } catch (e) {
      error = '$e';
    }
    loading = false;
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
