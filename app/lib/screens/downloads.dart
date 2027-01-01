import 'dart:math';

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
import '../widgets/rows.dart';
import '../widgets/shelf.dart';
import 'library.dart';

/// Rows of songs under way. A folder of hundreds would bury everything below it.
const _shown = 12;

class DownloadsView extends ConsumerWidget {
  const DownloadsView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = ref.watch(downloadsProvider);
    final app = ref.watch(appProvider);
    final limit = ref.watch(settingsProvider.select((s) => s.limitGb));
    if (d.songs.isEmpty) {
      final on = ref.watch(settingsProvider.select((s) => s.auto));
      return ListView(padding: const EdgeInsets.only(bottom: 24), children: [const ShelfSection(), if (!on) const _Empty()]);
    }

    final done = d.done.toList()..sort((a, b) => b.at.compareTo(a.at));
    // Songs under way come first, so what is moving is always in sight.
    int rank(Saved s) => switch (s.state) {
          SaveState.downloading => 0,
          SaveState.failed => 1,
          SaveState.paused => 2,
          _ => 3,
        };
    final active = d.active.toList()
      ..sort((a, b) => rank(a) != rank(b) ? rank(a).compareTo(rank(b)) : a.at.compareTo(b.at));
    final failed = active.where((s) => s.state == SaveState.failed).length;
    final tracks = [for (final s in done) s.track];
    final groups = d.groups.values.toList().reversed.toList();
    const source = PlaySource('', 'Downloads', 'Downloads');

    return CustomScrollView(slivers: [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(gutter, 10, gutter, 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Text('${plural(done.length, 'song')}, ${bytes(d.used)}', style: Type.second),
              Text(limit == 0 ? 'No limit' : '$limit GB limit', style: Type.second),
            ]),
            if (limit > 0)
              LinearProgressIndicator(
                value: (d.used / (limit * (1 << 30))).clamp(0.0, 1.0),
                minHeight: 4,
                borderRadius: BorderRadius.circular(4),
                semanticsLabel: 'Storage used',
                // ignore: deprecated_member_use
                year2023: true,
              ),
            ValueListenableBuilder(
              valueListenable: app.downloads.notice,
              builder: (_, note, _) => note == null
                  ? const SizedBox.shrink()
                  : Padding(padding: const EdgeInsets.only(top: 4), child: Text(note, style: Type.second)),
            ),
          ]),
        ),
      ),
      const SliverToBoxAdapter(child: ShelfSection()),
      if (groups.isNotEmpty) ...[
        const SliverToBoxAdapter(child: SectionTitle('Collections', top: 12)),
        SliverList.builder(itemCount: groups.length, itemBuilder: (_, i) => _Group(groups[i])),
      ],
      if (active.isNotEmpty) ...[
        SliverToBoxAdapter(
          child: SectionTitle(
            'In progress',
            top: 12,
            action: failed > 0 ? 'Retry $failed' : null,
            onAction: app.downloads.retryAll,
          ),
        ),
        SliverList.builder(itemCount: min(active.length, _shown), itemBuilder: (_, i) => _Active(active[i])),
        if (active.length > _shown)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(gutter, 10, gutter, 6),
              child: Text('And ${plural(active.length - _shown, 'more song')} after these', style: Type.second),
            ),
          ),
      ],
      if (tracks.isNotEmpty) ...[
        SliverToBoxAdapter(
          child: SectionTitle(
            'Songs',
            top: 12,
            action: 'Shuffle',
            onAction: () => app.player.playAll(tracks, source, shuffle: true),
          ),
        ),
        SliverList.builder(
          itemCount: tracks.length,
          itemBuilder: (_, i) => TrackRow(tracks[i], onTap: () => playFrom(ref, tracks, tracks[i], source)),
        ),
      ],
      const SliverPadding(padding: EdgeInsets.only(bottom: 24)),
    ]);
  }
}

/// An album, folder or artist, with how far its download has come.
class _Group extends ConsumerWidget {
  const _Group(this.g);
  final SavedGroup g;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = ref.watch(downloadsProvider);
    final have = g.ids.where(d.has).length, all = g.ids.length;
    final share = d.shareOf(g.ids) ?? 0;
    final failed = g.ids.where((h) => d.songs[h]?.state == SaveState.failed).length;
    final kind = switch (g.kind) { 'folder' => 'Folder', 'artist' => 'Artist', 'favourites' => 'List', 'playlist' => 'Playlist', _ => g.subtitle };
    return Column(children: [
      ItemRow(
        art: GroupArt(g),
        title: g.title,
        subtitle: have == all
            ? '$kind, ${plural(have, 'song')}'
            : ['$have of ${plural(all, 'song')}', if (failed > 0) '$failed to retry'].join(', '),
        saved: have == all,
        onTap: () => switch (g.kind) {
          'folder' => openFolder(context, g.key),
          'artist' => openArtist(context, g.key),
          'playlist' => openPlaylist(context, g.key),
          'favourites' => openPage(context, 'favourites'),
          _ => openAlbum(context, g.key),
        },
        trailing: IconButton(
          onPressed: () => confirmRemove(context, ref.read(appProvider), g.id, g.title),
          tooltip: 'Remove ${g.title} from this phone',
          icon: const Icon(Icons.delete_outline_rounded, size: 22),
        ),
      ),
      if (have < all) _Bar(share),
    ]);
  }
}

class _Bar extends StatelessWidget {
  const _Bar(this.value);
  final double value;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(gutter + 70, 0, gutter, 6),
        child: LinearProgressIndicator(
          value: value.clamp(0, 1),
          minHeight: 3,
          borderRadius: BorderRadius.circular(3),
          // ignore: deprecated_member_use
          year2023: true,
        ),
      );
}

class _Active extends ConsumerWidget {
  const _Active(this.s);
  final Saved s;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dl = ref.watch(appProvider).downloads;
    final wifi = ref.watch(settingsProvider.select((v) => v.wifiOnly));
    final id = s.track.id;
    Widget button(IconData i, String tip, VoidCallback f) =>
        IconButton(onPressed: f, tooltip: '$tip ${s.track.title}', icon: Icon(i, size: 23));

    return Column(children: [
      ItemRow(
        art: Cover(image: s.track.image, albumId: s.track.albumId, size: 54),
        title: s.track.title,
        subtitle: switch (s.state) {
          SaveState.waiting => wifi ? 'Waiting for its turn or Wi-Fi' : 'Waiting for its turn',
          SaveState.downloading =>
            s.size > 0 ? '${(s.progress * 100).round()}% of ${bytes(s.size)}' : 'Starting',
          SaveState.paused => 'Paused at ${(s.progress * 100).round()}%',
          _ => s.error,
        },
        onTap: () {},
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          switch (s.state) {
            SaveState.downloading => button(Icons.pause_rounded, 'Pause', () => dl.pause(id)),
            SaveState.paused => button(Icons.play_arrow_rounded, 'Resume', () => dl.resume(id)),
            SaveState.failed => button(Icons.refresh_rounded, 'Retry', () => dl.retry(id)),
            _ => const SizedBox.shrink(),
          },
          button(Icons.close_rounded, 'Cancel', () => dl.removeSong(id)),
        ]),
      ),
      if (s.state == SaveState.downloading || s.state == SaveState.paused)
        _Bar(s.progress),
    ]);
  }
}

class _Empty extends ConsumerWidget {
  const _Empty();
  @override
  Widget build(BuildContext context, WidgetRef ref) => Message(
        icon: Icons.download_for_offline_outlined,
        title: 'Take your music with you',
        text: 'Download an album, a playlist, a folder or a song, and it plays with its cover and lyrics when your server is out of reach.',
        action: 'Choose albums',
        onAction: () => ref.read(libraryFilterProvider.notifier).set(LibraryFilter.albums),
      );
}
