import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/theme.dart';
import 'cast.dart';
import 'common.dart';
import 'cover.dart';

/// The song that is playing, above the tabs. Tap or drag up to open it.
class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.watch(appProvider).player;
    final entry = ref.watch(nowProvider.select((n) => n.entry));
    final more = ref.watch(nowProvider.select((n) => n.upNext.isNotEmpty));
    final playing = ref.watch(playingProvider);
    final problem = ref.watch(problemProvider);
    final speaker = ref.watch(castProvider.select((c) => c.on ? c.speaker!.name : null));
    if (entry == null) return const SizedBox.shrink();
    final track = entry.track;

    void open() => context.push('/playing');
    return GestureDetector(
      onVerticalDragEnd: (d) {
        if ((d.primaryVelocity ?? 0) < -150) open();
      },
      child: Material(
        color: Shade.bar,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Expanded(
              child: Semantics(
                button: true,
                hint: 'Opens the player',
                child: InkWell(
                  onTap: open,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 9, 8, 9),
                    child: Row(children: [
                      Cover(image: track.image, albumId: track.albumId, title: track.album, size: 46),
                      const SizedBox(width: 14),
                      Expanded(
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 220),
                          transitionBuilder: fading,
                          layoutBuilder: (child, old) =>
                              Stack(alignment: Alignment.centerLeft, children: [...old, ?child]),
                          child: Column(
                            key: ValueKey((entry.id, problem, speaker)),
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.title),
                              Text(problem ?? (speaker == null ? track.artistLine : 'Playing on $speaker'),
                                  maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.second),
                            ],
                          ),
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
            const CastButton(),
            IconButton(
              onPressed: playing ? player.pause : player.play,
              tooltip: playing ? 'Pause' : 'Play',
              icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 30),
            ),
            if (MediaQuery.sizeOf(context).width >= 360) IconButton(
              onPressed: more ? player.skipToNext : null,
              tooltip: 'Next song',
              icon: const Icon(Icons.skip_next_rounded, size: 28),
            ),
            const SizedBox(width: 4),
          ]),
          const _Progress(),
        ]),
      ),
    );
  }
}

/// Alone in its own widget, because it repaints several times a second.
class _Progress extends ConsumerWidget {
  const _Progress();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final total = ref.watch(nowProvider.select((n) => n.track?.seconds ?? 0)) * 1000;
    final at = ref.watch(positionProvider).value?.inMilliseconds ?? 0;
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: LinearProgressIndicator(
          value: total == 0 ? 0 : (at / total).clamp(0, 1).toDouble(),
          minHeight: 2,
          backgroundColor: const Color(0xFF3A3A3A),
          // ignore: deprecated_member_use
          year2023: true,
        ),
      ),
    );
  }
}
