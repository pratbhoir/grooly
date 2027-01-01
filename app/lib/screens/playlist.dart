import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../nav.dart';
import '../widgets/bars.dart';
import '../widgets/common.dart';
import '../widgets/download.dart';
import '../widgets/page.dart';
import '../widgets/playlists.dart';
import '../widgets/rows.dart';

/// All playlists, inside Library.
class PlaylistsView extends ConsumerWidget {
  const PlaylistsView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lists = ref.watch(playlistsProvider);
    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(playlistsProvider);
        try {
          await ref.read(playlistsProvider.future);
        } on Exception {
          // The page shows what went wrong.
        }
      },
      color: Shade.onWhite,
      backgroundColor: Shade.text,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          NewPlaylistRow(onTap: () async {
            final made = await newPlaylist(context, ref.read(appProvider));
            if (made != null && context.mounted) openPlaylist(context, made.id);
          }),
          Loaded(
            lists,
            onRetry: () => ref.invalidate(playlistsProvider),
            data: (all) => all.isEmpty
                ? const Message(
                    icon: Icons.queue_music_rounded,
                    title: 'No playlists yet',
                    text: 'Make one here, or choose "Add to playlist" in the menu of any song, album or folder.',
                  )
                : Column(children: [for (final l in all) PlaylistRow(l)]),
          ),
        ],
      ),
    );
  }
}

class PlaylistScreen extends ConsumerStatefulWidget {
  const PlaylistScreen(this.id, {super.key});
  final String id;
  @override
  ConsumerState<PlaylistScreen> createState() => _PlaylistScreenState();
}

class _PlaylistScreenState extends ConsumerState<PlaylistScreen> {
  late final App _app = ref.read(appProvider);
  var _editing = false;

  /// The songs as just changed here, until the server's own list is back.
  List<Track>? _local;
  var _shown = const <Track>[];

  /// Changes go to the server one after another, so quick ones land in order.
  Future<void> _chain = Future.value();
  var _pending = 0;

  void _change(List<Track> next, Future<void> Function(Api) send) {
    _pending++;
    _local = _shown = next;
    if (mounted) setState(() {});
    _chain = _chain.then((_) async {
      var failed = false;
      try {
        await send(_app.api);
      } on Exception catch (e) {
        failed = true;
        if (mounted) say(context, 'Not saved. $e');
      }
      if (--_pending > 0) return;
      if (failed && mounted) setState(() => _local = null);
      _app.lists.value++;
    });
  }

  void _remove(Track t) {
    final at = _shown.indexWhere((e) => identical(e, t));
    if (at < 0) return;
    final after = at + 1 < _shown.length ? _shown[at + 1] : null;
    _change([..._shown]..removeAt(at), (api) => api.removeFromPlaylist(widget.id, t));
    say(context, 'Removed "${t.title}"', action: 'Undo', onAction: () {
      if (_shown.any((e) => e.id == t.id)) return;
      _change([..._shown]..insert(at.clamp(0, _shown.length), t), (api) async {
        await api.addToPlaylist(widget.id, [t.id]);
        if (after != null) await api.moveInPlaylist(widget.id, t, after);
      });
    });
  }

  void _move(int from, int to) {
    if (from == to) return;
    final next = [..._shown];
    final t = next.removeAt(from);
    next.insert(to, t);
    final before = to + 1 < next.length ? next[to + 1] : null;
    _change(next, (api) => api.moveInPlaylist(widget.id, t, before));
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.id;
    final page = ref.watch(playlistProvider(id));
    ref.listen(playlistProvider(id), (_, now) {
      if (_local != null && _pending == 0 && !now.isLoading) setState(() => _local = null);
    });
    final away = !ref.watch(reachableProvider);

    var p = page.value;
    if (p == null && page.hasError) {
      // The playlist as far as the phone knows it, when the server is away.
      final d = ref.watch(downloadsProvider);
      final g = d.groups['playlist:$id'];
      if (g != null) {
        final songs = [for (final h in g.ids) if (d.has(h)) d.songs[h]!.track];
        p = PlaylistPage(Playlist(id: id, name: g.title, count: songs.length, images: [for (final i in g.image.split(' ')) if (i.isNotEmpty) i]), songs);
      }
    }
    if (p == null) {
      return ScrollingPage(title: '', slivers: [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Loaded(page, onRetry: () => ref.invalidate(playlistProvider(id)), data: (_) => const SizedBox()),
        ),
      ]);
    }

    final list = p.info;
    final tracks = _shown = _local ?? p.tracks;
    final editing = _editing && !away && tracks.isNotEmpty;
    return PopScope(
      canPop: !editing,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) setState(() => _editing = false);
      },
      child: ScrollingPage(
        title: list.name,
        tint: list.images.isEmpty ? null : (list.images.first, list.images.first),
        showTitleAfter: 260,
        actions: [
          IconButton(
            onPressed: () => showPlaylistMenu(context, list, onDeleted: () {
              if (mounted) Navigator.of(this.context).pop();
            }),
            tooltip: 'More options for ${list.name}',
            icon: const Icon(Icons.more_vert_rounded),
          ),
        ],
        slivers: [
          SliverToBoxAdapter(child: _head(list, tracks, editing: editing, away: away, waiting: p.waiting)),
          if (tracks.isEmpty)
            SliverToBoxAdapter(
              child: Message(
                icon: Icons.playlist_add_rounded,
                title: 'Nothing in here yet',
                text: 'Open the menu of a song, album or folder and choose "Add to playlist".',
                action: list.editable ? 'Find songs' : null,
                onAction: () => context.go('/search'),
              ),
            )
          else if (editing)
            SliverReorderableList(
              itemCount: tracks.length,
              onReorderItem: _move,
              proxyDecorator: (child, _, _) => Material(color: Shade.raised, child: child),
              itemBuilder: (_, i) => TrackRow(
                tracks[i],
                key: ObjectKey(tracks[i]),
                onTap: () => playFrom(ref, tracks, tracks[i], playlistSource(list)),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                    onPressed: () => _remove(tracks[i]),
                    tooltip: 'Remove ${tracks[i].title}',
                    icon: const Icon(Icons.remove_circle_outline_rounded, size: 22),
                  ),
                  ReorderableDragStartListener(
                    index: i,
                    child: Semantics(
                      label: 'Drag to move ${tracks[i].title}',
                      child: const SizedBox.square(
                        dimension: 48,
                        child: Icon(Icons.drag_handle_rounded, size: 24, color: Shade.soft),
                      ),
                    ),
                  ),
                ]),
              ),
            )
          else
            SliverList.builder(
              itemCount: tracks.length,
              itemBuilder: (_, i) => TrackRow(
                tracks[i],
                subtitle: tracks[i].why.isEmpty ? null : '${tracks[i].artistLine} • ${tracks[i].why}',
                onTap: () => playFrom(ref, tracks, tracks[i], playlistSource(list)),
                onRemove: list.editable ? () => _remove(tracks[i]) : null,
              ),
            ),
        ],
      ),
    );
  }

  Widget _head(Playlist list, List<Track> tracks, {required bool editing, required bool away, required int waiting}) {
    final seconds = tracks.fold(0, (n, t) => n + t.seconds);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Center(
        child: DecoratedBox(
          decoration: const BoxDecoration(
            boxShadow: [BoxShadow(color: Color(0x73000000), blurRadius: 44, offset: Offset(0, 18))],
          ),
          child: artOf(list, size: 208, radius: 8),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(gutter, 20, gutter, 6),
        child: Semantics(
          header: true,
          child: Text(list.name,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 28, height: 34 / 28, fontWeight: FontWeight.w700)),
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: gutter),
        child: Text(
          [
            if (list.note.isEmpty) 'Playlist',
            plural(tracks.length, 'song'),
            if (seconds > 0) length(seconds),
            if (waiting > 0) '$waiting on the way',
          ].join(', '),
          style: const TextStyle(fontSize: 14, color: Color(0xFFCFCFCF)),
        ),
      ),
      if (away && tracks.isNotEmpty)
        if (playable(ref, tracks).length case final here)
          Container(
            margin: const EdgeInsets.fromLTRB(gutter, 14, gutter, 4),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
            decoration: BoxDecoration(color: const Color(0x1AFFFFFF), borderRadius: BorderRadius.circular(14)),
            child: Row(spacing: 14, children: [
              const Icon(Icons.cloud_off_rounded, size: 22, color: Color(0xFFC8C0CD)),
              Expanded(
                child: Text(
                  here == tracks.length
                      ? 'Can\'t reach your server. All of these songs are on this phone.'
                      : here == 0
                          ? 'Can\'t reach your server. None of these songs are on this phone.'
                          : 'Can\'t reach your server. $here of ${tracks.length} songs are on this phone. The others are grey until it is back.',
                  style: const TextStyle(fontSize: 14, height: 19 / 14),
                ),
              ),
            ]),
          ),
      if (list.note.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(gutter, 4, gutter, 0),
          child: Text(list.note, style: Type.second),
        ),
      if (editing)
        Padding(
          padding: const EdgeInsets.fromLTRB(gutter, 4, gutter, 8),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Row(children: [
              const Expanded(child: Text('Drag songs into the order you like', style: Type.second)),
              const SizedBox(width: 12),
              Pill('Done', on: true, onTap: () => setState(() => _editing = false)),
            ]),
          ),
        )
      else if (tracks.isNotEmpty)
        ActionBar(tracks: tracks, source: playlistSource(list), leading: [
          DownloadButton(SaveWhat.playlist(_app, list), noun: 'playlist', known: tracks),
          if (list.editable && !away)
            IconButton(
              onPressed: () => setState(() => _editing = true),
              tooltip: 'Edit songs',
              icon: const Icon(Icons.swap_vert_rounded, size: 27),
            ),
        ]),
    ]);
  }
}
