import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app.dart';
import '../core/models.dart';
import '../core/quality.dart';
import '../downloads/downloads.dart';
import '../nav.dart';
import '../player/player.dart';
import 'common.dart';
import 'cover.dart';
import 'playlists.dart';
import 'rows.dart';
import 'track_menu.dart';

/// What a download button saves, before its songs are known.
@immutable
class SaveWhat {
  const SaveWhat(this.id, this.title, {this.subtitle = '', this.image = '', required this.load});
  SaveWhat.folder(App app, String path, String name)
      : this('folder:${cleanPath(path)}', name, load: () => app.api.folderTracks(path));

  /// Up to four covers fit in one line, because file names hold no spaces.
  SaveWhat.playlist(App app, Playlist p)
      : this('playlist:${p.id}', p.name,
            subtitle: 'Playlist', image: p.images.join(' '), load: () async => (await app.api.playlist(p.id)).tracks);

  final String id, title, subtitle, image;
  final Future<List<Track>> Function() load;
}

/// Reads the songs of [w], asks first when it is a lot, and starts the download.
Future<void> saveAll(BuildContext context, App app, SaveWhat w) async {
  final List<Track> tracks;
  try {
    tracks = await w.load();
  } on Unreachable {
    if (context.mounted) say(context, 'Can\'t reach your server');
    return;
  } on ServerSaid catch (e) {
    if (context.mounted) say(context, '"${w.title}" can\'t be downloaded. ${e.message}');
    return;
  }
  if (!context.mounted) return;
  if (tracks.isEmpty) return say(context, 'There are no songs in "${w.title}"');

  final fresh = [
    for (final t in {for (final t in tracks) t.id: t}.values)
      if (!app.downloads.value.has(t.id)) t,
  ];
  final size = roughSize(fresh, app.settings.value.keep), room = app.downloads.room;
  final over = room != null && size > room;
  if (fresh.length > 50 || over && fresh.isNotEmpty) {
    final about = size > 0 ? ', about ${bytes(size)}' : '';
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Download "${w.title}"?', maxLines: 3, overflow: TextOverflow.ellipsis),
        content: Text([
          '${plural(fresh.length, 'song')}$about.',
          if (over) 'Only ${bytes(room)} is left under your storage limit, so some songs will not fit. You can raise it in Settings.',
          if (app.settings.value.wifiOnly) 'Songs download only on Wi-Fi, and carry on with the app closed.',
        ].join('\n\n')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Not now')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Download')),
        ],
      ),
    );
    if (!(yes ?? false) || !context.mounted) return;
  }
  app.downloads.addGroup(w.id, w.title, w.subtitle, w.image, tracks).ignore();
  say(
    context,
    app.downloads.notice.value ??
        (fresh.isEmpty ? '"${w.title}" is on this phone' : 'Downloading ${plural(fresh.length, 'song')} from "${w.title}"'),
  );
}

Future<void> confirmRemove(BuildContext context, App app, String group, String title) async {
  final yes = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Remove from this phone?'),
      content: Text('"$title" stays on your server. You can download it again.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep')),
        TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Remove')),
      ],
    ),
  );
  if (yes ?? false) await app.downloads.removeGroup(group);
}

/// Download, under way, needs another try, or on this phone, for anything that
/// holds songs.
class DownloadButton extends ConsumerStatefulWidget {
  const DownloadButton(this.what, {super.key, required this.noun, this.known = const []});
  final SaveWhat what;

  /// "album" or "folder", for screen readers.
  final String noun;

  /// Songs on the page. One the download does not have yet brings the button back.
  final List<Track> known;

  @override
  ConsumerState<DownloadButton> createState() => _DownloadButtonState();
}

class _DownloadButtonState extends ConsumerState<DownloadButton> {
  var _reading = false;

  Future<void> _save() async {
    if (_reading) return;
    setState(() => _reading = true);
    await saveAll(context, ref.read(appProvider), widget.what);
    if (mounted) setState(() => _reading = false);
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appProvider);
    final d = ref.watch(downloadsProvider);
    final w = widget.what;
    final group = d.groups[w.id];
    final share = group == null ? null : d.shareOf(group.ids);
    void remove() => confirmRemove(context, app, w.id, w.title);

    if (_reading) {
      return IconButton(onPressed: null, tooltip: 'Reading ${widget.noun}', icon: const _Ring(null));
    }
    if (share == null) {
      return IconButton(
        onPressed: _save,
        tooltip: 'Download ${widget.noun}',
        icon: const Icon(Icons.download_for_offline_outlined, size: 27),
      );
    }
    if (group!.ids.any((h) => d.songs[h]?.state == SaveState.failed)) {
      return IconButton(
        onPressed: _save,
        tooltip: 'Some songs did not download. Tap to retry',
        icon: const Icon(Icons.refresh_rounded, size: 27),
      );
    }
    if (share < 1) {
      return IconButton(
        onPressed: remove,
        tooltip: 'Downloading. Tap to cancel',
        icon: _Ring(share, child: const Icon(Icons.stop_rounded, size: 13)),
      );
    }
    final has = group.ids.toSet();
    if (widget.known.any((t) => !has.contains(t.id))) {
      return IconButton(
        onPressed: _save,
        tooltip: 'Download new songs',
        icon: const Icon(Icons.download_for_offline_outlined, size: 27),
      );
    }
    return IconButton(
      onPressed: remove,
      tooltip: 'On this phone. Tap to remove',
      icon: const Icon(Icons.download_done_rounded, size: 27),
    );
  }
}

class _Ring extends StatelessWidget {
  const _Ring(this.value, {this.child});
  final double? value;
  final Widget? child;
  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: 24,
        child: Stack(alignment: Alignment.center, children: [
          CircularProgressIndicator(
            value: value == 0 ? null : value,
            strokeWidth: 2.5,
            backgroundColor: Colors.white24,
          ),
          ?child,
        ]),
      );
}

/// A folder in any list, with its menu and how much of it is on the phone.
class FolderRow extends ConsumerWidget {
  const FolderRow(this.folder, {super.key});
  final Folder folder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = 'folder:${cleanPath(folder.path)}';
    final (have, all) = ref.watch(downloadsProvider.select((d) {
      final h = d.groups[id]?.ids;
      if (h != null) return (h.where(d.has).length, h.length);
      // Not downloaded by itself, but perhaps with the folder around it.
      final inside = '${cleanPath(folder.path)}/';
      final n = d.done.where((s) => s.track.filepath.startsWith(inside)).length;
      return (n, n == 0 ? 0 : max(n, folder.trackCount));
    }));
    final count = folder.trackCount > 0 ? plural(folder.trackCount, 'song') : 'Folder';
    return ItemRow(
      art: const FolderArt(),
      title: folder.name,
      subtitle: all > 0 && have < all ? '$have of $all on this phone' : count,
      saved: all > 0 && have == all,
      onTap: () => openFolder(context, folder.path),
      onLongPress: () => showFolderMenu(context, folder),
      trailing: IconButton(
        onPressed: () => showFolderMenu(context, folder),
        tooltip: 'More options for ${folder.name}',
        icon: const Icon(Icons.more_vert_rounded, size: 21),
      ),
    );
  }
}

Future<void> showFolderMenu(BuildContext context, Folder folder) => showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _FolderMenu(folder, context),
    );

class _FolderMenu extends ConsumerWidget {
  const _FolderMenu(this.folder, this.page);
  final Folder folder;
  final BuildContext page;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final app = ref.watch(appProvider);
    final what = SaveWhat.folder(app, folder.path, folder.name);
    final d = ref.watch(downloadsProvider);
    final group = d.groups[what.id];
    final share = group == null ? null : d.shareOf(group.ids);

    void close(VoidCallback then) {
      Navigator.of(context).pop();
      then();
    }

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
            child: MenuHead(
              art: const FolderArt(),
              title: folder.name,
              subtitle: folder.trackCount > 0 ? plural(folder.trackCount, 'song') : 'Folder',
            ),
          ),
          QuickActions([
            QuickAction(Icons.play_arrow_rounded, 'Play', () => close(() => playFolder(page, app, folder.path, folder.name))),
            QuickAction(Icons.shuffle_rounded, 'Shuffle',
                () => close(() => playFolder(page, app, folder.path, folder.name, shuffle: true))),
            if (share == null)
              QuickAction(Icons.download_rounded, 'Download', () => close(() {
                    say(page, 'Reading "${folder.name}"');
                    saveAll(page, app, what);
                  }))
            else
              QuickAction(share < 1 ? Icons.close_rounded : Icons.download_done_rounded, share < 1 ? 'Cancel' : 'Remove',
                  () => close(() => confirmRemove(page, app, what.id, folder.name))),
          ]),
          if (share != null)
            MenuItem(Icons.sync_rounded, 'Check for new songs', () => close(() {
                  say(page, 'Reading "${folder.name}"');
                  saveAll(page, app, what);
                })),
          MenuItem(Icons.playlist_add_rounded, 'Add to playlist', () => close(() => showAddToPlaylist(page, what))),
          MenuItem(Icons.folder_open_rounded, 'Open folder', () => close(() => openFolder(page, folder.path))),
        ]),
      ),
    );
  }
}

/// Plays a folder with everything inside it.
Future<void> playFolder(BuildContext context, App app, String path, String name, {bool shuffle = false}) async {
  try {
    final all = await app.folderTracks(path);
    if (all.isEmpty) {
      if (context.mounted) say(context, app.reachable.value ? 'There are no songs in "$name"' : 'Can\'t reach your server');
      return;
    }
    await app.player.playAll(all, folderSource(path, name), shuffle: shuffle);
  } on ServerSaid catch (e) {
    if (context.mounted) say(context, e.message);
  }
}

PlaySource folderSource(String path, String name) => PlaySource('folder:${cleanPath(path)}', 'folder', name);

/// The picture for something that was downloaded as a whole.
class GroupArt extends StatelessWidget {
  const GroupArt(this.group, {super.key});
  final SavedGroup group;
  @override
  Widget build(BuildContext context) => switch (group.kind) {
        'folder' => const FolderArt(),
        'artist' => ArtistPhoto(image: group.image, name: group.title),
        'favourites' => const HeartArt(),
        'playlist' => PlaylistArt([for (final i in group.image.split(' ')) if (i.isNotEmpty) i], title: group.title),
        _ => Cover(image: group.image, albumId: group.key, title: group.title, size: 54),
      };
}
