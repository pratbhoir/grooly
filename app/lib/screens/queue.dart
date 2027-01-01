import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../player/player.dart';
import '../widgets/common.dart';
import '../widgets/controls.dart';
import '../widgets/download.dart';
import '../widgets/playlists.dart';
import '../widgets/cover.dart';
import '../widgets/rows.dart';
import 'playing.dart';

class QueueScreen extends ConsumerWidget {
  const QueueScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = ref.watch(nowProvider);
    final player = ref.watch(appProvider).player;
    final playing = ref.watch(playingProvider);
    final track = n.track;
    if (track == null) return const Scaffold();
    final next = n.upNext;
    ref.watch(downloadsProvider);
    ref.watch(aheadProvider);
    ref.watch(shelfProvider);
    // How many of the next songs play without a network, up to the first that does not.
    final ready = next.takeWhile((e) => ref.read(appProvider).here(e.track)).length;

    return Scaffold(
      body: TintedPage(
        albumId: track.albumId,
        image: track.image,
        end: playerEnd,
        reach: .6,
        child: SafeArea(
          bottom: false,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(gutter, 6, 4, 10),
              child: Row(children: [
                Cover(image: track.image, albumId: track.albumId, size: 46),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                    Text(track.artistLine,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Type.second.copyWith(color: const Color(0xFFD0C8CC))),
                  ]),
                ),
                IconButton(
                  onPressed: playing ? player.pause : player.play,
                  tooltip: playing ? 'Pause' : 'Play',
                  icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 30),
                ),
                IconButton(
                  onPressed: () => context.pop(),
                  tooltip: 'Close queue',
                  icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
                ),
              ]),
            ),
            Expanded(
              child: Material(
                color: const Color(0xFF17131A),
                borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
                clipBehavior: Clip.antiAlias,
                child: CustomScrollView(slivers: [
                  SliverToBoxAdapter(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(gutter, 18, gutter, 2),
                        child: Semantics(header: true, child: const Text('Up next', style: Type.section)),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: gutter),
                        child: Text(
                          [
                            if (n.source.name.isNotEmpty) 'From ${n.source.name}',
                            next.isEmpty ? 'nothing left to play' : '${plural(next.length, 'song')} left',
                          ].join(', '),
                          style: Type.second.copyWith(color: const Color(0xFFB5ABB0)),
                        ),
                      ),
                      if (ready > 0)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(gutter, 3, gutter, 0),
                          child: Row(spacing: 6, children: [
                            const Icon(Icons.offline_pin_outlined, size: 16, color: Color(0xFFB5ABB0)),
                            Expanded(
                              child: Text(
                                ready == next.length
                                    ? 'All of them play without a network'
                                    : ready == 1
                                        ? 'The next song plays without a network'
                                        : 'The next $ready play without a network',
                                style: Type.second.copyWith(color: const Color(0xFFB5ABB0)),
                              ),
                            ),
                          ]),
                        ),
                      const SizedBox(height: 8),
                      PillStrip([
                        Pill('Shuffle', icon: Icons.shuffle_rounded, on: n.shuffled, onTap: player.toggleShuffle),
                        Pill(
                          switch (n.repeat) {
                            Repeat.off => 'Repeat',
                            Repeat.all => 'Repeat all',
                            Repeat.one => 'Repeat song',
                          },
                          icon: n.repeat == Repeat.one ? Icons.repeat_one_rounded : Icons.repeat_rounded,
                          on: n.repeat != Repeat.off,
                          onTap: player.cycleRepeat,
                        ),
                        // Playlists live on the server, which has no use for files only this phone has.
                        if (n.queue.any((e) => !e.track.onPhone)) Pill(
                          'Save as playlist',
                          icon: Icons.playlist_add_rounded,
                          onTap: () => showAddToPlaylist(
                            context,
                            SaveWhat(
                              'queue:',
                              n.queue.any((e) => e.track.onPhone) ? 'Songs in the queue that are on your server' : 'Songs in the queue',
                              load: () async => [for (final e in n.queue) if (!e.track.onPhone) e.track],
                            ),
                          ),
                        ),
                        Pill('Sleep timer', icon: Icons.bedtime_outlined, onTap: () => showSleepTimer(context)),
                      ]),
                      const SizedBox(height: 6),
                    ]),
                  ),
                  SliverReorderableList(
                    itemCount: next.length,
                    onReorderItem: (from, to) => player.move(n.index + 1 + from, n.index + 1 + to),
                    proxyDecorator: (child, _, _) => Material(color: Shade.raised, child: child),
                    itemBuilder: (context, i) {
                      final e = next[i];
                      return Dismissible(
                        key: ValueKey(e.id),
                        background: Container(
                          color: Shade.raised,
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: const Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                            Icon(Icons.playlist_remove_rounded),
                            Icon(Icons.playlist_remove_rounded),
                          ]),
                        ),
                        onDismissed: (_) => player.removeEntry(e.id),
                        child: TrackRow(
                          e.track,
                          onTap: () => player.jumpTo(e.id),
                          trailing: ReorderableDragStartListener(
                            index: i,
                            child: Semantics(
                              label: 'Drag to move ${e.track.title}',
                              child: const SizedBox.square(
                                dimension: 48,
                                child: Icon(Icons.drag_handle_rounded, size: 23, color: Shade.soft),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                  SliverPadding(padding: EdgeInsets.only(bottom: 24 + MediaQuery.paddingOf(context).bottom)),
                ]),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
