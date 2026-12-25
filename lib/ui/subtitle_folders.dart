import 'package:flutter/material.dart' hide Text;

import '../platform/device.dart';
import 'widgets.dart';
import 'lang.dart';

/// Phones: the folders whose subtitle files ShowBo may read. Android asks in its own window; ShowBo only reads.
class SubtitleFolders extends StatefulWidget {
  const SubtitleFolders({super.key});
  @override
  State<SubtitleFolders> createState() => _SubtitleFoldersState();
}

class _SubtitleFoldersState extends State<SubtitleFolders> {
  List<String> _names = const [];

  @override
  void initState() {
    super.initState();
    Device.subtitleFolders().then(_show);
  }

  void _show(List<String> l) => mounted ? setState(() => _names = l) : null;

  @override
  Widget build(BuildContext context) => ListView(
    shrinkWrap: true,
    children: [
      const SectionHeader('Folders with subtitle files', icon: Icons.subtitles_outlined),
      const Note(
        'Pick the folder your videos and subtitles are in, for example Movies. Folders inside it count too. Android does not allow Download itself, only a folder inside it.',
      ),
      for (final n in _names)
        ListTile(
          leading: const Icon(Icons.folder_rounded),
          title: Text(n),
          trailing: IconButton(
            tooltip: tr('Remove'),
            icon: const Icon(Icons.close_rounded),
            onPressed: () async {
              await Device.forgetSubtitleFolder(n);
              _show(await Device.subtitleFolders());
            },
          ),
        ),
      ListTile(
        leading: const Icon(Icons.create_new_folder_outlined),
        title: const Text('Allow a folder'),
        onTap: () async => _show(await Device.allowSubtitleFolder()),
      ),
    ],
  );
}
