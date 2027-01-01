import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/models.dart';
import '../core/settings.dart';
import '../core/theme.dart';
import '../downloads/shelf.dart';
import '../player/player.dart';
import '../widgets/common.dart';
import '../widgets/page.dart';
import '../widgets/rows.dart';
import '../widgets/shelf.dart';

/// Settings > Automatic downloads.
class AutomaticScreen extends ConsumerWidget {
  const AutomaticScreen({super.key});

  static const _title = TextStyle(fontSize: 16, height: 22 / 16, fontWeight: FontWeight.w500);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final app = ref.watch(appProvider), s = ref.watch(settingsProvider), shelf = ref.watch(shelfProvider);
    void change(Settings Function(Settings) f) => app.settings.change(f);

    Future<void> turn(bool on) async {
      final songs = app.shelf.value.songs.length, used = app.shelf.value.used;
      if (!on && songs > 0) {
        final yes = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Turn off automatic downloads?'),
            content: Text('${plural(songs, 'song')} (${bytes(used)}) kept this way will be removed from this phone. Your own downloads stay.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
              TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Turn off')),
            ],
          ),
        );
        if (!(yes ?? false)) return;
      }
      change((x) => x.copyWith(auto: on, autoAsked: true));
    }

    Widget source(ShelfKind kind, String about, bool on, Settings Function(Settings, bool) f) => SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: gutter, vertical: 5),
          secondary: ExcludeSemantics(child: IconTheme.merge(data: const IconThemeData(color: Shade.text), child: ShelfArt(kind, shelf.lists))),
          title: Text(shelfTitle(kind), style: _title),
          subtitle: Text(about, style: Type.second),
          value: on,
          onChanged: (v) => change((x) => f(x, v)),
        );
    int count(ShelfKind k) => Shelf.count(k, s.autoGb);

    return ScrollingPage(title: 'Automatic downloads', slivers: [
      SliverList.list(children: [
        SwitchListTile(
          title: const Text('Keep music ready', style: _title),
          subtitle: const Text('Downloads music you are likely to want, once a day on Wi-Fi, so it plays without a network', style: Type.second),
          value: s.auto,
          onChanged: turn,
        ),
        if (!s.auto)
          Container(
            margin: const EdgeInsets.fromLTRB(gutter, 10, gutter, 10),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: Shade.bar, borderRadius: BorderRadius.circular(14)),
            child: Text('Off. Nothing is downloaded by itself. Your own downloads are not touched.',
                style: Type.second.copyWith(color: const Color(0xFFC4C4C4))),
          )
        else ...[
          if (shelf.step == ShelfStep.space) ShelfPaused(shelf.free) else _Room(shelf, s),
          const SectionTitle('What to keep'),
          source(ShelfKind.top, 'Your top ${count(ShelfKind.top)} songs', s.autoTop, (x, v) => x.copyWith(autoTop: v)),
          source(ShelfKind.liked, 'The newest ${count(ShelfKind.liked)}', s.autoLiked, (x, v) => x.copyWith(autoLiked: v)),
          source(ShelfKind.mix, count(ShelfKind.mix) == 50 ? 'All songs of 3 mixes' : 'The first ${count(ShelfKind.mix)} songs of 3 mixes', s.autoMixes,
              (x, v) => x.copyWith(autoMixes: v)),
          const SectionTitle('Storage'),
          Padding(
            padding: const EdgeInsets.fromLTRB(gutter, 4, gutter, 0),
            child: IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [
                for (final gb in Shelf.sizes) _Size(gb, on: s.autoGb == gb, onTap: () => change((x) => x.copyWith(autoGb: gb))),
              ]),
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(gutter, 12, gutter, 8),
            child: Text('Always leaves at least 2 GB free on your phone. Not counted in the limit for your own downloads.', style: Type.second),
          ),
          if (shelf.never.isNotEmpty)
            ListTile(
              title: const Text('Songs you don\'t keep', style: _title),
              subtitle: Text(plural(shelf.never.length, 'song'), style: Type.second),
              trailing: TextButton(onPressed: app.shelf.allowAll, child: const Text('Allow again')),
            ),
        ],
        const SizedBox(height: 24),
      ]),
    ]);
  }
}

class _Room extends StatelessWidget {
  const _Room(this.s, this.set);
  final ShelfState s;
  final Settings set;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.fromLTRB(gutter, 10, gutter, 4),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: Shade.bar, borderRadius: BorderRadius.circular(14)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
            Expanded(child: Text('${plural(s.songs.length, 'song')} ready', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
            const SizedBox(width: 8),
            Text('${s.used < 1 << 30 ? bytes(s.used) : (s.used / (1 << 30)).toStringAsFixed(1)} of ${set.autoGb} GB', style: Type.second),
          ]),
          const SizedBox(height: 12),
          LinearProgressIndicator(
            value: (s.used / (set.autoGb << 30)).clamp(0.0, 1.0),
            minHeight: 6,
            borderRadius: BorderRadius.circular(6),
            semanticsLabel: 'Storage used',
            // ignore: deprecated_member_use
            year2023: true,
          ),
          const SizedBox(height: 10),
          Text('${shelfNote(context, s, set)}.', style: Type.second),
        ]),
      );
}

class _Size extends StatelessWidget {
  const _Size(this.gb, {required this.on, required this.onTap});
  final int gb;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Expanded(
        child: Semantics(
          button: true,
          selected: on,
          child: Material(
            color: on ? Shade.text : const Color(0xFF262626),
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 64),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, spacing: 2, children: [
                    Text('$gb GB', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: on ? Shade.onWhite : Shade.text)),
                    Text('Up to ${Shelf.songsIn(gb)} songs',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 13, color: on ? const Color(0xFF444444) : const Color(0xFFB4B4B4))),
                  ]),
                ),
              ),
            ),
          ),
        ),
      );
}

/// The songs of one kind that are kept, opened from the Downloads page.
class KeptScreen extends ConsumerWidget {
  const KeptScreen(this.kind, {super.key});
  final ShelfKind kind;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final app = ref.watch(appProvider), s = ref.watch(shelfProvider);
    ref.watch(downloadsProvider);
    final lists = [for (final l in s.lists) if (l.kind == kind) l];
    final all = onShelf(app, lists), title = shelfTitle(kind);
    final source = PlaySource('kept:${kind.name}', 'Downloads', title);
    return ScrollingPage(title: title, slivers: [
      if (all.isEmpty)
        const SliverToBoxAdapter(
          child: Message(
            icon: Icons.offline_pin_outlined,
            title: 'No songs here now',
            text: 'Songs come back the next time automatic downloads are renewed.',
          ),
        )
      else ...[
        SliverToBoxAdapter(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(gutter, 4, gutter, 0),
              child: Text('${plural(all.length, 'song')} on this phone, kept automatically', style: Type.second),
            ),
            ActionBar(tracks: all, source: source),
          ]),
        ),
        for (final l in lists) ...[
          if (kind == ShelfKind.mix) SliverToBoxAdapter(child: SectionTitle(l.name, top: 12)),
          if (onShelf(app, [l]) case final songs)
            SliverList.builder(
              itemCount: songs.length,
              itemBuilder: (_, i) => TrackRow(songs[i], onTap: () => playFrom(ref, songs, songs[i], source)),
            ),
        ],
      ],
      const SliverPadding(padding: EdgeInsets.only(bottom: 24)),
    ]);
  }
}
