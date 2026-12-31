import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../downloads/downloads.dart';
import '../nav.dart';
import '../player/player.dart';
import '../widgets/common.dart';
import '../widgets/cover.dart';
import '../widgets/download.dart';
import '../widgets/page.dart';
import '../widgets/playlists.dart';
import '../widgets/rows.dart';
import '../widgets/track_menu.dart';
import 'edit_songs.dart';

class AlbumScreen extends ConsumerWidget {
  const AlbumScreen(this.id, {super.key});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final page = ref.watch(albumProvider(id));
    final group = ref.watch(downloadsProvider.select((d) => d.groups['album:$id']));
    return ScrollingPage(
      title: page.value?.album.title ?? group?.title ?? '',
      tint: page.value == null ? null : (id, page.value!.album.image),
      showTitleAfter: 260,
      actions: [
        if (page.value case final a? when ref.watch(mayEditProvider))
          PopupMenuButton<VoidCallback>(
            tooltip: 'Album options',
            color: Shade.raised,
            icon: const Icon(Icons.more_vert_rounded),
            onSelected: (f) => f(),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: () => editAlbum(context, a.album),
                child: const Row(mainAxisSize: MainAxisSize.min, spacing: 14, children: [
                  Icon(Icons.edit_outlined, size: 22),
                  Flexible(child: Text('Edit details')),
                ]),
              ),
            ],
          ),
      ],
      slivers: [
        if (page.value case final a?)
          ..._content(context, ref, a)
        else if (page.hasError && group != null)
          ..._saved(ref, group)
        else
          SliverFillRemaining(
            hasScrollBody: false,
            child: Loaded(page, onRetry: () => ref.invalidate(albumProvider(id)), data: (_) => const SizedBox()),
          ),
      ],
    );
  }

  List<Widget> _content(BuildContext context, WidgetRef ref, AlbumPage a) {
    final source = PlaySource('album:$id', 'album', a.album.title);
    final what = SaveWhat(
      'album:$id',
      a.album.title,
      subtitle: a.album.artistLine,
      image: a.album.image,
      load: () async => a.tracks,
    );
    final fav = ref.watch(favoritesProvider)[id] ?? a.album.favorite;
    final discs = a.tracks.map((t) => t.disc).toSet().length > 1;
    final seconds = a.tracks.fold(0, (n, t) => n + t.seconds);

    return [
      SliverToBoxAdapter(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Center(
            child: DecoratedBox(
              decoration: const BoxDecoration(
                boxShadow: [BoxShadow(color: Color(0x73000000), blurRadius: 44, offset: Offset(0, 18))],
              ),
              child: Cover(image: a.album.image, albumId: id, size: 208, radius: 8),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(gutter, 20, gutter, 0),
            child: Semantics(
              header: true,
              child: Text(a.album.title,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 28, height: 34 / 28, fontWeight: FontWeight.w700)),
            ),
          ),
          InkWell(
            onTap: a.album.artists.isEmpty ? null : () => openArtist(context, a.album.artists.first.id),
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              padding: const EdgeInsets.symmetric(horizontal: gutter),
              alignment: Alignment.centerLeft,
              child: Text(a.album.artistLine,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: gutter),
            child: Text(
              ['Album', if (a.album.year != null) '${a.album.year}', plural(a.tracks.length, 'song'), length(seconds)]
                  .join(', '),
              style: const TextStyle(fontSize: 14, color: Color(0xFFCFCFCF)),
            ),
          ),
          ActionBar(
            tracks: a.tracks,
            source: source,
            leading: [
              DownloadButton(
                what,
                noun: 'album',
                known: a.tracks,
              ),
              IconButton(
                isSelected: fav,
                onPressed: () => toggleFavorite(context, ref, 'album', id, !fav),
                tooltip: fav ? 'Remove from favourites' : 'Add to favourites',
                icon: const Icon(Icons.favorite_border_rounded, size: 26),
                selectedIcon: const Icon(Icons.favorite_rounded, size: 26),
              ),
              IconButton(
                onPressed: () => showAddToPlaylist(context, what),
                tooltip: 'Add to playlist',
                icon: const Icon(Icons.playlist_add_rounded, size: 28),
              ),
            ],
          ),
        ]),
      ),
      SliverList.builder(
        itemCount: a.tracks.length,
        itemBuilder: (_, i) {
          final t = a.tracks[i];
          final row = TrackRow(t, number: t.number, onTap: () => playFrom(ref, a.tracks, t, source));
          final starts = discs && (i == 0 || a.tracks[i - 1].disc != t.disc);
          if (!starts) return row;
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(gutter, 14, gutter, 4),
              child: Text('Disc ${t.disc}', style: Type.second.copyWith(fontWeight: FontWeight.w600)),
            ),
            row,
          ]);
        },
      ),
    ];
  }

  /// The album page as far as the phone knows it, when the server is away.
  List<Widget> _saved(WidgetRef ref, SavedGroup g) {
    final d = ref.watch(downloadsProvider);
    final tracks = [for (final h in g.ids) if (d.has(h)) d.songs[h]!.track];
    final source = PlaySource('album:$id', 'album', g.title);
    return [
      SliverToBoxAdapter(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Center(child: Cover(image: g.image, albumId: id, size: 208, radius: 8)),
          Padding(padding: const EdgeInsets.fromLTRB(gutter, 20, gutter, 4), child: Text(g.title, style: Type.page)),
          Padding(padding: const EdgeInsets.symmetric(horizontal: gutter), child: Text(g.subtitle, style: Type.second)),
          ActionBar(tracks: tracks, source: source),
        ]),
      ),
      SliverList.builder(
        itemCount: tracks.length,
        itemBuilder: (_, i) =>
            TrackRow(tracks[i], number: tracks[i].number, onTap: () => playFrom(ref, tracks, tracks[i], source)),
      ),
    ];
  }
}
