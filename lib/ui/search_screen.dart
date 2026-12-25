import 'package:flutter/material.dart' hide Text, Thumb;

import '../library/library.dart';
import '../library/search.dart';
import '../platform/device.dart';
import '../store/app_store.dart';
import 'format.dart';
import 'library_screen.dart' show Thumb;
import 'sort_filter.dart';
import 'tokens.dart';
import 'widgets.dart';
import 'lang.dart';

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
  SortFilter _by = (sort: SortBy.match, filters: const {}, kind: SearchKind.all);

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
    return SeenBuilder(
      listenable: Listenable.merge([widget.library, widget.store, _text]),
      builder: (context) {
        final lib = widget.library;
        final res = searchLibrary(
          query: _text.text,
          filters: _by.filters,
          kind: _by.kind,
          sort: _by.sort,
          videos: lib.videos,
          songs: lib.songs,
          store: widget.store,
        );
        final rows = <Object>[
          if (res.folders.isNotEmpty) ...['Folders · ${res.folders.length}', ...res.folders],
          if (res.groups.isNotEmpty) ...['Groups · ${res.groups.length}', ...res.groups],
          if (res.videos.isNotEmpty) ...['Videos · ${res.videos.length}', ...res.videos],
          if (res.songs.isNotEmpty) ...['Music · ${res.songs.length}', ...res.songs],
        ];
        final searching = _text.text.trim().isNotEmpty || _by.filters.isNotEmpty || _by.kind != SearchKind.all;
        return PageScaffold(
          appBar: AppBar(
            titleSpacing: 0,
            title: TextField(
              controller: _text,
              autofocus: true,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: tr('Search videos, music, folders, groups'),
                border: InputBorder.none,
                suffixIcon: _text.text.isEmpty ? null : IconButton(tooltip: tr('Clear search'), icon: const Icon(Icons.close_rounded), onPressed: _text.clear),
              ),
            ),
          ),
          body: Column(
            children: [
              SortFilterBar(value: _by, search: true, onChanged: (v) => setState(() => _by = v)),
              Expanded(
                child: !searching
                    ? ListView(
                        children: const [
                          Note(
                            'Type a name, an artist or a folder. Words can come in any order. Use the button above to sort, or to find big, long or new videos.',
                          ),
                        ],
                      )
                    : rows.isEmpty
                    ? ListView(
                        children: [
                          Note(
                            _text.text.trim().isEmpty
                                ? _by.filters.isEmpty
                                      ? 'Nothing here yet'
                                      : 'No videos match these filters.'
                                : 'Nothing matches "${_text.text.trim()}".',
                          ),
                        ],
                      )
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
                              title: Name(g.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: Text('${g.uris.length} ${g.uris.length == 1 ? 'video' : 'videos'}'),
                              onTap: () => _openAndClose(() => widget.onOpenGroup(g)),
                            ),
                            VideoItem v => ListTile(
                              leading: Thumb(item: v, store: widget.store, width: 96),
                              title: Name(v.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                              subtitle: Text([v.folder, ?v.quality, if (v.duration > Duration.zero) formatTime(v.duration)].join(' · ')),
                              onTap: () => widget.onPlayVideo(res.videos, res.videos.indexOf(v)),
                            ),
                            SongItem s => ListTile(
                              leading: const CircleAvatar(child: Icon(Icons.music_note_rounded)),
                              title: Name(s.title, maxLines: 1, overflow: TextOverflow.ellipsis),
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
