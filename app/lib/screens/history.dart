import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../player/history.dart';
import '../player/player.dart';
import '../widgets/common.dart';
import '../widgets/page.dart';
import '../widgets/rows.dart';

/// Songs the server saw on any device. It has nothing to show before the first play.
final _serverProvider = FutureProvider.autoDispose<List<Track>>((ref) async {
  ref.watch(libraryProvider);
  ref.watch(reachableProvider);
  try {
    return (await ref.watch(appProvider).api.playlist(recentList)).tracks;
  } on Exception {
    return const [];
  }
});

class HistoryScreen extends ConsumerWidget {
  const HistoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final app = ref.watch(appProvider);
    final all = ref.watch(historyProvider);
    final keep = ref.watch(settingsProvider.select((s) => s.history));
    final here = {for (final h in all) h.track.id};
    final seen = <String>{};
    final server = [
      for (final t in ref.watch(_serverProvider).value ?? const <Track>[])
        if (!here.contains(t.id) && seen.add(t.id)) t,
    ];
    final tracks = [for (final h in all) h.track];
    const source = PlaySource('', 'History', 'History');
    final now = DateTime.now();

    return ScrollingPage(
      title: 'History',
      actions: [
        PopupMenuButton<VoidCallback>(
          tooltip: 'History options',
          color: Shade.raised,
          icon: const Icon(Icons.more_vert_rounded),
          onSelected: (f) => f(),
          itemBuilder: (_) => [
            PopupMenuItem(
              value: () => app.settings.change((s) => s.copyWith(history: !keep)),
              child: Text(keep ? 'Pause history' : 'Resume history'),
            ),
            if (all.isNotEmpty) PopupMenuItem(value: () => _clear(context, app), child: const Text('Clear history')),
          ],
        ),
      ],
      slivers: [
        if (!keep)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(gutter, 4, gutter, 8),
              child: DecoratedBox(
                decoration: BoxDecoration(color: Shade.chip, borderRadius: BorderRadius.circular(12)),
                child: Padding(
                  padding: const EdgeInsets.only(left: 16, right: 6),
                  child: Row(children: [
                    const Expanded(child: Text('History is paused', style: TextStyle(height: 1.35))),
                    TextButton(
                      onPressed: () => app.settings.change((s) => s.copyWith(history: true)),
                      child: const Text('Resume'),
                    ),
                  ]),
                ),
              ),
            ),
          ),
        if (all.isEmpty && server.isEmpty)
          const SliverToBoxAdapter(
            child: Message(
              icon: Icons.history_rounded,
              title: 'Nothing played yet',
              text: 'Songs you play on this phone are listed here by day.',
            ),
          ),
        SliverList.builder(
          itemCount: all.length,
          itemBuilder: (context, i) {
            final h = all[i];
            final day = dayName(h.at, now);
            final time = TimeOfDay.fromDateTime(h.at).format(context);
            final row = TrackRow(
              h.track,
              subtitle: '${h.track.artistLine} • $time',
              onTap: () => playFrom(ref, tracks, h.track, source),
              removeText: 'Remove from history',
              onRemove: () {
                app.history.remove(h);
                say(context, 'Removed from history', action: 'Undo', onAction: () => app.history.set(all));
              },
            );
            if (i > 0 && dayName(all[i - 1].at, now) == day) return row;
            return Column(children: [SectionTitle(day, top: i == 0 ? 4 : 16), row]);
          },
        ),
        if (server.isNotEmpty) ...[
          SliverToBoxAdapter(child: SectionTitle('Earlier, or on other devices', top: all.isEmpty ? 4 : 20)),
          SliverList.builder(
            itemCount: server.length,
            itemBuilder: (_, i) => TrackRow(server[i], onTap: () => playFrom(ref, server, server[i], source)),
          ),
        ],
      ],
    );
  }

  Future<void> _clear(BuildContext context, App app) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear history?'),
        content: const Text('This clears the list on this phone. Plays your server has already counted stay there.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Clear')),
        ],
      ),
    );
    if (yes ?? false) app.history.set(const []);
  }
}
