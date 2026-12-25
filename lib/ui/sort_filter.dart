import 'package:flutter/material.dart' hide Text;

import '../library/search.dart';
import '../store/app_store.dart';
import 'lang.dart';
import 'tokens.dart';
import 'widgets.dart';

typedef SortFilter = ({SortBy sort, Set<SearchFilter> filters, SearchKind kind});

/// The button that opens the sorting and filters, with the ones that are on beside it, ready to take off.
class SortFilterBar extends StatelessWidget {
  const SortFilterBar({super.key, required this.value, required this.onChanged, this.search = false});
  final SortFilter value;
  final ValueChanged<SortFilter> onChanged;
  final bool search; // also offers "Best match" and what to show

  @override
  Widget build(BuildContext context) {
    final v = value;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Tokens.pad, vertical: Tokens.gap / 2),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Wrap(
          spacing: Tokens.gap,
          runSpacing: Tokens.gap / 2,
          children: [
            ActionChip(
              avatar: const Icon(Icons.tune_rounded),
              tooltip: tr('Sort and filter'),
              label: Text(v.sort.label),
              onPressed: () => showPanel<void>(context, (_) => _SortFilterPanel(value: v, onChanged: onChanged, search: search)),
            ),
            if (v.kind != SearchKind.all)
              InputChip(
                label: Text(v.kind.label),
                deleteButtonTooltipMessage: tr('Remove'),
                onDeleted: () => onChanged((sort: v.sort, filters: v.filters, kind: SearchKind.all)),
              ),
            for (final f in v.filters)
              InputChip(
                label: Text(f.label),
                deleteButtonTooltipMessage: tr('Remove'),
                onDeleted: () => onChanged((sort: v.sort, filters: f.toggledIn(v.filters), kind: v.kind)),
              ),
          ],
        ),
      ),
    );
  }
}

class _SortFilterPanel extends StatefulWidget {
  const _SortFilterPanel({required this.value, required this.onChanged, required this.search});
  final SortFilter value;
  final ValueChanged<SortFilter> onChanged;
  final bool search;
  @override
  State<_SortFilterPanel> createState() => _SortFilterPanelState();
}

class _SortFilterPanelState extends State<_SortFilterPanel> {
  late SortFilter _v = widget.value;

  void _set({SortBy? sort, Set<SearchFilter>? filters, SearchKind? kind}) {
    setState(() => _v = (sort: sort ?? _v.sort, filters: filters ?? _v.filters, kind: kind ?? _v.kind));
    widget.onChanged(_v);
  }

  /// A small box with a drop-down: the name above, the choice below, coloured when it narrows the list.
  Widget _box<T>(String title, T value, List<(T, String)> options, void Function(T) onPick, {required double width, bool on = false}) {
    final t = Theme.of(context), cs = t.colorScheme, radius = BorderRadius.circular(Tokens.radiusSm + 3);
    return SizedBox(
      width: width,
      child: Material(
        color: on ? cs.primary.withValues(alpha: .13) : cs.onSurface.withValues(alpha: .05),
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: on ? BorderSide(color: cs.primary, width: 1.5) : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: PopupMenuButton<int>(
          tooltip: '',
          position: PopupMenuPosition.under,
          initialValue: options.indexWhere((o) => o.$1 == value),
          onSelected: (i) => onPick(options[i].$1),
          itemBuilder: (_) => [for (final (i, (_, label)) in options.indexed) PopupMenuItem(value: i, child: Text(label))],
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Tokens.pad, vertical: Tokens.gap),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: t.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                      Text(options.firstWhere((o) => o.$1 == value).$2, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.textTheme.bodyMedium),
                    ],
                  ),
                ),
                Icon(Icons.expand_more_rounded, size: 20, color: cs.onSurfaceVariant),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(Tokens.pad, 0, Tokens.pad, Tokens.gap),
      child: LayoutBuilder(
        builder: (context, c) {
          final full = c.maxWidth, half = (full - Tokens.gap) / 2;
          final forVideos = _v.kind == SearchKind.all || _v.kind == SearchKind.videos;
          return Column(
            children: [
              Wrap(
                spacing: Tokens.gap,
                runSpacing: Tokens.gap,
                children: [
                  _box(
                    'Sort by',
                    _v.sort,
                    [
                      for (final s in SortBy.values)
                        if (widget.search || s != SortBy.match) (s, s.label),
                    ],
                    (s) => _set(sort: s),
                    width: widget.search ? half : full,
                  ),
                  // The filters are about videos, so they can't be on together with music or folders.
                  if (widget.search)
                    _box(
                      'Show',
                      _v.kind,
                      [for (final k in SearchKind.values) (k, k.label)],
                      (k) => _set(kind: k, filters: k == SearchKind.all || k == SearchKind.videos ? null : const {}),
                      width: half,
                      on: _v.kind != SearchKind.all,
                    ),
                  for (final g in FilterGroup.values)
                    _box<SearchFilter?>(
                      g.label,
                      _v.filters.where((f) => f.group == g).firstOrNull,
                      [
                        (null, 'Any'),
                        for (final f in SearchFilter.values)
                          if (f.group == g) (f, f.label),
                      ],
                      (f) => _set(
                        filters: {
                          for (final x in _v.filters)
                            if (x.group != g) x,
                          ?f,
                        },
                        kind: f == null || forVideos ? null : SearchKind.videos,
                      ),
                      width: g == FilterGroup.values.last ? full : half,
                      on: _v.filters.any((f) => f.group == g),
                    ),
                ],
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _v.filters.isEmpty && _v.kind == SearchKind.all ? null : () => _set(filters: const {}, kind: SearchKind.all),
                    child: const Text('Clear filters'),
                  ),
                  TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Done')),
                ],
              ),
            ],
          );
        },
      ),
    ),
  );
}
