import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/answers.dart';
import '../core/app.dart';
import '../core/models.dart';
import '../core/settings.dart';
import '../core/theme.dart';
import '../downloads/shelf.dart';
import '../nav.dart';
import 'common.dart';
import 'playlists.dart';
import 'rows.dart';

/// Songs of these lists that play without a network, each once.
List<Track> onShelf(App app, Iterable<ShelfList> lists) {
  final seen = <String>{};
  return [
    for (final l in lists)
      for (final t in l.tracks)
        if (seen.add(t.id) && (app.shelf.has(t.id) || app.downloads.value.has(t.id))) t,
  ];
}

/// Why this song is kept, or null when it is not.
String? keptBecause(ShelfState s, String id) {
  if (!s.has(id)) return null;
  final l = s.listOf(id);
  return switch (l?.kind) {
    null => 'Kept automatically',
    ShelfKind.top => 'Kept: one of your most played',
    ShelfKind.liked => 'Kept: one of your favourites',
    ShelfKind.mix => 'Kept: in ${l!.name}',
  };
}

String _day(BuildContext context, DateTime at) {
  final now = Shelf.clock(), time = TimeOfDay.fromDateTime(at).format(context);
  final days = DateTime.utc(now.year, now.month, now.day).difference(DateTime.utc(at.year, at.month, at.day)).inDays;
  return switch (days) { 0 => 'today at $time', 1 => 'yesterday at $time', _ => '$days days ago' };
}

/// What automatic downloads are doing, in one or two sentences.
String shelfNote(BuildContext context, ShelfState s, Settings set) {
  if (!set.autoTop && !set.autoLiked && !set.autoMixes) return 'Choose at least one kind of music to keep';
  final renewed = s.renewed == null ? '' : 'Renewed ${_day(context, s.renewed!)}. ';
  final more = s.missing == 0 ? '' : '${plural(s.missing, 'song')} still to come. ';
  return switch (s.step) {
    ShelfStep.off => 'Turned off',
    ShelfStep.space => 'Paused: your phone is low on space',
    ShelfStep.waiting => 'Starts in a moment',
    ShelfStep.working => s.missing == 0 ? 'Looking for your music' : 'Getting ${plural(s.missing, 'more song')}. You can keep listening',
    ShelfStep.wifi => '$renewed${more}Waiting for Wi-Fi',
    ShelfStep.battery => '$renewed${more}Waits until the battery is above ${Shelf.charge}% or charging',
    ShelfStep.away => '$renewed${more}Waiting for your server',
    ShelfStep.ready when s.tight => '${renewed}Less is kept because your phone is low on space',
    ShelfStep.ready when s.lists.every((l) => l.tracks.isEmpty) =>
      'Nothing to keep yet. Play songs or give them a heart, and they come here from tomorrow',
    ShelfStep.ready => '${renewed}The next time is tomorrow on Wi-Fi',
  };
}

/// Said when there is no room at all.
class ShelfPaused extends StatelessWidget {
  const ShelfPaused(this.free, {super.key});
  final int? free;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.fromLTRB(gutter, 6, gutter, 6),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: Shade.bar, borderRadius: BorderRadius.circular(14)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 14, children: [
          const Icon(Icons.sd_card_alert_outlined, size: 26, color: Color(0xFFFFB74D)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
              const Text('Paused: your phone is low on space', style: TextStyle(fontSize: 16, height: 21 / 16, fontWeight: FontWeight.w600)),
              Text(
                '${free == null ? '' : '${bytes(free!)} is free. '}Automatic downloads start again when more than 2 GB is free.',
                style: Type.second.copyWith(color: const Color(0xFFC4C4C4)),
              ),
            ]),
          ),
        ]),
      );
}

/// A symbol where a list has no cover of its own.
class ShelfArt extends StatelessWidget {
  const ShelfArt(this.kind, this.lists, {super.key});
  final ShelfKind kind;
  final List<ShelfList> lists;

  @override
  Widget build(BuildContext context) {
    final albums = {for (final l in lists) if (l.kind == ShelfKind.mix) for (final t in l.tracks) t.albumId}.take(4).toList();
    if (kind == ShelfKind.liked) return const HeartArt();
    if (kind == ShelfKind.mix && albums.isNotEmpty) return PlaylistArt(albums);
    return Container(
      width: 54,
      height: 54,
      decoration: BoxDecoration(color: Shade.raised, borderRadius: BorderRadius.circular(4)),
      child: Icon(kind == ShelfKind.mix ? Icons.auto_awesome_rounded : Icons.trending_up_rounded, size: 26, color: const Color(0xFFD8D8D8)),
    );
  }
}

String shelfTitle(ShelfKind k) =>
    switch (k) { ShelfKind.top => 'Most played', ShelfKind.liked => 'Favourites', ShelfKind.mix => 'Mixes made for you' };

/// On the Downloads page: the songs kept by themselves, or the offer to do so.
class ShelfSection extends ConsumerWidget {
  const ShelfSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final app = ref.watch(appProvider), s = ref.watch(shelfProvider), set = ref.watch(settingsProvider);
    final session = ref.watch(sessionProvider);
    ref.watch(downloadsProvider);
    if (!set.auto) return set.autoAsked || session == null ? const SizedBox.shrink() : const _Offer();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SectionTitle('Kept automatically', top: 12, action: 'Manage', onAction: () => context.push('/settings/automatic')),
      if (s.step == ShelfStep.space)
        ShelfPaused(s.free)
      else
        Padding(
          padding: const EdgeInsets.fromLTRB(gutter, 0, gutter, 6),
          child: Text(
            [if (s.songs.isNotEmpty) '${plural(s.songs.length, 'song')}, ${bytes(s.used)}', shelfNote(context, s, set)].join('. '),
            style: Type.second,
          ),
        ),
      for (final kind in ShelfKind.values)
        if ([for (final l in s.lists) if (l.kind == kind) l] case final lists when onShelf(app, lists).isNotEmpty)
          ItemRow(
            art: ShelfArt(kind, lists),
            title: shelfTitle(kind),
            subtitle: '${plural(onShelf(app, lists).length, 'song')}${kind != ShelfKind.mix ? '' : lists.length == 1 ? ' in 1 mix' : ' in ${lists.length} mixes'}',
            onTap: () => openPage(context, 'kept/${kind.name}'),
            trailing: const Padding(padding: EdgeInsets.all(12), child: Icon(Icons.chevron_right_rounded, color: Shade.soft)),
          ),
    ]);
  }
}

class _Offer extends ConsumerWidget {
  const _Offer();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final change = ref.read(appProvider).settings.change;
    // The covers of the first mix on the home page, when there is one.
    final home = ref.watch(homeProvider).value ?? const <HomeRow>[];
    final covers = home
            .expand((r) => r.items)
            .whereType<Playlist>()
            .where((p) => p.id.startsWith('${autoMark}mix') && p.images.length > 3)
            .firstOrNull
            ?.images ??
        const <String>[];
    return Container(
      margin: const EdgeInsets.fromLTRB(gutter, 14, gutter, 4),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
      decoration: BoxDecoration(color: const Color(0xFF1F1A26), borderRadius: BorderRadius.circular(16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 10, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 14, children: [
          if (covers.isNotEmpty) ExcludeSemantics(child: PlaylistArt(covers, size: 56, radius: 8)) else Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(color: const Color(0xFF3A2D4C), borderRadius: BorderRadius.circular(12)),
            child: const Icon(Icons.offline_pin_outlined, size: 26),
          ),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
              Semantics(
                header: true,
                child: const Text('Always have music with you', style: TextStyle(fontSize: 17, height: 22 / 17, fontWeight: FontWeight.w700)),
              ),
              Text(
                'Grooly can keep your most played songs, favourites and mixes on this phone. Wi-Fi only, up to 1 GB.',
                style: Type.second.copyWith(color: const Color(0xFFCBC3D1)),
              ),
            ]),
          ),
        ]),
        Wrap(spacing: 6, children: [
          FilledButton(
            onPressed: () => change((x) => x.copyWith(auto: true, autoAsked: true)),
            child: const Text('Turn on'),
          ),
          TextButton(
            onPressed: () {
              change((x) => x.copyWith(autoAsked: true));
              say(context, 'You can turn it on later in Settings');
            },
            child: const Text('Not now'),
          ),
        ]),
      ]),
    );
  }
}
