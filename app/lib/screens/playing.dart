import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/models.dart';
import '../core/quality.dart';
import '../core/theme.dart';
import '../downloads/downloads.dart';
import '../nav.dart';
import '../widgets/cast.dart';
import '../widgets/common.dart';
import '../widgets/controls.dart';
import '../widgets/cover.dart';
import '../widgets/heart.dart';
import '../widgets/track_menu.dart';

const playerEnd = Color(0xFF0D0A12);

/// Follows a finger moving down and closes the page when it lets go far enough
/// or fast enough.
class DragToClose extends StatefulWidget {
  const DragToClose({super.key, required this.child});
  final Widget child;
  @override
  State<DragToClose> createState() => _DragToCloseState();
}

class _DragToCloseState extends State<DragToClose> with SingleTickerProviderStateMixin {
  late final _y = AnimationController.unbounded(vsync: this);

  @override
  void dispose() {
    _y.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
        onVerticalDragUpdate: (d) => _y.value = (_y.value + d.delta.dy).clamp(0, double.infinity),
        onVerticalDragEnd: (d) {
          final fast = (d.primaryVelocity ?? 0) > 700;
          if ((fast || _y.value > 160) && context.canPop()) {
            context.pop();
          } else {
            _y.animateTo(0, duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic);
          }
        },
        onVerticalDragCancel: () => _y.animateTo(0, duration: const Duration(milliseconds: 220)),
        child: AnimatedBuilder(
          animation: _y,
          builder: (_, child) => Transform.translate(offset: Offset(0, _y.value), child: child),
          child: widget.child,
        ),
      );
}

class PlayingScreen extends ConsumerWidget {
  const PlayingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = ref.watch(nowProvider);
    final entry = n.entry;
    if (entry == null) {
      return Scaffold(
        body: SafeArea(
          child: Message(
            icon: Icons.music_note_rounded,
            title: 'Nothing is playing',
            text: 'Choose a song to begin.',
            action: 'Close',
            onAction: () => context.pop(),
          ),
        ),
      );
    }
    final track = entry.track;
    final app = ref.watch(appProvider);
    final player = app.player;
    final fav = ref.watch(favoritesProvider)[track.id] ?? track.favorite;
    final saved = ref.watch(downloadsProvider.select((d) => d.songs[track.id]));
    final problem = ref.watch(problemProvider);
    final next = n.upNext.firstOrNull;
    final speaker = ref.watch(castProvider.select((c) => c.on ? c.speaker!.name : null));

    // A favourite, by tapping the cover twice. The button does the same.
    void twice(BuildContext context, Offset at) {
      if (track.onPhone) return say(context, 'This song can’t be a favourite');
      final on = !app.isFavorite(track);
      feel(on);
      HeartStage.of(context).play(at, on: on);
      if (!app.settings.value.heartTip) app.settings.change((s) => s.copyWith(heartTip: true));
      toggleSong(context, ref, track, on);
    }

    void press() {
      toggleSong(context, ref, track, !fav);
      if (fav || app.settings.value.heartTip) return;
      app.settings.change((s) => s.copyWith(heartTip: true));
      say(context, 'Tip: double-tap the cover to do this', seconds: 4);
    }

    final cover = Builder(
      builder: (context) => HeartCover(
        onTwice: (at) => twice(context, at),
        onSwipe: (next) => next ? player.skipToNext() : player.skipToPrevious(),
        child: DecoratedBox(
          decoration: const BoxDecoration(
            boxShadow: [BoxShadow(color: Color(0x6B000000), blurRadius: 50, offset: Offset(0, 22))],
          ),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 260),
            transitionBuilder: fading,
            child: Cover(
              key: ValueKey(entry.id),
              image: track.image,
              albumId: track.albumId,
              radius: 10,
            ),
          ),
        ),
      ),
    );

    final details = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _Tappable(
              onTap: () => openAlbum(context, track.albumId, fromPlayer: true),
              hint: 'Opens the album',
              at: Alignment.bottomLeft,
              child: Text(
                track.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 25, height: 30 / 25, fontWeight: FontWeight.w700),
              ),
            ),
            _Tappable(
              onTap: track.artists.isEmpty ? null : () => openArtist(context, track.artists.first.id, fromPlayer: true),
              hint: 'Opens the artist',
              at: Alignment.topLeft,
              child: Text(
                track.artistLine,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16, color: Color(0xFFD2CBD0)),
              ),
            ),
          ]),
        ),
        if (!track.onPhone)
          Padding(padding: const EdgeInsets.only(right: 12), child: HeartButton(key: ValueKey(track.id), on: fav, onPressed: press)),
      ]),
      if (problem != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 6),
          child: Row(spacing: 8, children: [
            const Icon(Icons.info_outline_rounded, size: 18),
            Expanded(child: Text(problem, style: const TextStyle(fontSize: 14))),
          ]),
        ),
      const SizedBox(height: 6),
      PillStrip(padding: 24, [
        Pill('Lyrics', round: true, icon: Icons.lyrics_outlined, onTap: () => context.push('/playing/lyrics')),
        if (!track.onPhone) switch (saved?.state) {
          null => Pill('Download', round: true, icon: Icons.download_rounded, onTap: () => app.downloads.addSong(track)),
          SaveState.done => Pill(
              'Downloaded',
              round: true,
              icon: Icons.download_done_rounded,
              onTap: () {
                app.downloads.removeSong(track.id);
                say(context, 'Removed from this phone', action: 'Undo', onAction: () => app.downloads.addSong(track));
              },
            ),
          SaveState.failed =>
            Pill('Retry', round: true, icon: Icons.refresh_rounded, onTap: () => app.downloads.retry(track.id)),
          _ => Pill('Downloading', round: true, progress: saved!.progress, onTap: () => app.downloads.removeSong(track.id)),
        },
        const _SleepPill(),
      ]),
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
        child: SeekBar(
          middle: speaker == null && !track.onPhone && saved?.state != SaveState.done ? _Streaming(track) : null,
        ),
      ),
      const Padding(padding: EdgeInsets.fromLTRB(12, 4, 12, 0), child: Transport()),
    ]);

    final header = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(children: [
        IconButton(
          onPressed: () => context.pop(),
          tooltip: 'Close player',
          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
        ),
        Expanded(
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.4,
            child: Column(children: [
              Text(
                speaker != null ? 'Playing on' : playingFrom(n.source.kind, n.source.name),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, height: 18 / 13, color: Color(0xFFD8D0D4)),
              ),
              Text(
                speaker ?? (n.source.name.isEmpty ? track.album : n.source.name),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14, height: 18 / 14, fontWeight: FontWeight.w600),
              ),
            ]),
          ),
        ),
        const CastButton(),
        IconButton(
          onPressed: () => showTrackMenu(context, track, inPlayer: true),
          tooltip: 'More options',
          icon: const Icon(Icons.more_vert_rounded),
        ),
      ]),
    );

    final footer = Semantics(
      button: true,
      label: next == null ? 'Queue' : 'Up next, ${next.track.title}. Opens the queue',
      excludeSemantics: true,
      child: InkWell(
        onTap: () => context.push('/playing/queue'),
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
          child: Column(mainAxisSize: MainAxisSize.min, spacing: 10, children: [
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(color: Colors.white30, borderRadius: BorderRadius.circular(2)),
            ),
            Text.rich(
              TextSpan(children: [
                TextSpan(
                  text: next == null ? 'Queue' : 'Up next   ',
                  style: const TextStyle(color: Color(0xFFB9B1B6), fontWeight: FontWeight.w400),
                ),
                if (next != null) TextSpan(text: next.track.title),
              ]),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
            ),
          ]),
        ),
      ),
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: barStyle,
      child: DragToClose(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: TintedPage(
            albumId: track.albumId,
            image: track.image,
            end: playerEnd,
            reach: .88,
            child: HeartStage(
              song: entry.id,
              child: SafeArea(
                child: LayoutBuilder(builder: (context, c) {
                  if (c.maxWidth > c.maxHeight) {
                    return Row(children: [
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: AspectRatio(aspectRatio: 1, child: cover),
                      ),
                      Expanded(child: SingleChildScrollView(child: Column(children: [header, details, footer]))),
                    ]);
                  }
                  // The cover gives way first when large text needs the room.
                  return CustomScrollView(
                    physics: const ClampingScrollPhysics(),
                    slivers: [
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: Column(children: [
                          header,
                          Expanded(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 200),
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(24, 14, 24, 14),
                                child: _SquareCover(cover),
                              ),
                            ),
                          ),
                          details,
                          const SizedBox(height: 8),
                          footer,
                        ]),
                      ),
                    ],
                  );
                }),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Says where the music comes from, without repeating the name below it.
String playingFrom(String kind, String name) {
  final k = kind.toLowerCase();
  if (k.isEmpty) return 'Now playing';
  return k == name.toLowerCase() ? 'Playing from' : 'Playing from $k';
}

/// SliverFillRemaining measures its child first, which a plain AspectRatio does
/// not survive, so the smallest height is stated and the rest is filled.
class _SquareCover extends StatelessWidget {
  const _SquareCover(this.child);
  final Widget child;
  @override
  Widget build(BuildContext context) => Center(child: AspectRatio(aspectRatio: 1, child: child));
}

class _Tappable extends StatelessWidget {
  const _Tappable({required this.onTap, required this.hint, required this.at, required this.child});
  final VoidCallback? onTap;
  final String hint;

  /// The two lines stand close together; the room for the finger is around them.
  final Alignment at;
  final Widget child;
  @override
  Widget build(BuildContext context) => Semantics(
        button: onTap != null,
        hint: hint,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            alignment: at,
            padding: const EdgeInsets.fromLTRB(24, 1, 8, 1),
            child: child,
          ),
        ),
      );
}

/// What is being streamed, and over which network.
class _Streaming extends ConsumerWidget {
  const _Streaming(this.track);
  final Track track;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider), mobile = ref.watch(networkProvider);
    final offered = ref.watch(qualitiesProvider).value;
    if (offered == null || offered.length == 1 && offered.first == Quality.original) return const SizedBox();
    final wanted = mobile ? s.mobile : s.wifi;
    final q = servedAs(track, offered.contains(wanted) ? wanted : offered.first);
    final text = '${q.label} · ${mobile ? 'mobile data' : 'Wi-Fi'}';
    return Semantics(
      button: true,
      label: '$text. Opens music quality',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => context.push('/settings/quality'),
        // The words stand level with the times; the room below is for the finger.
        child: Container(
          constraints: const BoxConstraints(minHeight: 40),
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Row(mainAxisSize: MainAxisSize.min, spacing: 6, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(mobile ? Icons.signal_cellular_alt_rounded : Icons.wifi_rounded, size: 16, color: const Color(0xFFD0D0D0)),
            Flexible(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, height: 16 / 13, color: Color(0xFFD0D0D0)),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _SleepPill extends ConsumerWidget {
  const _SleepPill();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(appProvider).player;
    // Rebuilt as the song moves, so the minutes left stay right.
    ref.watch(positionProvider.select((v) => (v.value?.inSeconds ?? 0) ~/ 15));
    return ListenableBuilder(
      listenable: Listenable.merge([p.sleepAt, p.atEndOfSong]),
      builder: (_, _) {
        final at = p.sleepAt.value;
        final left = at == null ? 0 : (at.difference(DateTime.now()).inSeconds / 60).ceil();
        return Pill(
          at != null ? '$left min left' : p.atEndOfSong.value ? 'End of song' : 'Sleep timer',
          round: true,
          on: at != null || p.atEndOfSong.value,
          icon: Icons.bedtime_outlined,
          onTap: () => showSleepTimer(context),
        );
      },
    );
  }
}
