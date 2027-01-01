import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../downloads/downloads.dart';
import '../nav.dart';
import '../screens/edit_song.dart';
import 'common.dart';
import 'cover.dart';
import 'download.dart';
import 'playlists.dart';
import 'shelf.dart';

/// The same sheet, in the same order, wherever a song appears.
/// [inPlayer] closes Now Playing before opening another page.
/// [onRemove] is offered in playlists and in the history.
Future<void> showTrackMenu(BuildContext context, Track track, {
  bool inPlayer = false,
  VoidCallback? onRemove,
  String removeText = 'Remove from this playlist',
}) => showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _TrackMenu(track, context, inPlayer, onRemove, removeText),
    );

class _TrackMenu extends ConsumerWidget {
  const _TrackMenu(this.track, this.page, this.inPlayer, this.onRemove, this.removeText);
  final VoidCallback? onRemove;
  final String removeText;
  final Track track;

  /// The page underneath, for messages and navigation after the sheet closes.
  final BuildContext page;
  final bool inPlayer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final app = ref.watch(appProvider);
    final fav = ref.watch(favoritesProvider)[track.id] ?? track.favorite;
    final saved = ref.watch(downloadsProvider.select((d) => d.songs[track.id]));
    final shelf = ref.watch(shelfProvider);

    final about = [
      if (track.type.isNotEmpty) track.type.toUpperCase(),
      if (track.bitrate > 0) '${track.bitrate} kbps',
      clock(track.duration),
      if (track.onPhone) 'on this phone',
    ].join(', ');

    void close([VoidCallback? then]) {
      Navigator.of(context).pop();
      then?.call();
    }

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 8, 10),
            child: Row(children: [
              Expanded(
                child: MenuHead(
                  art: Cover(image: track.image, albumId: track.albumId, size: 54),
                  title: track.title,
                  subtitle: track.artistLine,
                  note: saved?.state == SaveState.done ? null : keptBecause(shelf, track.id),
                ),
              ),
              if (!track.onPhone) FavoriteButton(track: track, on: fav),
            ]),
          ),
          QuickActions([
                QuickAction(Icons.playlist_play_rounded, 'Play next', () {
                  close();
                  app.player.playNext(track);
                  say(page, 'Plays next');
                }),
                QuickAction(Icons.queue_music_rounded, 'Add to queue', () {
                  close();
                  app.player.addToQueue(track);
                  say(page, 'Added to the queue');
                }),
                if (!track.onPhone) switch (saved?.state) {
                  null => QuickAction(Icons.download_rounded, 'Download', () {
                      close();
                      app.downloads.addSong(track);
                      say(page, 'Downloading "${track.title}"');
                    }),
                  SaveState.done => QuickAction(Icons.download_done_rounded, 'Remove', () {
                      close();
                      app.downloads.removeSong(track.id);
                      say(page, 'Removed from this phone',
                          action: 'Undo', onAction: () => app.downloads.addSong(track));
                    }),
                  SaveState.failed =>
                    QuickAction(Icons.refresh_rounded, 'Retry', () => close(() => app.downloads.retry(track.id))),
                  _ => QuickAction(Icons.close_rounded, 'Cancel', () => close(() => app.downloads.removeSong(track.id))),
                },
          ]),
          if (!track.onPhone) MenuItem(
            Icons.playlist_add_rounded,
            'Add to playlist',
            () => close(() => showAddToPlaylist(page, SaveWhat('song:${track.id}', track.title, load: () async => [track]))),
          ),
          if (shelf.has(track.id) && saved == null && !shelf.never.containsKey(track.id))
            MenuItem(Icons.file_download_off_outlined, 'Don\'t keep this song', () {
              close();
              app.shelf.setNever(track, true).ignore();
              say(page, 'Not kept any more', action: 'Undo', onAction: () => app.shelf.setNever(track, false).ignore());
            }),
          if (onRemove != null)
            MenuItem(Icons.playlist_remove_rounded, removeText, () => close(onRemove)),
          if (!track.onPhone)
            MenuItem(Icons.info_outline_rounded, 'Song details', () => close(() => openSongDetails(page, track.id, fromPlayer: inPlayer)), note: about),
          if (!track.onPhone && ref.watch(mayEditProvider))
            MenuItem(Icons.edit_outlined, 'Edit details', () => close(() => editSong(page, track, fromPlayer: inPlayer))),
          MenuItem(Icons.album_outlined, 'Go to album', () => close(() => openAlbum(page, track.albumId, fromPlayer: inPlayer)), note: track.album),
          for (final a in track.artists.take(4))
            MenuItem(Icons.person_outline_rounded, 'Go to artist', () => close(() => openArtist(page, a.id, fromPlayer: inPlayer)), note: a.name),
          MenuItem(Icons.folder_outlined, 'Show in folder', () {
            final cut = track.filepath.lastIndexOf('/');
            if (cut <= 0) return;
            final folder = track.filepath.substring(0, cut);
            close(() => track.onPhone
                ? openPhoneFolder(page, folder, fromPlayer: inPlayer)
                : openFolder(page, folder, fromPlayer: inPlayer));
          }),
          // A file that only the phone has is described here; the others have a page of their own.
          if (track.onPhone)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
              child: Align(alignment: Alignment.centerLeft, child: Text(about, style: Type.second.copyWith(fontSize: 13))),
            ),
        ]),
      ),
    );
  }
}

/// Picture and two lines at the top of a sheet.
class MenuHead extends StatelessWidget {
  const MenuHead({super.key, required this.art, required this.title, required this.subtitle, this.note});
  final Widget art;
  final String title, subtitle;

  /// Why the song is on the phone.
  final String? note;

  @override
  Widget build(BuildContext context) => Row(children: [
        art,
        const SizedBox(width: 16),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
            Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: Type.title.copyWith(fontSize: 16)),
            Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.second),
            if (note case final note?)
              Row(children: [
                const KeptMark(),
                Expanded(child: Text(note, maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.second)),
              ]),
          ]),
        ),
      ]);
}

/// Up to three large buttons side by side.
class QuickActions extends StatelessWidget {
  const QuickActions(this.children, {super.key});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
        child: IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 10, children: children),
        ),
      );
}

class QuickAction extends StatelessWidget {
  const QuickAction(this.icon, this.label, this.onTap, {super.key});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Expanded(
        child: Material(
          color: Shade.raised,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 76),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, spacing: 7, children: [
                  Icon(icon, size: 24),
                  Text(label,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
                ]),
              ),
            ),
          ),
        ),
      );
}

class MenuItem extends StatelessWidget {
  const MenuItem(this.icon, this.label, this.onTap, {super.key, this.note});
  final IconData icon;
  final String label;
  final String? note;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 50),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(children: [
              Icon(icon, size: 24),
              const SizedBox(width: 20),
              Text(label, style: const TextStyle(fontSize: 16)),
              if (note != null) ...[
                const SizedBox(width: 16),
                Expanded(
                  child: Text(note!,
                      textAlign: TextAlign.end, maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.second),
                ),
              ],
            ]),
          ),
        ),
      );
}

class FavoriteButton extends ConsumerWidget {
  const FavoriteButton({super.key, required this.track, required this.on});
  final Track track;
  final bool on;

  @override
  Widget build(BuildContext context, WidgetRef ref) => IconButton(
        isSelected: on,
        tooltip: on ? 'Remove from favourites' : 'Add to favourites',
        icon: const Icon(Icons.favorite_border_rounded, size: 25),
        selectedIcon: const Icon(Icons.favorite_rounded, size: 25),
        onPressed: () => toggleSong(context, ref, track, !on),
      );
}

/// Changes whether a song is a favourite. Taking it out can be undone for a while.
Future<void> toggleSong(BuildContext context, WidgetRef ref, Track track, bool on) async {
  final app = ref.read(appProvider);
  Future<void> save(bool on, {bool back = false}) async {
    try {
      await app.setFavorite('track', track.id, on, back: back);
    } on Exception catch (e) {
      if (context.mounted) say(context, 'Favourite not changed. $e');
    }
  }

  if (on) {
    ScaffoldMessenger.of(context).hideCurrentSnackBar(); // It may still offer to undo the opposite.
  } else {
    say(context, 'Removed “${track.title}” from favourites', action: 'Undo', seconds: 5, onAction: () {
      if (!(app.favorites.value[track.id] ?? false)) save(true, back: true);
    });
  }
  await save(on);
}

Future<void> toggleFavorite(BuildContext context, WidgetRef ref, String type, String id, bool on) async {
  final app = ref.read(appProvider);
  try {
    await app.setFavorite(type, id, on);
  } on Exception catch (e) {
    if (context.mounted) say(context, 'Favourite not changed. $e');
  }
}
