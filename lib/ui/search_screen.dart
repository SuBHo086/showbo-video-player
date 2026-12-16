import 'package:flutter/material.dart' hide Thumb;

import '../library/library.dart';
import '../library/search.dart';
import '../platform/device.dart';
import '../store/app_store.dart';
import 'format.dart';
import 'library_screen.dart' show Thumb;
import 'tokens.dart';
import 'widgets.dart';

/// One search for everything on the device: videos, music, folders and groups, with filters for the videos.
class SearchScreen extends StatefulWidget {
  const SearchScreen({
    super.key,
    required this.library,
    required this.store,
    required this.onPlayVideo,
    required this.onPlaySong,
    required this.onOpenFolder,
    required this.onOpenGroup,
  });
  final Library library;
  final AppStore store;
  final void Function(List<VideoItem> videos, int index) onPlayVideo;
  final void Function(List<SongItem> songs, int index) onPlaySong;
  final void Function(String folder) onOpenFolder; // called after this screen has closed
  final void Function(VideoGroup group) onOpenGroup;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _text = TextEditingController();
  final _filters = <SearchFilter>{};

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _openAndClose(VoidCallback open) {
    Navigator.of(context).pop();
    open();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Listenable.merge([widget.library, widget.store, _text]),
      builder: (context, _) {
        final lib = widget.library;
        final res = searchLibrary(query: _text.text, filters: _filters, videos: lib.videos, songs: lib.songs, store: widget.store);
        final rows = <Object>[
          if (res.folders.isNotEmpty) ...['Folders · ${res.folders.length}', ...res.folders],
          if (res.groups.isNotEmpty) ...['Groups · ${res.groups.length}', ...res.groups],
          if (res.videos.isNotEmpty) ...['Videos · ${res.videos.length}', ...res.videos],
          if (res.songs.isNotEmpty) ...['Music · ${res.songs.length}', ...res.songs],
        ];
        final searching = _text.text.trim().isNotEmpty || _filters.isNotEmpty;
        return PageScaffold(
          appBar: AppBar(
            titleSpacing: 0,
            title: TextField(
              controller: _text,
              autofocus: true,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Search videos, music, folders, groups',
                border: InputBorder.none,
                suffixIcon: _text.text.isEmpty ? null : IconButton(tooltip: 'Clear search', icon: const Icon(Icons.close_rounded), onPressed: _text.clear),
              ),
            ),
          ),
          body: Column(
            children: [
              SizedBox(
                height: 48,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: Tokens.pad),
                  children: [
                    for (final f in SearchFilter.values)
                      Padding(
                        padding: const EdgeInsets.only(right: Tokens.gap),
                        child: FilterChip(
                          label: Text(f.label),
                          selected: _filters.contains(f),
                          onSelected: (on) => setState(() => on ? _filters.add(f) : _filters.remove(f)),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: !searching
                    ? ListView(
                        children: const [
                          Note('Type a name, an artist or a folder. Words can come in any order. Use the filters to find big, long or new videos.'),
                        ],
                      )
                    : rows.isEmpty
                    ? ListView(children: [Note(_text.text.trim().isEmpty ? 'No videos match these filters.' : 'Nothing matches "${_text.text.trim()}".')])
                    : ListView.builder(
                        itemCount: rows.length,
                        itemBuilder: (context, i) {
                          final r = rows[i];
                          return switch (r) {
                            String h => Padding(
                              padding: const EdgeInsets.fromLTRB(Tokens.pad * 1.5, Tokens.pad, Tokens.pad, Tokens.gap / 2),
                              child: Text(h, style: Theme.of(context).textTheme.titleSmall?.copyWith(color: cs.primary)),
                            ),
                            (String name, int n) => ListTile(
                              leading: const Icon(Icons.folder_rounded),
                              title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: Text('$n ${n == 1 ? 'video' : 'videos'}'),
                              onTap: () => _openAndClose(() => widget.onOpenFolder(name)),
                            ),
                            VideoGroup g => ListTile(
                              leading: const Icon(Icons.bookmarks_rounded),
                              title: Text(g.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: Text('${g.uris.length} ${g.uris.length == 1 ? 'video' : 'videos'}'),
                              onTap: () => _openAndClose(() => widget.onOpenGroup(g)),
                            ),
                            VideoItem v => ListTile(
                              leading: Thumb(item: v, store: widget.store, width: 96),
                              title: Text(v.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                              subtitle: Text([v.folder, ?v.quality, if (v.duration > Duration.zero) formatTime(v.duration)].join(' · ')),
                              onTap: () => widget.onPlayVideo(res.videos, res.videos.indexOf(v)),
                            ),
                            SongItem s => ListTile(
                              leading: const CircleAvatar(child: Icon(Icons.music_note_rounded)),
                              title: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: Text('${s.artist} · ${s.album}', maxLines: 1, overflow: TextOverflow.ellipsis),
                              onTap: () => widget.onPlaySong(res.songs, res.songs.indexOf(s)),
                            ),
                            _ => const SizedBox(),
                          };
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}
