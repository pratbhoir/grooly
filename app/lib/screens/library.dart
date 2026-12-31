import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/answers.dart';
import '../core/app.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../nav.dart';
import '../widgets/common.dart';
import '../widgets/cover.dart';
import '../widgets/playlists.dart';
import '../widgets/requests.dart';
import '../widgets/rows.dart';
import '../widgets/scan.dart';
import 'downloads.dart';
import 'folder.dart';
import 'phone.dart';
import 'playlist.dart';

/// In the order of the chips. Downloads and phone music have rows below them, so they go last.
enum LibraryFilter { playlists, albums, artists, folders, downloads, phone }

class _Filter extends Notifier<LibraryFilter?> {
  @override
  LibraryFilter? build() => null;
  void set(LibraryFilter? f) => state = f;
}

final libraryFilterProvider = NotifierProvider<_Filter, LibraryFilter?>(_Filter.new);

void showLibrary(BuildContext context, WidgetRef ref, LibraryFilter filter) {
  ref.read(libraryFilterProvider.notifier).set(filter);
  context.go('/library');
}

class LibraryScreen extends ConsumerWidget {
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(libraryFilterProvider);
    void set(LibraryFilter? f) => ref.read(libraryFilterProvider.notifier).set(f);

    return PopScope(
      canPop: filter == null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) set(null);
      },
      child: SafeArea(
        bottom: false,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(gutter, 4, 4, 0),
            child: Row(children: [
              Expanded(child: Semantics(header: true, child: const Text('Library', style: Type.page))),
              const ScanButton(),
              IconButton(
                onPressed: () => context.go('/search'),
                tooltip: 'Search',
                icon: const Icon(Icons.search_rounded),
              ),
              IconButton(
                onPressed: () => context.push('/settings'),
                tooltip: 'Settings',
                icon: const Icon(Icons.settings_outlined),
              ),
            ]),
          ),
          PillStrip([
            if (filter != null)
              IconButton.filled(
                onPressed: () => set(null),
                tooltip: 'Clear filter',
                style: IconButton.styleFrom(
                  backgroundColor: Shade.chip,
                  foregroundColor: Shade.text,
                  minimumSize: const Size(36, 36),
                  fixedSize: const Size(36, 36),
                  padding: EdgeInsets.zero,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                icon: const Icon(Icons.close_rounded, size: 20),
              ),
            for (final f in LibraryFilter.values)
              if (filter == null || f == filter)
                Pill(
                  switch (f) {
                    LibraryFilter.downloads => 'Downloads',
                    LibraryFilter.phone => 'Phone music',
                    LibraryFilter.playlists => 'Playlists',
                    LibraryFilter.albums => 'Albums',
                    LibraryFilter.artists => 'Artists',
                    LibraryFilter.folders => 'Folders',
                  },
                  on: f == filter,
                  onTap: () => set(f == filter ? null : f),
                ),
          ]),
          const SizedBox(height: 4),
          Expanded(
            child: switch (filter) {
              null => const _Overview(),
              LibraryFilter.downloads => const DownloadsView(),
              LibraryFilter.phone => const PhoneView(),
              LibraryFilter.playlists => const PlaylistsView(),
              LibraryFilter.albums => const _AllAlbums(),
              LibraryFilter.artists => const _AllArtists(),
              LibraryFilter.folders => const FolderList(''),
            },
          ),
        ]),
      ),
    );
  }
}

class _Overview extends ConsumerWidget {
  const _Overview();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = ref.watch(downloadsProvider);
    final lists = ref.watch(playlistsProvider).value?.length;
    final phone = ref.watch(phoneSongsProvider).length;
    final signedIn = ref.watch(sessionProvider.select((s) => s != null));
    final wishes = signedIn ? ref.watch(wishesProvider).value : null;
    final asked = wishes?.asked.length ?? 0;
    final coming = wishes?.mine.where((w) => w.state == 'asked' || w.state == 'approved').length ?? 0;
    // New albums come last here, after what was played, wherever the home page shows them.
    final home = ref.watch(homeProvider).value ?? const <HomeRow>[];
    final recent = home
        .where((r) => r.id != 'recently_added')
        .followedBy(home.where((r) => r.id == 'recently_added'))
        .expand((r) => r.items)
        .where((i) => i is Album || i is Artist || i is Playlist && !i.id.startsWith(autoMark))
        .toList();
    final seen = <String>{};
    recent.retainWhere((i) => seen.add(switch (i) { Album() => i.id, Artist() => i.id, _ => (i as Playlist).id }));
    return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
      ItemRow(
        art: const HeartArt(),
        title: 'Favourites',
        subtitle: 'Songs you love',
        onTap: () => openPage(context, 'favourites'),
      ),
      ItemRow(
        art: const _Mark(Icons.download_done_rounded),
        title: 'Downloads',
        subtitle: d.done.isEmpty ? 'Nothing downloaded yet' : '${plural(d.done.length, 'song')}, ${bytes(d.used)}',
        onTap: () => ref.read(libraryFilterProvider.notifier).set(LibraryFilter.downloads),
      ),
      ItemRow(
        art: const _Mark(Icons.smartphone_rounded),
        title: 'Phone music',
        subtitle: phone == 0 ? 'Songs already stored on this phone' : plural(phone, 'song'),
        onTap: () => ref.read(libraryFilterProvider.notifier).set(LibraryFilter.phone),
      ),
      ItemRow(
        art: const PlaylistArt([]),
        title: 'Playlists',
        subtitle: lists == null ? 'Your own mixes' : plural(lists, 'playlist'),
        onTap: () => ref.read(libraryFilterProvider.notifier).set(LibraryFilter.playlists),
      ),
      ItemRow(
        art: const _Mark(Icons.history_rounded),
        title: 'History',
        subtitle: 'What you played, day by day',
        onTap: () => openPage(context, 'history'),
      ),
      if (signedIn) ...[
        ItemRow(
          art: const _Mark(Icons.bar_chart_rounded),
          title: 'Your listening',
          subtitle: 'Time, top artists, albums and songs',
          onTap: () => openPage(context, 'listening'),
        ),
        ItemRow(
          art: const _Mark(Icons.move_to_inbox_rounded),
          title: 'Requests',
          subtitle: asked > 0
              ? '${plural(asked, 'request')} waiting for you'
              : coming > 0
                  ? '${plural(coming, 'request')} on the way'
                  : 'Add music with a link',
          trailing: asked > 0 ? Padding(padding: const EdgeInsets.only(right: 16), child: ExcludeSemantics(child: WaitingCount(asked))) : null,
          onTap: () => openPage(context, 'requests'),
        ),
      ],
      if (recent.isNotEmpty) const SectionTitle('Recent', top: 12),
      for (final i in recent.take(40)) ObjectRow(i),
    ]);
  }
}

class _Mark extends StatelessWidget {
  const _Mark(this.icon);
  final IconData icon;
  @override
  Widget build(BuildContext context) => Container(
        width: 54,
        height: 54,
        decoration: BoxDecoration(color: Shade.raised, borderRadius: BorderRadius.circular(4)),
        child: Icon(icon, size: 26),
      );
}

/// Loads a long list a page at a time as it scrolls.
class _Pager<T> extends ConsumerStatefulWidget {
  const _Pager({super.key, required this.load, required this.grid, required this.item});
  final Future<({List<T> items, int total})> Function(int start) load;
  final bool grid;
  final Widget Function(T, double width) item;
  @override
  ConsumerState<_Pager<T>> createState() => _PagerState<T>();
}

class _PagerState<T> extends ConsumerState<_Pager<T>> {
  final _items = <T>[];
  int? _total;
  Object? _error;
  var _busy = false;

  @override
  void initState() {
    super.initState();
    _more();
  }

  Future<void> _more() async {
    if (_busy || (_total != null && _items.length >= _total!)) return;
    _busy = true;
    try {
      final r = await widget.load(_items.length);
      if (!mounted) return;
      setState(() {
        _error = null;
        _items.addAll(r.items);
        // An empty page ends the list even if the count disagrees.
        _total = r.items.isEmpty ? _items.length : r.total;
      });
    } on Exception catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(reachableProvider, (_, yes) {
      if (yes && _error != null) _more();
    });
    if (_items.isEmpty) {
      return SingleChildScrollView(
        child: Loaded<int>(
          _error != null
              ? AsyncError(_error!, StackTrace.empty)
              : _total == null
                  ? const AsyncLoading()
                  : const AsyncData(0),
          onRetry: () {
            setState(() => _error = null);
            _more();
          },
          data: (_) => const Message(
            icon: Icons.library_music_outlined,
            title: 'Nothing here yet',
            text: 'Add music folders in the web client. They appear here after a scan.',
          ),
        ),
      );
    }
    return LayoutBuilder(builder: (context, c) {
      final columns = (c.maxWidth / 200).round().clamp(2, 6);
      final width = (c.maxWidth - 2 * gutter - (columns - 1) * 14) / columns;
      return NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n.metrics.extentAfter < 900) _more();
          return false;
        },
        child: Scrollbar(
          child: widget.grid
              ? GridView.builder(
                  padding: const EdgeInsets.fromLTRB(gutter, 8, gutter, 24),
                  itemCount: _items.length,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    crossAxisSpacing: 14,
                    mainAxisSpacing: 16,
                    mainAxisExtent: width + 12 + MediaQuery.textScalerOf(context).scale(41),
                  ),
                  itemBuilder: (_, i) => widget.item(_items[i], width),
                )
              : ListView.builder(
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: _items.length,
                  itemBuilder: (_, i) => widget.item(_items[i], c.maxWidth),
                ),
        ),
      );
    });
  }
}

class _AllAlbums extends ConsumerStatefulWidget {
  const _AllAlbums();
  @override
  ConsumerState<_AllAlbums> createState() => _AllAlbumsState();
}

class _AllAlbumsState extends ConsumerState<_AllAlbums> {
  var _sort = 'new';
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SortButton(const {
          'new': 'Recently added',
          'name': 'Title',
          'year': 'Release date',
          'last': 'Recently played',
          'plays': 'Most played',
        }, _sort, (v) => setState(() => _sort = v)),
        Expanded(
          child: _Pager<Album>(
            key: ValueKey((_sort, ref.watch(libraryProvider))),
            grid: true,
            load: (start) => ref.read(appProvider).api.albums(start, sort: _sort),
            item: (a, w) => AlbumCard(a, width: w),
          ),
        ),
      ]);
}

class _AllArtists extends ConsumerStatefulWidget {
  const _AllArtists();
  @override
  ConsumerState<_AllArtists> createState() => _AllArtistsState();
}

class _AllArtistsState extends ConsumerState<_AllArtists> {
  var _sort = 'name';
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SortButton(const {
          'name': 'Name',
          'songs': 'Most songs',
          'last': 'Recently played',
          'plays': 'Most played',
        }, _sort, (v) => setState(() => _sort = v)),
        Expanded(
          child: _Pager<Artist>(
            key: ValueKey((_sort, ref.watch(libraryProvider))),
            grid: false,
            load: (start) => ref.read(appProvider).api.artists(start, sort: _sort),
            item: (a, _) => ItemRow(
              art: ArtistPhoto(image: a.image, name: a.name, id: a.id),
              title: a.name,
              subtitle: plural(a.trackCount, 'song'),
              onTap: () => openArtist(context, a.id),
            ),
          ),
        ),
      ]);
}
