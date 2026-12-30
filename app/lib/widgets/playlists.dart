import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../nav.dart';
import '../player/player.dart';
import 'common.dart';
import 'cover.dart';
import 'download.dart';
import 'rows.dart';
import 'track_menu.dart';

PlaySource playlistSource(Playlist p) => PlaySource('playlist:${p.id}', 'playlist', p.name);

/// The covers of its first four albums.
class PlaylistArt extends StatelessWidget {
  const PlaylistArt(this.images, {super.key, required this.title, this.size = 54, this.radius = 4});
  final List<String> images;
  final String title;
  final double size, radius;

  @override
  Widget build(BuildContext context) {
    Widget cover(String image, double size) =>
        Cover(image: image, albumId: image, title: title, size: size, radius: 0);
    final half = size / 2;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: images.isEmpty
          ? Container(
              width: size,
              height: size,
              color: Shade.raised,
              child: Icon(Icons.queue_music_rounded, size: size * .48, color: const Color(0xFFD8D8D8)),
            )
          : images.toSet().length == 1 || images.length < 4
              ? cover(images.first, size)
              : Column(mainAxisSize: MainAxisSize.min, children: [
                  for (final i in const [0, 2])
                    Row(mainAxisSize: MainAxisSize.min, children: [cover(images[i], half), cover(images[i + 1], half)]),
                ]),
    );
  }
}

class PlaylistRow extends ConsumerWidget {
  const PlaylistRow(this.list, {super.key});
  final Playlist list;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (have, all) = ref.watch(downloadsProvider.select((d) {
      final h = d.groups['playlist:${list.id}']?.ids ?? const <String>[];
      return (h.where(d.has).length, h.length);
    }));
    return ItemRow(
      art: PlaylistArt(list.images, title: list.name),
      title: list.name,
      subtitle: have < all
          ? '$have of $all on this phone'
          : [if (list.note.isEmpty) 'Playlist' else list.note, plural(list.count, 'song'), if (list.pinned) 'pinned'].join(', '),
      saved: all > 0 && have == all,
      onTap: () => openPlaylist(context, list.id),
      onLongPress: () => showPlaylistMenu(context, list),
      trailing: IconButton(
        onPressed: () => showPlaylistMenu(context, list),
        tooltip: 'More options for ${list.name}',
        icon: const Icon(Icons.more_vert_rounded, size: 21),
      ),
    );
  }
}

/// The first row of every list of playlists.
class NewPlaylistRow extends StatelessWidget {
  const NewPlaylistRow({super.key, required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ItemRow(
        art: Container(
          width: 54,
          height: 54,
          decoration: BoxDecoration(color: Shade.raised, borderRadius: BorderRadius.circular(4)),
          child: const Icon(Icons.add_rounded, size: 28),
        ),
        title: 'New playlist',
        subtitle: 'Also appears in the web client',
        onTap: onTap,
      );
}

Future<void> playPlaylist(BuildContext context, App app, Playlist list, {bool shuffle = false}) async {
  try {
    var all = (await app.api.playlist(list.id)).tracks;
    if (!app.reachable.value) all = [for (final t in all) if (app.downloads.value.has(t.id)) t];
    if (all.isEmpty) {
      if (context.mounted) {
        say(context, app.reachable.value ? '"${list.name}" is empty' : 'Can\'t reach your server');
      }
      return;
    }
    await app.player.playAll(all, playlistSource(list), shuffle: shuffle);
  } on Exception catch (e) {
    if (context.mounted) say(context, '$e');
  }
}

/// [onDeleted] lets the playlist's own page close itself.
Future<void> showPlaylistMenu(BuildContext context, Playlist list, {VoidCallback? onDeleted}) =>
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _PlaylistMenu(list, context, onDeleted),
    );

class _PlaylistMenu extends ConsumerWidget {
  const _PlaylistMenu(this.list, this.page, this.onDeleted);
  final Playlist list;
  final BuildContext page;
  final VoidCallback? onDeleted;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final app = ref.watch(appProvider);
    final what = SaveWhat.playlist(app, list);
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
              art: PlaylistArt(list.images, title: list.name),
              title: list.name,
              subtitle: plural(list.count, 'song'),
            ),
          ),
          QuickActions([
            QuickAction(Icons.play_arrow_rounded, 'Play', () => close(() => playPlaylist(page, app, list))),
            QuickAction(Icons.shuffle_rounded, 'Shuffle',
                () => close(() => playPlaylist(page, app, list, shuffle: true))),
            if (share == null)
              QuickAction(Icons.download_rounded, 'Download', () => close(() => saveAll(page, app, what)))
            else
              QuickAction(share < 1 ? Icons.close_rounded : Icons.download_done_rounded, share < 1 ? 'Cancel' : 'Remove',
                  () => close(() => confirmRemove(page, app, what.id, list.name))),
          ]),
          if (share != null)
            MenuItem(Icons.sync_rounded, 'Check for new songs', () => close(() => saveAll(page, app, what))),
          MenuItem(Icons.playlist_add_rounded, 'Add to another playlist',
              () => close(() => showAddToPlaylist(page, what, except: list.id))),
          if (list.editable) ...[
            MenuItem(Icons.edit_outlined, 'Rename', () => close(() => _rename(page, app, list))),
            MenuItem(list.pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined, list.pinned ? 'Unpin' : 'Pin to the top',
                () => close(() => _try(page, () => app.changeLists((api) => api.pinPlaylist(list))))),
            MenuItem(Icons.delete_outline_rounded, 'Delete playlist', () => close(() => _delete(page, app, list, onDeleted))),
          ],
        ]),
      ),
    );
  }
}

Future<bool> _try(BuildContext context, Future<void> Function() change) async {
  try {
    await change();
    return true;
  } on Exception catch (e) {
    if (context.mounted) say(context, 'Not saved. $e');
    return false;
  }
}

Future<void> _rename(BuildContext context, App app, Playlist list) => showDialog<void>(
      context: context,
      builder: (_) => _NameDialog(
        title: 'Rename playlist',
        button: 'Save',
        name: list.name,
        onDone: (name) async {
          // The server puts back every setting it is sent, so it gets the newest ones.
          final now = (await app.api.playlist(list.id)).info;
          await app.changeLists((api) => api.renamePlaylist(now, name));
        },
      ),
    );

Future<void> _delete(BuildContext context, App app, Playlist list, VoidCallback? onDeleted) async {
  final group = 'playlist:${list.id}';
  final saved = app.downloads.value.groups.containsKey(group);
  final yes = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Delete "${list.name}"?', maxLines: 3, overflow: TextOverflow.ellipsis),
      content: Text([
        'It is deleted from your server too, and can\'t be brought back. The songs stay in your library.',
        if (saved) 'Its download is removed from this phone.',
      ].join('\n\n')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep')),
        TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
      ],
    ),
  );
  if (!(yes ?? false) || !context.mounted) return;
  if (!await _try(context, () => app.api.deletePlaylist(list.id))) return;
  if (context.mounted) say(context, 'Deleted "${list.name}"');
  // The page closes before the lists reload, or it would show "not found" on its way out.
  onDeleted?.call();
  app.lists.value++;
  if (saved) await app.downloads.removeGroup(group);
}

/// Asks for a name and makes the playlist. Null when the listener changed their mind.
Future<Playlist?> newPlaylist(BuildContext context, App app) async {
  Playlist? made;
  await showDialog<void>(
    context: context,
    builder: (_) => _NameDialog(
      title: 'New playlist',
      button: 'Create',
      onDone: (name) => app.changeLists((api) async => made = await api.createPlaylist(name)),
    ),
  );
  return made;
}

/// Stays open until the server accepts the name, so nothing typed is lost.
class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.title, required this.button, required this.onDone, this.name = ''});
  final String title, button, name;
  final Future<void> Function(String) onDone;
  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _text = TextEditingController(text: widget.name)
    ..selection = TextSelection(baseOffset: 0, extentOffset: widget.name.length);
  String? _error;
  var _busy = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _done() async {
    final name = _text.text.trim();
    if (_busy || name.isEmpty) return;
    if (name == widget.name) return Navigator.pop(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onDone(name);
      if (mounted) Navigator.pop(context);
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: TextField(
          controller: _text,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _done(),
          decoration: InputDecoration(hintText: 'Name', errorText: _error, errorMaxLines: 3),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          ValueListenableBuilder(
            valueListenable: _text,
            builder: (_, v, _) =>
                TextButton(onPressed: _busy || v.text.trim().isEmpty ? null : _done, child: Text(widget.button)),
          ),
        ],
      );
}

/// Lets the listener pick a playlist for the songs of [what].
Future<void> showAddToPlaylist(BuildContext context, SaveWhat what, {String? except}) => showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _AddSheet(what, context, except),
    );

class _AddSheet extends ConsumerWidget {
  const _AddSheet(this.what, this.page, this.except);
  final SaveWhat what;
  final BuildContext page;
  final String? except;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final app = ref.watch(appProvider);
    final lists = ref.watch(playlistsProvider);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .72),
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.only(bottom: 12), children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(gutter, 0, gutter, 6),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
              Semantics(header: true, child: const Text('Add to playlist', style: Type.section)),
              Text(what.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.second),
            ]),
          ),
          NewPlaylistRow(onTap: () async {
            Navigator.of(context).pop();
            if (!page.mounted) return;
            final made = await newPlaylist(page, app);
            if (made != null && page.mounted) await addToPlaylist(page, app, made, what);
          }),
          Loaded(
            lists,
            onRetry: () => ref.invalidate(playlistsProvider),
            data: (all) => Column(children: [
              for (final l in all)
                if (l.id != except)
                  ItemRow(
                    art: PlaylistArt(l.images, title: l.name),
                    title: l.name,
                    subtitle: plural(l.count, 'song'),
                    onTap: () {
                      Navigator.of(context).pop();
                      addToPlaylist(page, app, l, what);
                    },
                  ),
            ]),
          ),
        ]),
      ),
    );
  }
}

Future<void> addToPlaylist(BuildContext context, App app, Playlist list, SaveWhat what) async {
  try {
    final ids = {for (final t in await what.load()) t.id}.toList();
    if (ids.isEmpty) {
      if (context.mounted) say(context, 'There are no songs in "${what.title}"');
      return;
    }
    await app.changeLists((api) => api.addToPlaylist(list.id, ids));
    if (context.mounted) say(context, 'Added to "${list.name}"');
    await app.savePlaylistAgain(list.id);
  } on ServerSaid catch (e) {
    if (context.mounted) say(context, e.status == 409 ? 'Already in "${list.name}"' : 'Not added. ${e.message}');
  } on Exception catch (e) {
    if (context.mounted) say(context, 'Not added. $e');
  }
}
