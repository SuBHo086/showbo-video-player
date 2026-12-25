import 'package:flutter/material.dart' hide Text;

import '../library/library.dart';
import '../music/music_controller.dart';
import '../platform/device.dart';
import '../store/app_store.dart';
import 'format.dart';
import 'music_screen.dart' show Art;
import 'widgets.dart';
import 'lang.dart';

/// The ⋮ of a song: play next, add to the queue or a playlist, share.
class SongMenu extends StatelessWidget {
  const SongMenu({super.key, required this.song, required this.music});
  final SongItem song;
  final MusicController music;

  @override
  Widget build(BuildContext context) => PopupMenuButton<String>(
    tooltip: tr('More'),
    onSelected: (a) {
      switch (a) {
        case 'next':
          music.playNext(song);
        case 'queue':
          music.addToQueue(song);
        case 'playlist':
          addToPlaylist(context, music.store, song);
        case 'share':
          Device.share([song.uri]);
      }
      if (a == 'next' || a == 'queue') {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(a == 'next' ? 'Plays next' : 'Added to the end of the queue')));
      }
    },
    itemBuilder: (_) => const [
      PopupMenuItem(value: 'next', child: Text('Play next')),
      PopupMenuItem(value: 'queue', child: Text('Add to the queue')),
      PopupMenuItem(value: 'playlist', child: Text('Add to playlist…')),
      PopupMenuItem(value: 'share', child: Text('Share')),
    ],
  );
}

Future<void> addToPlaylist(BuildContext context, AppStore store, SongItem song) => showPanel<void>(
  context,
  (_) => ListenableBuilder(
    listenable: store,
    builder: (ctx, _) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          SectionHeader('Add "${song.title}" to', icon: Icons.playlist_add_rounded),
          for (final p in store.playlists)
            CheckboxListTile(value: p.uris.contains(song.uri), title: Name(p.name), onChanged: (_) => store.toggleInGroup(p, song.uri)),
          ListTile(
            leading: const Icon(Icons.add_rounded),
            title: const Text('New playlist'),
            onTap: () async {
              final n = await askName(ctx, 'New playlist');
              if (n != null) store.toggleInGroup(store.createGroup(n, songs: true), song.uri);
            },
          ),
        ],
      ),
    ),
  ),
);

/// The user's playlists.
class Playlists extends StatelessWidget {
  const Playlists({super.key, required this.library, required this.store, required this.onOpen, this.padding = EdgeInsets.zero});
  final Library library;
  final AppStore store;
  final void Function(VideoGroup) onOpen;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) => ListView(
      padding: padding,
      children: [
        ListTile(
          leading: const Icon(Icons.add_rounded),
          title: const Text('New playlist'),
          onTap: () async {
            final n = await askName(context, 'New playlist');
            if (n != null) store.createGroup(n, songs: true);
          },
        ),
        if (store.playlists.isEmpty) const Note('None yet. Add songs from the ⋮ menu on any song.'),
        for (final p in store.playlists)
          ListTile(
            leading: const Icon(Icons.queue_music_rounded),
            title: Name(p.name),
            subtitle: Text('${p.uris.length} ${p.uris.length == 1 ? 'song' : 'songs'}'),
            onTap: () => onOpen(p),
            trailing: PopupMenuButton<String>(
              tooltip: tr('Playlist options'),
              onSelected: (a) async {
                if (a == 'rename') {
                  final n = await askName(context, 'Rename playlist', initial: p.name);
                  if (n != null) store.renameGroup(p, n);
                } else if (await confirm(context, 'Delete "${p.name}"?', 'Only the playlist is removed. Your songs stay on the device.', 'Delete playlist')) {
                  store.deleteGroup(p);
                }
              },
              itemBuilder: (_) => const [PopupMenuItem(value: 'rename', child: Text('Rename')), PopupMenuItem(value: 'delete', child: Text('Delete playlist'))],
            ),
          ),
      ],
    ),
  );
}

/// One playlist: tap to play from there, drag to reorder.
class PlaylistView extends StatelessWidget {
  const PlaylistView({super.key, required this.playlist, required this.library, required this.music, required this.onPlay});
  final VideoGroup playlist;
  final Library library;
  final MusicController music;
  final void Function(List<SongItem>, int) onPlay;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([music.store, library, music]),
    builder: (context, _) {
      final byUri = {for (final s in library.songs) s.uri: s};
      final songs = [for (final u in playlist.uris) ?byUri[u]], gone = playlist.uris.length - songs.length;
      if (songs.isEmpty) return ListView(children: const [Note('No songs here. Add some from the ⋮ menu on any song.')]);
      return ReorderableListView.builder(
        buildDefaultDragHandles: false,
        header: gone == 0 ? null : Note('$gone saved songs are no longer on this device.'),
        itemCount: songs.length,
        onReorderItem: (from, to) => music.store.moveInGroup(playlist, playlist.uris.indexOf(songs[from].uri), playlist.uris.indexOf(songs[to].uri)),
        itemBuilder: (context, i) {
          final s = songs[i];
          return ListTile(
            key: ValueKey(s.uri),
            leading: Art(song: s, size: 40),
            title: Name(s.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text('${s.artist} · ${formatTime(s.duration)}', maxLines: 1, overflow: TextOverflow.ellipsis),
            selected: music.song?.uri == s.uri,
            onTap: () => onPlay(songs, i),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(tooltip: tr('Remove'), icon: const Icon(Icons.close_rounded), onPressed: () => music.store.toggleInGroup(playlist, s.uri)),
                ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_indicator_rounded)),
              ],
            ),
          );
        },
      );
    },
  );
}
