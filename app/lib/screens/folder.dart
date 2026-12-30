import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../player/player.dart';
import '../widgets/common.dart';
import '../widgets/download.dart';
import '../widgets/page.dart';
import '../widgets/playlists.dart';
import '../widgets/rows.dart';

String folderName(String path) {
  final parts = path.split('/').where((e) => e.isNotEmpty);
  return parts.isEmpty ? 'Folders' : parts.last;
}

/// [path] is what the page was asked for. The server skips folders that hold only one
/// other folder, so the page it sends back can be a deeper one.
List<Widget> _slivers(BuildContext context, WidgetRef ref, FolderPage p, String path, {bool top = false}) {
  final app = ref.watch(appProvider);
  final at = top ? p.path : path;
  final name = folderName(at);
  final source = folderSource(at, name);
  final songs = p.tracks.length + p.folders.fold<int>(0, (n, f) => n + f.trackCount);
  return [
    if (!top && songs > 0)
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(gutter, 0, gutter, 0),
          child: Text(
            [if (p.folders.isNotEmpty) plural(p.folders.length, 'folder'), plural(songs, 'song')].join(', '),
            style: Type.second,
          ),
        ),
      ),
    if (!top && songs > 0 || p.tracks.isNotEmpty)
      SliverToBoxAdapter(
        child: ActionBar(
          tracks: p.tracks,
          source: source,
          // With folders inside, play means everything in them too.
          onPlay: p.folders.isEmpty ? null : ({shuffle = false}) => playFolder(context, app, at, name, shuffle: shuffle),
          leading: [
            DownloadButton(SaveWhat.folder(app, at, name), noun: 'folder', known: p.tracks),
            IconButton(
              onPressed: () => showAddToPlaylist(context, SaveWhat.folder(app, at, name)),
              tooltip: 'Add to playlist',
              icon: const Icon(Icons.playlist_add_rounded, size: 28),
            ),
          ],
        ),
      ),
    SliverList.builder(itemCount: p.folders.length, itemBuilder: (_, i) => FolderRow(p.folders[i])),
    SliverList.builder(
      itemCount: p.tracks.length,
      itemBuilder: (_, i) => TrackRow(p.tracks[i], onTap: () => playFrom(ref, p.tracks, p.tracks[i], source)),
    ),
    if (p.folders.isEmpty && p.tracks.isEmpty)
      const SliverToBoxAdapter(
        child: Message(icon: Icons.folder_open_rounded, title: 'Empty folder', text: 'There is no music in here.'),
      ),
  ];
}

/// The top level, inside Library.
class FolderList extends ConsumerWidget {
  const FolderList(this.path, {super.key});
  final String path;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final page = ref.watch(folderProvider(path));
    final p = page.value;
    if (p == null) {
      return SingleChildScrollView(
        child: Loaded(page, onRetry: () => ref.invalidate(folderProvider(path)), data: (_) => const SizedBox()),
      );
    }
    return CustomScrollView(slivers: [
      ..._slivers(context, ref, p, path, top: path.isEmpty),
      const SliverPadding(padding: EdgeInsets.only(bottom: 24)),
    ]);
  }
}

class FolderScreen extends ConsumerWidget {
  const FolderScreen(this.path, {super.key});
  final String path;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final page = ref.watch(folderProvider(path));
    var p = page.value;
    if (p == null && page.hasError) {
      // The part of the folder this phone knows, when the server is away.
      ref.watch(downloadsProvider);
      final saved = ref.watch(appProvider).downloads.savedIn(path);
      if (saved.isNotEmpty) p = FolderPage(path, const [], saved);
    }
    return ScrollingPage(
      title: folderName(path),
      slivers: p != null
          ? _slivers(context, ref, p, path)
          : [
              SliverToBoxAdapter(
                child: Loaded(page, onRetry: () => ref.invalidate(folderProvider(path)), data: (_) => const SizedBox()),
              ),
            ],
    );
  }
}

class FavouritesScreen extends ConsumerWidget {
  const FavouritesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final page = ref.watch(favoriteSongsProvider);
    final marks = ref.watch(favoritesProvider);
    const source = PlaySource('favourites', 'favourites', 'Favourites');
    return ScrollingPage(title: 'Favourites', slivers: [
      if (page.value case final all?)
        ...() {
          final tracks = [for (final t in all) if (marks[t.id] ?? true) t];
          if (tracks.isEmpty) {
            return const [
              SliverToBoxAdapter(
                child: Message(
                  icon: Icons.favorite_border_rounded,
                  title: 'No favourites yet',
                  text: 'Tap the heart on a song and it appears here.',
                ),
              ),
            ];
          }
          return [
            SliverToBoxAdapter(
              child: ActionBar(tracks: tracks, source: source, leading: [
                DownloadButton(
                  SaveWhat('favourites:all', 'Favourites', subtitle: 'Songs you love', load: () async => tracks),
                  noun: 'favourites',
                  known: tracks,
                ),
              ]),
            ),
            SliverList.builder(
              itemCount: tracks.length,
              itemBuilder: (_, i) => TrackRow(tracks[i], onTap: () => playFrom(ref, tracks, tracks[i], source)),
            ),
          ];
        }()
      else
        SliverToBoxAdapter(
          child: Loaded(page, onRetry: () => ref.invalidate(favoriteSongsProvider), data: (_) => const SizedBox()),
        ),
    ]);
  }
}
