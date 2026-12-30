import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/models.dart';
import '../core/phone.dart';
import '../core/theme.dart';
import '../nav.dart';
import '../player/player.dart';
import '../widgets/common.dart';
import '../widgets/cover.dart';
import '../widgets/page.dart';
import '../widgets/rows.dart';
import '../widgets/track_menu.dart';

PlaySource _source(String kind, String key, String name) => PlaySource('phone:$kind:$key', 'phone music', name);

/// Music files on the phone, inside Library.
class PhoneView extends ConsumerStatefulWidget {
  const PhoneView({super.key});
  @override
  ConsumerState<PhoneView> createState() => _PhoneViewState();
}

class _PhoneViewState extends ConsumerState<PhoneView> {
  static const _kinds = ['Songs', 'Albums', 'Artists', 'Folders'];
  var _kind = 0;
  var _sort = 'added';
  var _showHidden = false;

  @override
  Widget build(BuildContext context) {
    final phone = ref.watch(appProvider).phone;
    final state = ref.watch(phoneProvider);
    if (state.access != PhoneAccess.granted) {
      final blocked = state.access == PhoneAccess.blocked;
      return SingleChildScrollView(
        child: Message(
          icon: Icons.smartphone_rounded,
          title: 'Play the music on this phone',
          text: blocked
              ? 'Android needs your permission. In its settings for this app, open Permissions and allow music and audio.'
              : 'Songs stored on this phone can play here, next to the ones on your server. '
                  'They stay on your phone, and nothing is changed or uploaded.',
          action: blocked ? 'Open settings' : 'Allow',
          onAction: phone.allow,
        ),
      );
    }
    final songs = ref.watch(phoneSongsProvider);
    if (!state.read) return const Busy();
    if (state.songs.isEmpty) {
      return SingleChildScrollView(
        child: Message(
          icon: state.error == null ? Icons.music_off_rounded : Icons.error_outline_rounded,
          title: state.error == null ? 'No music on this phone' : 'That didn\'t work',
          text: state.error ?? 'Ringtones, voice recordings and anything under 30 seconds are left out.',
          action: 'Look again',
          onAction: phone.refresh,
        ),
      );
    }
    return Column(children: [
      PillStrip([
        for (final (i, k) in _kinds.indexed) Pill(k, round: true, on: i == _kind, onTap: () => setState(() => _kind = i)),
      ]),
      Expanded(
        child: RefreshIndicator(
          onRefresh: phone.refresh,
          color: Shade.onWhite,
          backgroundColor: Shade.text,
          child: Scrollbar(
            child: switch (_kind) {
              0 => _songs(songs),
              1 => _albums(phoneAlbums(songs, state.albumArtists)),
              2 => _artists(phoneArtists(songs)),
              _ => _folders(state.songs),
            },
          ),
        ),
      ),
    ]);
  }

  static const _pull = AlwaysScrollableScrollPhysics();

  Widget _songs(List<Track> all) {
    String key(Track t) => switch (_sort) { 'artist' => t.artistLine, 'album' => t.album, _ => t.title }.toLowerCase();
    final songs = _sort == 'added' ? all : ([...all]..sort((a, b) {
            final c = key(a).compareTo(key(b));
            return c != 0 ? c : a.title.toLowerCase().compareTo(b.title.toLowerCase());
          }));
    final source = _source('songs', '', 'All songs');
    return ListView.builder(
      key: ValueKey('songs $_sort'),
      physics: _pull,
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: songs.length + 1,
      itemBuilder: (_, i) => i == 0
          ? ActionBar(tracks: songs, source: source, leading: [
              SortButton(
                const {'added': 'Recently added', 'title': 'Title', 'artist': 'Artist', 'album': 'Album'},
                _sort,
                (v) => setState(() => _sort = v),
              ),
            ])
          : TrackRow(songs[i - 1], onTap: () => playFrom(ref, songs, songs[i - 1], source)),
    );
  }

  Widget _albums(List<Album> albums) => LayoutBuilder(builder: (context, c) {
        final columns = (c.maxWidth / 200).round().clamp(2, 6);
        final width = (c.maxWidth - 2 * gutter - (columns - 1) * 14) / columns;
        return GridView.builder(
          key: const ValueKey('albums'),
          physics: _pull,
          padding: const EdgeInsets.fromLTRB(gutter, 8, gutter, 24),
          itemCount: albums.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: 14,
            mainAxisSpacing: 16,
            mainAxisExtent: width + 12 + MediaQuery.textScalerOf(context).scale(41),
          ),
          itemBuilder: (_, i) => AlbumCard(albums[i], width: width),
        );
      });

  Widget _artists(List<Artist> artists) => artists.isEmpty
      ? ListView(physics: _pull, children: const [
          Message(icon: Icons.person_outline_rounded, title: 'No artists', text: 'The files on this phone don\'t name any.'),
        ])
      : ListView.builder(
          key: const ValueKey('artists'),
          physics: _pull,
          padding: const EdgeInsets.only(bottom: 24, top: 4),
          itemCount: artists.length,
          itemBuilder: (_, i) => ItemRow(
            art: ArtistPhoto(image: '', name: artists[i].name),
            title: artists[i].name,
            subtitle: plural(artists[i].trackCount, 'song'),
            onTap: () => openArtist(context, artists[i].id),
          ),
        );

  Widget _folders(List<Track> all) {
    final hidden = ref.watch(settingsProvider.select((s) => s.hidden));
    final folders = phoneFolders(all);
    final away = [for (final f in folders) if (hidden.contains(f.path)) f];
    return ListView(
      key: const ValueKey('folders'),
      physics: _pull,
      padding: const EdgeInsets.only(bottom: 24, top: 4),
      children: [
        for (final f in folders)
          if (!hidden.contains(f.path)) _FolderRow(f),
        if (away.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 6, top: 6),
              child: TextButton(
                onPressed: () => setState(() => _showHidden = !_showHidden),
                child: Text(_showHidden ? 'Close hidden folders' : 'Show ${plural(away.length, 'hidden folder')}'),
              ),
            ),
          ),
        if (_showHidden)
          for (final f in away)
            Row(children: [
              Expanded(
                child: Opacity(
                  opacity: .6,
                  child: ItemRow(art: const FolderArt(), title: f.name, subtitle: plural(f.trackCount, 'song'), onTap: () => _show(f)),
                ),
              ),
              TextButton(onPressed: () => _show(f), child: const Text('Unhide')),
              const SizedBox(width: 8),
            ]),
      ],
    );
  }

  void _show(Folder f) =>
      ref.read(appProvider).settings.change((s) => s.copyWith(hidden: [...s.hidden]..remove(f.path)));
}

class _FolderRow extends ConsumerWidget {
  const _FolderRow(this.folder);
  final Folder folder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void menu() => _folderMenu(context, ref, folder);
    return ItemRow(
      art: const FolderArt(),
      title: folder.name,
      subtitle: plural(folder.trackCount, 'song'),
      onTap: () => openPhoneFolder(context, folder.path),
      onLongPress: menu,
      trailing: IconButton(
        onPressed: menu,
        tooltip: 'More options for ${folder.name}',
        icon: const Icon(Icons.more_vert_rounded, size: 21),
      ),
    );
  }
}

Future<void> _folderMenu(BuildContext page, WidgetRef ref, Folder folder) {
  final app = ref.read(appProvider);
  final songs = _inFolder(ref.read(phoneSongsProvider), folder.path);
  final source = _source('folder', folder.path, folder.name);
  return showModalBottomSheet<void>(
    context: page,
    useRootNavigator: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) {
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
              child: MenuHead(art: const FolderArt(), title: folder.name, subtitle: folder.path),
            ),
            QuickActions([
              QuickAction(Icons.play_arrow_rounded, 'Play', () => close(() => app.player.playAll(songs, source))),
              QuickAction(Icons.shuffle_rounded, 'Shuffle', () => close(() => app.player.playAll(songs, source, shuffle: true))),
            ]),
            MenuItem(Icons.visibility_off_outlined, 'Hide this folder', () => close(() {
                  app.settings.change((s) => s.copyWith(hidden: [...s.hidden, folder.path]));
                  say(page, '"${folder.name}" is hidden',
                      action: 'Undo',
                      onAction: () => app.settings.change((s) => s.copyWith(hidden: [...s.hidden]..remove(folder.path))));
                })),
          ]),
        ),
      );
    },
  );
}

int _byName(Track a, Track b) => a.title.toLowerCase().compareTo(b.title.toLowerCase());
List<Track> _inFolder(List<Track> all, String path) =>
    all.where((t) => parentFolder(t.filepath) == path).toList()..sort(_byName);

/// One album, artist or folder of the phone's own music.
class PhoneListScreen extends ConsumerWidget {
  const PhoneListScreen({super.key, required this.kind, required this.id});

  /// "album", "artist" or "folder".
  final String kind, id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(phoneSongsProvider);
    final state = ref.watch(phoneProvider);
    final albums = phoneAlbums(all, state.albumArtists);
    final tracks = switch (kind) {
      'album' => all.where((t) => t.albumId == id).toList()
        ..sort((a, b) => a.disc != b.disc
            ? a.disc.compareTo(b.disc)
            : a.number != b.number
                ? a.number.compareTo(b.number)
                : _byName(a, b)),
      'artist' => all.where((t) => t.artists.any((a) => a.id == id)).toList()..sort(_byName),
      _ => _inFolder(all, id),
    };
    final album = kind == 'album' ? albums.where((a) => a.id == id).firstOrNull : null;
    final theirs = kind != 'artist' ? const <Album>[] : [
      for (final a in albums)
        if (a.artists.any((x) => x.id == id) || tracks.any((t) => t.albumId == a.id)) a,
    ];
    // An album's own artist may not sing on any of its songs.
    final name = switch (kind) {
      'album' => album?.title ?? '',
      'artist' => [...tracks.expand((t) => t.artists), ...theirs.expand((a) => a.artists)]
              .where((a) => a.id == id)
              .firstOrNull
              ?.name ??
          '',
      _ => id.split('/').last,
    };
    final source = _source(kind, id, name);
    final seconds = tracks.fold(0, (n, t) => n + t.seconds);

    if (tracks.isEmpty && theirs.isEmpty) {
      return ScrollingPage(title: name, slivers: const [
        SliverToBoxAdapter(
          child: Message(
            icon: Icons.music_off_rounded,
            title: 'Not on this phone any more',
            text: 'The files were moved or deleted, or their folder is hidden.',
          ),
        ),
      ]);
    }
    return ScrollingPage(
      title: name,
      tint: album == null ? null : (id, album.image),
      showTitleAfter: switch (kind) { 'album' => 260, 'artist' => 170, _ => 0 },
      slivers: [
        SliverToBoxAdapter(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (album != null)
              Center(
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    boxShadow: [BoxShadow(color: Color(0x73000000), blurRadius: 44, offset: Offset(0, 18))],
                  ),
                  child: Cover(image: album.image, albumId: id, title: name, size: 208, radius: 8),
                ),
              ),
            if (kind == 'artist') Center(child: ArtistPhoto(image: '', name: name, size: 132)),
            if (kind != 'folder')
              Padding(
                padding: const EdgeInsets.fromLTRB(gutter, 20, gutter, 2),
                child: Semantics(
                  header: true,
                  child: Text(name,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 28, height: 34 / 28, fontWeight: FontWeight.w700)),
                ),
              ),
            if (album != null && album.artists.isNotEmpty)
              InkWell(
                onTap: album.artists.first.id.isEmpty ? null : () => openArtist(context, album.artists.first.id),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 44),
                  padding: const EdgeInsets.symmetric(horizontal: gutter),
                  alignment: Alignment.centerLeft,
                  child: Text(album.artistLine,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
                ),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: gutter),
              child: Text(
                [plural(tracks.length, 'song'), if (seconds > 0) length(seconds), 'on this phone'].join(', '),
                style: const TextStyle(fontSize: 14, color: Color(0xFFCFCFCF)),
              ),
            ),
            ActionBar(tracks: tracks, source: source),
          ]),
        ),
        if (theirs.isNotEmpty) ...[
          const SliverToBoxAdapter(child: SectionTitle('Albums', top: 4)),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 164 + 18 + MediaQuery.textScalerOf(context).scale(40),
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: gutter),
                itemCount: theirs.length,
                separatorBuilder: (_, _) => const SizedBox(width: 14),
                itemBuilder: (_, i) => AlbumCard(theirs[i]),
              ),
            ),
          ),
          if (tracks.isNotEmpty) const SliverToBoxAdapter(child: SectionTitle('Songs')),
        ],
        SliverList.builder(
          itemCount: tracks.length,
          itemBuilder: (_, i) => TrackRow(
            tracks[i],
            number: album != null && tracks[i].number > 0 ? tracks[i].number : null,
            subtitle: kind == 'artist' ? tracks[i].album : null,
            onTap: () => playFrom(ref, tracks, tracks[i], source),
          ),
        ),
      ],
    );
  }
}
