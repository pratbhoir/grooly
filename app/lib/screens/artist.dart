import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../player/player.dart';
import '../widgets/common.dart';
import '../widgets/cover.dart';
import '../widgets/download.dart';
import '../widgets/page.dart';
import '../widgets/playlists.dart';
import '../widgets/rows.dart';
import '../widgets/track_menu.dart';

class ArtistScreen extends ConsumerWidget {
  const ArtistScreen(this.id, {super.key});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final page = ref.watch(artistProvider(id));
    final p = page.value;
    if (p == null) {
      return ScrollingPage(title: '', slivers: [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Loaded(page, onRetry: () => ref.invalidate(artistProvider(id)), data: (_) => const SizedBox()),
        ),
      ]);
    }
    final source = PlaySource('artist:$id', 'artist', p.artist.name);
    final fav = ref.watch(favoritesProvider)[id] ?? p.artist.favorite;

    final what = SaveWhat(
      'artist:$id',
      p.artist.name,
      subtitle: 'Artist',
      image: p.artist.image,
      load: () => ref.read(appProvider).api.artistTracks(id),
    );

    Future<void> playAll({bool shuffle = false}) async {
      final app = ref.read(appProvider);
      try {
        final all = await app.api.artistTracks(id);
        await app.player.playAll(all, source, shuffle: shuffle);
      } on Exception {
        // The page holds only the top songs, which is still better than nothing.
        final some = [for (final t in p.tracks) if (app.downloads.value.has(t.id)) t];
        if (some.isNotEmpty) {
          await app.player.playAll(some, source, shuffle: shuffle);
        } else if (context.mounted) {
          say(context, 'Can\'t reach your server');
        }
      }
    }

    return ScrollingPage(
      title: p.artist.name,
      showTitleAfter: 270,
      header: _Hero(p.artist, p.photo),
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 2, gutter, 0),
            child: Row(children: [
              IconButton(
                isSelected: fav,
                onPressed: () => toggleFavorite(context, ref, 'artist', id, !fav),
                tooltip: fav ? 'Remove from favourites' : 'Add to favourites',
                icon: const Icon(Icons.favorite_border_rounded, size: 26),
                selectedIcon: const Icon(Icons.favorite_rounded, size: 26),
              ),
              if (p.artist.trackCount > 0)
                DownloadButton(
                  what,
                  noun: 'all songs by this artist',
                  known: p.tracks,
                ),
              if (p.artist.trackCount > 0)
                IconButton(
                  onPressed: () => showAddToPlaylist(context, what),
                  tooltip: 'Add to playlist',
                  icon: const Icon(Icons.playlist_add_rounded, size: 28),
                ),
              const Spacer(),
              IconButton(
                onPressed: () => playAll(shuffle: true),
                tooltip: 'Shuffle',
                icon: const Icon(Icons.shuffle_rounded, size: 26),
              ),
              const SizedBox(width: 8),
              PlayButton(onPressed: playAll),
            ]),
          ),
        ),
        if (p.tracks.isNotEmpty) const SliverToBoxAdapter(child: SectionTitle('Top songs', top: 8)),
        SliverList.builder(
          itemCount: p.tracks.length,
          itemBuilder: (_, i) => TrackRow(
            p.tracks[i],
            subtitle: [
              p.tracks[i].album,
              if (p.tracks[i].why.isNotEmpty) p.tracks[i].why,
            ].join(', '),
            onTap: () => playFrom(ref, p.tracks, p.tracks[i], source),
          ),
        ),
        for (final s in p.sections.entries)
          SliverToBoxAdapter(
            child: Column(children: [
              SectionTitle(s.key),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: gutter),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 14, children: [
                  for (final Album a in s.value)
                    AlbumCard(a, subtitle: s.key == 'Appears on' ? a.artistLine : a.year?.toString()),
                ]),
              ),
            ]),
          ),
        if (p.near.isNotEmpty)
          SliverToBoxAdapter(
            child: Column(children: [
              const SectionTitle('Often played together'),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: gutter),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 14, children: [for (final a in p.near) ArtistCard(a)]),
              ),
            ]),
          ),
      ],
    );
  }
}

/// The photo, fading into the black page. The top is darkened too, so the back
/// button stays visible on pale photos.
class _Hero extends ConsumerWidget {
  const _Hero(this.artist, this.photo);
  final Artist artist;
  final String photo;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final url = ref.watch(appProvider).api.artistUrl(artist.image, large: true);
    final drawn = DrawnCover(seed: artist.name, title: artist.name);
    return SizedBox(
      height: 360,
      child: Stack(fit: StackFit.expand, children: [
        if (url == null)
          drawn
        else
          CachedNetworkImage(
            imageUrl: url,
            httpHeaders: ref.watch(appProvider).api.pictureHeaders,
            cacheManager: coverCache,
            fit: BoxFit.cover,
            alignment: const Alignment(0, -.6),
            placeholder: (_, _) => const ColoredBox(color: Shade.bar),
            errorWidget: (_, _, _) => drawn,
          ),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color(0x80000000),
                Color(0x00000000),
                Color(0x14000000),
                Color(0x80000000),
                Color(0xDB000000),
                Color(0xFF000000),
              ],
              stops: [0, .28, .45, .72, .9, 1],
            ),
          ),
        ),
        Positioned(
          left: gutter,
          right: gutter,
          bottom: 4,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Semantics(
              header: true,
              child: Text(
                artist.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 38, height: 44 / 38, fontWeight: FontWeight.w700, letterSpacing: -.4),
              ),
            ),
            Text(
              '${plural(artist.trackCount, 'song')} in your library',
              style: const TextStyle(fontSize: 14, height: 22 / 14, color: Color(0xFFC4C4C4)),
            ),
            if (photo.isNotEmpty)
              Text(photo, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, height: 17 / 12, color: Color(0xFFB0B0B0))),
          ]),
        ),
      ]),
    );
  }
}
