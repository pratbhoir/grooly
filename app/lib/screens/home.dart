import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app.dart';
import '../core/home.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../core/tint.dart';
import '../nav.dart';
import '../player/player.dart';
import '../widgets/bars.dart';
import '../widgets/common.dart';
import '../widgets/cover.dart';
import '../widgets/playlists.dart' show showPlaylistMenu;
import '../widgets/rows.dart';
import 'home_parts.dart';
import 'library.dart';

String greeting(DateTime t) => switch (t.hour) {
      >= 5 && < 12 => 'Good morning',
      >= 12 && < 17 => 'Good afternoon',
      _ => 'Good evening',
    };

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final home = ref.watch(homeProvider);
    final info = ref.watch(homeInfoProvider).value;
    final away = !ref.watch(reachableProvider);
    final track = ref.watch(nowProvider.select((n) => n.track));
    final rows = home.value ?? const <HomeRow>[];
    final first = rows.expand((r) => r.items).whereType<Album>().firstOrNull;

    Future<void> refresh() async {
      ref
        ..invalidate(homeInfoProvider)
        ..invalidate(homeProvider);
      try {
        await ref.read(homeProvider.future);
      } on Exception {
        // The page shows what went wrong.
      }
    }

    final id = track?.albumId ?? info?.last?.albumId ?? first?.id ?? '';
    return _Glow(
      albumId: id,
      image: track?.image ?? info?.last?.image ?? first?.image ?? '',
      child: _UnderStatusBar(
        child: RefreshIndicator(
        onRefresh: refresh,
        color: Shade.onWhite,
        backgroundColor: Shade.text,
        edgeOffset: MediaQuery.paddingOf(context).top,
        child: ListView(
          padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top + 4, bottom: 28),
          children: [
            Padding(
              padding: const EdgeInsets.only(left: gutter, right: 4),
              child: Row(children: [
                Expanded(
                  child: Semantics(header: true, child: Text(greeting(DateTime.now()), style: Type.page)),
                ),
                IconButton(
                  onPressed: () => openPage(context, 'history'),
                  tooltip: 'History',
                  icon: const Icon(Icons.history_rounded),
                ),
                IconButton(
                  onPressed: () => context.push('/settings'),
                  tooltip: 'Settings',
                  icon: const Icon(Icons.settings_outlined),
                ),
              ]),
            ),
            PillStrip([
              Pill('Downloads', onTap: () => showLibrary(context, ref, LibraryFilter.downloads)),
              Pill('Favourites', onTap: () => openPage(context, 'favourites')),
              Pill('Playlists', onTap: () => showLibrary(context, ref, LibraryFilter.playlists)),
            ]),
            if (away) const AwayNote(),
            if (away) const _OnThisPhone(),
            if (info != null && home.hasValue)
              _Staged(info, rows, away: away)
            else if (home.hasValue && rows.isEmpty && !away)
              const Message(
                icon: Icons.library_music_outlined,
                title: 'Nothing played yet',
                text: 'Open Library or Search and play something. What you listen to appears here.',
              )
            else if (home.hasValue || !away)
              Loaded(home, onRetry: refresh, data: (r) => Column(children: [for (final row in r) _Row(row)])),
          ],
        ),
        ),
      ),
    );
  }
}

/// The page as the server knows the listener. Without a server that does, it stays the same for everyone.
class _Staged extends ConsumerWidget {
  const _Staged(this.info, this.rows, {required this.away});
  final HomeInfo info;
  final List<HomeRow> rows;
  final bool away;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = ref.watch(nowProvider.select((n) => n.track));
    final stage = stageNow(info.stage, playing: track != null);
    if (stage == Stage.empty) {
      if (away) return const SizedBox.shrink();
      final owner = ref.watch(adminProvider).value ?? false;
      return Message(
        icon: Icons.library_music_outlined,
        title: info.scanning ? 'Your music is being read' : 'No music yet',
        text: info.scanning
            ? 'It appears here as soon as that is done.'
            : owner
                ? 'Open Grooly in a web browser and add a music folder there.'
                : 'The owner of the server has not added music yet.',
        action: 'Look again',
        onAction: () => ref
          ..invalidate(homeInfoProvider)
          ..invalidate(homeProvider),
      );
    }
    List<T> of<T>(String id) => rows.where((r) => r.id == id).expand((r) => r.items).whereType<T>().toList();
    // The player at the bottom shows its song already.
    final last = track == null && const [Stage.start, Stage.regular, Stage.away].contains(stage) ? info.last : null;
    final welcome = !away && track == null && last == null && const [Stage.guest, Stage.off, Stage.fresh].contains(stage);
    // With one thing there is nothing to choose between. Pairs stay whole, so no gap is left.
    final recent = info.recent.take(info.recent.length ~/ 2 * 2).take(jumpBackMost).toList();
    final lists = listsFor(stage, of<Playlist>('made_for_you'));
    final often = of<Track>('often'), artists = of<Artist>('artists');
    final added = addedFor(of<Album>('recently_added'), recent, track ?? last);
    final cards = away ? const <String>[] : cardsFor(info, stage, welcome: welcome);
    return Column(children: [
      for (final part in away ? partsAway : partsOf(stage))
        ...switch (part) {
          HomePart.top when welcome => [Welcome(info, stage, [for (final a in added.take(5)) a.image])],
          HomePart.top => [if (last != null) LastSong(last, info.lastAt!), QuickPlay(info)],
          HomePart.growing => [if (info.growing) Growing(info)],
          HomePart.recent => [
              if (recent.isNotEmpty) ...[
                SectionTitle('Recently played', onMore: () => openPage(context, 'history')),
                RecentGrid(recent),
              ],
            ],
          HomePart.lists => [if (lists.isNotEmpty) _Row(HomeRow('made_for_you', listsTitle(stage, lists), lists))],
          HomePart.often => [if (often.isNotEmpty) _Row(HomeRow('often', 'You play these most', often))],
          HomePart.artists => [
              if (artists.isNotEmpty)
                _Row(HomeRow('artists', info.by >= 8 ? 'Artists you play' : 'Artists', artists)),
            ],
          HomePart.cards => [if (cards.isNotEmpty) StartCards(info, cards)],
          HomePart.added => [if (added.isNotEmpty) _Row(HomeRow('recently_added', 'New in your library', added))],
        },
    ]);
  }
}

/// Darkens the page where it passes under the clock and battery, once it has been scrolled.
class _UnderStatusBar extends StatefulWidget {
  const _UnderStatusBar({required this.child});
  final Widget child;
  @override
  State<_UnderStatusBar> createState() => _UnderStatusBarState();
}

class _UnderStatusBarState extends State<_UnderStatusBar> {
  double _shown = 0;

  bool _moved(ScrollMetrics m, int depth) {
    // Only the page itself, not the rows that slide sideways inside it.
    if (depth == 0 && m.axis == Axis.vertical) {
      final shown = (m.pixels / 24).clamp(0.0, 1.0);
      if (shown != _shown) setState(() => _shown = shown);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) => _moved(n.metrics, n.depth),
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: (n) => _moved(n.metrics, n.depth),
        child: Stack(children: [
          widget.child,
          if (top > 0)
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              height: top + 16,
              child: IgnorePointer(
                child: Opacity(
                  key: const ValueKey('status-fade'),
                  opacity: _shown,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Shade.page, Shade.page.withValues(alpha: .92), Shade.page.withValues(alpha: 0)],
                        stops: [0, top / (top + 16), 1],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

/// Two soft lights in the top corners, in the colours of what is playing.
class _Glow extends ConsumerStatefulWidget {
  const _Glow({required this.albumId, required this.image, required this.child});
  final String albumId, image;
  final Widget child;
  @override
  ConsumerState<_Glow> createState() => _GlowState();
}

class _GlowState extends ConsumerState<_Glow> {
  Tint _tint = Tint.neutral;

  @override
  Widget build(BuildContext context) {
    if (widget.albumId.isNotEmpty) {
      _tint = ref.watch(tintProvider((widget.albumId, widget.image))).value ?? _tint;
    }
    return Stack(children: [
      Positioned(
        left: 0,
        right: 0,
        top: 0,
        height: MediaQuery.sizeOf(context).height * .42,
        child: TweenAnimationBuilder(
          tween: _TintTween(end: _tint),
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 500),
          builder: (_, tint, _) => CustomPaint(painter: _GlowPainter(tint)),
        ),
      ),
      widget.child,
    ]);
  }
}

class _TintTween extends Tween<Tint> {
  _TintTween({super.end});
  @override
  Tint lerp(double t) => Tint.lerp(begin ?? end!, end!, t);
}

class _GlowPainter extends CustomPainter {
  _GlowPainter(this.tint);
  final Tint tint;

  @override
  void paint(Canvas canvas, Size size) {
    void light(double x, double w, double h, Color c) {
      canvas
        ..save()
        ..translate(x, 0)
        ..scale(1, h / w)
        ..drawCircle(
          Offset.zero,
          w,
          Paint()
            ..shader = RadialGradient(colors: [
              c.withValues(alpha: .60),
              c.withValues(alpha: .28),
              c.withValues(alpha: 0),
            ], stops: const [0, .45, 1])
                .createShader(Rect.fromCircle(center: Offset.zero, radius: w)),
        )
        ..restore();
    }

    canvas.clipRect(Offset.zero & size);
    light(0, size.width * .8, size.height * .8, tint.main);
    light(size.width, size.width * .85, size.height * .95, tint.glow);
  }

  @override
  bool shouldRepaint(_GlowPainter old) => old.tint != tint;
}

class AwayNote extends ConsumerWidget {
  const AwayNote({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => Padding(
        padding: const EdgeInsets.fromLTRB(gutter, 12, gutter, 0),
        child: DecoratedBox(
          decoration: BoxDecoration(color: Shade.chip, borderRadius: BorderRadius.circular(12)),
          child: Padding(
            padding: const EdgeInsets.only(left: 16, right: 6),
            child: Row(children: [
              const Icon(Icons.cloud_off_rounded, size: 20, color: Shade.soft),
              const SizedBox(width: 12),
              const Expanded(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('Can\'t reach your server. Music on this phone still plays.', style: TextStyle(height: 1.35)),
                ),
              ),
              TextButton(onPressed: () => ref.read(appProvider).api.ping(), child: const Text('Try again')),
            ]),
          ),
        ),
      );
}

class _OnThisPhone extends ConsumerWidget {
  const _OnThisPhone();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final saved = ref.watch(downloadsProvider).done.toList()..sort((a, b) => b.at.compareTo(a.at));
    final kept = [
      for (final k in {...ref.watch(aheadProvider), ...ref.watch(shelfProvider).songs}.values)
        if (!ref.watch(downloadsProvider).has(k.track.id)) k,
    ]
      ..sort((a, b) => b.at.compareTo(a.at));
    if (saved.isEmpty && kept.isEmpty) {
      return Message(
        icon: Icons.download_rounded,
        title: 'No downloads yet',
        text: 'When your server is back, download albums to keep them for times like this.',
        action: 'Try again',
        onAction: () => ref.read(appProvider).api.ping(),
      );
    }
    final tracks = [for (final s in saved) s.track, for (final k in kept) k.track];
    final source = saved.isEmpty ? const PlaySource('', 'Phone', 'On this phone') : const PlaySource('', 'Downloads', 'Downloads');
    return Column(children: [
      SectionTitle(
        'On this phone',
        action: 'Shuffle',
        onAction: () => ref.read(appProvider).player.playAll(tracks, source, shuffle: true),
      ),
      for (final t in tracks.take(12)) TrackRow(t, onTap: () => playFrom(ref, tracks, t, source)),
    ]);
  }
}

class _Row extends ConsumerWidget {
  const _Row(this.row);
  final HomeRow row;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tracks = row.items.whereType<Track>().toList();
    final albums = row.items.whereType<Album>().toList();
    final artists = row.items.whereType<Artist>().toList();
    final source = PlaySource('', 'Home', row.title);

    // A row of one kind gets the layout that suits it. A mixed row becomes a paged list.
    final Widget body;
    final lists = row.items.whereType<Playlist>().toList();
    if (row.id == 'recently_played') {
      // With one album there is nothing to choose between, and the mini player has it already.
      if (albums.length < jumpBackLeast) return const SizedBox.shrink();
      return Column(children: [SectionTitle(row.title, top: 8), RecentGrid(albums.take(jumpBackMost).toList())]);
    } else if (row.id == 'made_for_you') {
      body = _Strip(height: 148 + 78, text: 58, children: [for (final p in lists) _MixCard(p)]);
    } else if (albums.length == row.items.length) {
      body = _Strip(height: 164 + 58, children: [for (final a in albums) AlbumCard(a)]);
    } else if (artists.length == row.items.length) {
      body = _Strip(height: 112 + 32, children: [for (final a in artists) ArtistCard(a)]);
    } else {
      body = _Paged([
        for (final i in row.items) ObjectRow(i, onTrack: (t) => playFrom(ref, tracks, t, source)),
      ]);
    }
    return Column(children: [
      SectionTitle(
        row.title.isEmpty ? 'For you' : row.title,
        action: tracks.length > 1 ? 'Play all' : null,
        onAction: () => ref.read(appProvider).player.playAll(tracks, source),
        onMore: row.id == 'recently_added' ? () => showLibrary(context, ref, LibraryFilter.albums) : null,
      ),
      body,
    ]);
  }
}

class _Strip extends StatelessWidget {
  const _Strip({required this.height, this.text = 40, required this.children});
  final double height;

  /// Height of the lines of text under each card, at the usual text size.
  final double text;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    // The text under each card grows with the system text size.
    final extra = (MediaQuery.textScalerOf(context).scale(text) - text).clamp(0, text * 2).toDouble();
    return SizedBox(
      height: height + extra,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: gutter),
        itemCount: children.length,
        separatorBuilder: (_, _) => const SizedBox(width: 14),
        itemBuilder: (_, i) => children[i],
      ),
    );
  }
}

/// A list the server made, with what it is about in up to two lines.
class _MixCard extends StatelessWidget {
  const _MixCard(this.list);
  final Playlist list;
  @override
  Widget build(BuildContext context) => SizedBox(
        width: 148,
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => openPlaylist(context, list.id),
          onLongPress: () => showPlaylistMenu(context, list),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
            artOf(list, size: 148, radius: 8),
            const SizedBox(height: 6),
            Text(list.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.title),
            Text(list.note, maxLines: 2, overflow: TextOverflow.ellipsis, style: Type.second),
          ]),
        ),
      );
}

/// Four rows to a page, with the next page showing at the edge.
class _Paged extends StatelessWidget {
  const _Paged(this.rows);
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final many = rows.length > 4;
        final width = many ? (c.maxWidth - 44).clamp(240.0, 420.0) : c.maxWidth;
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: many ? PageSnap(width) : const NeverScrollableScrollPhysics(),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (var i = 0; i < rows.length; i += 4)
              SizedBox(width: width, child: Column(children: rows.skip(i).take(4).toList())),
          ]),
        );
      });
}

/// Stops a sideways list at the start of a page.
class PageSnap extends ScrollPhysics {
  const PageSnap(this.extent, {super.parent});
  final double extent;

  @override
  PageSnap applyTo(ScrollPhysics? ancestor) => PageSnap(extent, parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(ScrollMetrics position, double velocity) {
    if (position.outOfRange) return super.createBallisticSimulation(position, velocity);
    var page = position.pixels / extent;
    if (velocity < -toleranceFor(position).velocity) {
      page -= .5;
    } else if (velocity > toleranceFor(position).velocity) {
      page += .5;
    }
    final target = (page.roundToDouble() * extent).clamp(position.minScrollExtent, position.maxScrollExtent);
    if ((target - position.pixels).abs() < 1) return null;
    return ScrollSpringSimulation(spring, position.pixels, target, velocity, tolerance: toleranceFor(position));
  }

  @override
  bool get allowImplicitScrolling => false;
}
