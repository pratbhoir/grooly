import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../nav.dart';
import '../widgets/common.dart';
import '../widgets/cover.dart';
import '../widgets/page.dart';

const _days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
const _months = [
  'January', 'February', 'March', 'April', 'May', 'June', //
  'July', 'August', 'September', 'October', 'November', 'December',
];

final _listeningProvider = FutureProvider.autoDispose.family<Listening, String>((ref, period) {
  ref.watch(libraryProvider);
  ref.watch(reachableProvider);
  return ref.watch(appProvider).api.listening(period);
});

/// How long, how much and what the listener played.
class ListeningScreen extends ConsumerStatefulWidget {
  const ListeningScreen({super.key});
  @override
  ConsumerState<ListeningScreen> createState() => _ListeningScreenState();
}

class _ListeningScreenState extends ConsumerState<ListeningScreen> {
  var _period = 'week', _what = 0;
  int? _bar;
  Listening? _last;

  @override
  Widget build(BuildContext context) {
    final got = ref.watch(_listeningProvider(_period));
    // The numbers before stay until the new ones are here, so the page does not jump.
    final l = _last = got.value ?? _last;
    final cover = l?.topSongs.firstOrNull?.cover ?? '';
    return ScrollingPage(
      title: 'Your listening',
      tint: cover.isEmpty ? null : (cover, cover),
      slivers: [
        SliverToBoxAdapter(
          child: PillStrip([
            for (final (p, name) in const [('week', 'Week'), ('month', 'Month'), ('year', 'Year'), ('all', 'All time')])
              Pill(name, on: _period == p, onTap: () => setState(() {
                    _period = p;
                    _bar = null;
                  })),
          ]),
        ),
        if (l == null)
          SliverToBoxAdapter(
            child: Loaded(got, onRetry: () => ref.invalidate(_listeningProvider(_period)), data: (_) => const SizedBox()),
          )
        else
          ..._body(l),
        const SliverToBoxAdapter(child: SizedBox(height: 28)),
      ],
    );
  }

  String _compare(Listening l) {
    if (!l.compare || _period == 'all') return plural(l.plays, 'play');
    final before = switch (_period) { 'week' => 'the week before', 'month' => 'the 30 days before', _ => 'the year before' };
    final d = l.time - l.before;
    if (d.inMinutes == 0) return 'About the same as $before';
    return '${length(d.inSeconds.abs())} ${d.isNegative ? 'less' : 'more'} than $before';
  }

  List<Widget> _body(Listening l) {
    final list = [l.topArtists, l.topAlbums, l.topSongs][_what];
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(gutter, 16, gutter, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Semantics(
              label: 'Time listened: ${length(l.time.inSeconds)}',
              excludeSemantics: true,
              child: FittedBox(
                child: Text(length(l.time.inSeconds),
                    style: const TextStyle(fontSize: 46, height: 1.15, fontWeight: FontWeight.w800, letterSpacing: -.8)),
              ),
            ),
            const SizedBox(height: 4),
            Text(_compare(l), style: const TextStyle(fontSize: 15, color: Color(0xFFDDDDDD))),
          ]),
        ),
      ),
      if (l.plays == 0)
        const SliverToBoxAdapter(
          child: Message(
            icon: Icons.bar_chart_rounded,
            title: 'Nothing played in this time',
            text: 'A song counts after half of it, or 4 minutes. Only you can see this page.',
          ),
        )
      else ...[
        SliverToBoxAdapter(child: _Bars(l, chosen: _bar, onTap: (i) => setState(() => _bar = _bar == i ? null : i))),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(gutter, 20, gutter, 8),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: [
              _Number(l.plays, l.plays == 1 ? 'play' : 'plays'),
              _Number(l.songs, l.songs == 1 ? 'song' : 'different songs'),
              _Number(l.fresh, l.fresh == 1 ? 'first listen' : 'first listens'),
            ]),
          ),
        ),
        SliverToBoxAdapter(
          child: PillStrip([
            for (final (i, name) in const ['Artists', 'Albums', 'Songs'].indexed)
              Pill(name, on: _what == i, onTap: () => setState(() => _what = i)),
          ]),
        ),
        SliverList.builder(
          itemCount: list.length,
          itemBuilder: (context, i) => _TopRow(list[i], place: i + 1, compare: l.compare, round: _what == 0, onTap: () {
            _what == 0 ? openArtist(context, list[i].id) : openAlbum(context, _what == 1 ? list[i].id : list[i].cover);
          }),
        ),
      ],
    ];
  }
}

class _Number extends StatelessWidget {
  const _Number(this.n, this.what);
  final int n;
  final String what;
  @override
  Widget build(BuildContext context) => Expanded(
        child: MergeSemantics(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('$n', style: const TextStyle(fontSize: 26, height: 1.25, fontWeight: FontWeight.w800)),
            Text(what, style: Type.second.copyWith(color: const Color(0xFFC4C4C4))),
          ]),
        ),
      );
}

/// Listening time by day, month or year. A tap on a bar tells its time.
class _Bars extends StatelessWidget {
  const _Bars(this.l, {required this.chosen, required this.onTap});
  final Listening l;
  final int? chosen;
  final ValueChanged<int> onTap;

  String _whole(DateTime d) => switch (l.unit) {
        'year' => '${d.year}',
        'month' => '${_months[d.month - 1]} ${d.year}',
        _ => '${_days[d.weekday - 1]} ${d.day} ${_months[d.month - 1]}',
      };

  String _short(DateTime d, int i) => switch (l.unit) {
        'year' => '${d.year}',
        'month' => _months[d.month - 1].substring(0, l.parts.length > 8 ? 1 : 3),
        _ => l.parts.length > 7 ? (i % 5 == 4 ? '${d.day}' : '') : _days[d.weekday - 1].substring(0, 3),
      };

  @override
  Widget build(BuildContext context) {
    var best = 0;
    for (final (i, p) in l.parts.indexed) {
      if (p.time > l.parts[best].time) best = i;
    }
    final most = l.parts[best].time.inSeconds.clamp(1, 1 << 40);
    final at = chosen != null && chosen! < l.parts.length ? chosen! : best;
    final said = l.parts[at];
    return Padding(
      padding: const EdgeInsets.fromLTRB(gutter, 20, gutter, 0),
      child: Semantics(
        label: 'Listening time. ${[for (final p in l.parts) if (p.time > Duration.zero) '${_whole(p.at)}, ${length(p.time.inSeconds)}'].join('. ')}',
        excludeSemantics: true,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${_whole(said.at)}, ${length(said.time.inSeconds)}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
          const SizedBox(height: 10),
          SizedBox(
            height: 130,
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              for (final (i, p) in l.parts.indexed)
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onTap(i),
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: FractionallySizedBox(
                        widthFactor: l.parts.length > 12 ? .7 : .62,
                        child: AnimatedContainer(
                          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 260),
                          curve: Curves.easeOut,
                          height: p.time == Duration.zero ? 2 : (130 * p.time.inSeconds / most).clamp(4, 130),
                          decoration: BoxDecoration(
                            color: i == at ? Shade.text : const Color(0x57FFFFFF),
                            borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ]),
          ),
          const SizedBox(height: 6),
          Row(children: [
            for (final (i, p) in l.parts.indexed)
              Expanded(
                child: Text(_short(p.at, i),
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.visible,
                    textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.2),
                    style: const TextStyle(fontSize: 12, color: Color(0xFFD0D0D0))),
              ),
          ]),
        ]),
      ),
    );
  }
}

class _TopRow extends StatelessWidget {
  const _TopRow(this.t, {required this.place, required this.compare, required this.round, required this.onTap});
  final MostPlayed t;
  final int place;
  final bool compare, round;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final up = t.was == 0 ? 0 : t.was - place;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(gutter, 8, gutter, 8),
        child: Row(children: [
          SizedBox(
            width: 28,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text('$place', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            ),
          ),
          SizedBox(
            width: compare ? 24 : 0,
            child: !compare || t.was == 0
                ? null
                : Icon(
                    up > 0 ? Icons.arrow_drop_up_rounded : up < 0 ? Icons.arrow_drop_down_rounded : Icons.remove_rounded,
                    size: up == 0 ? 14 : 24,
                    color: Shade.soft,
                    semanticLabel: up > 0 ? 'up $up' : up < 0 ? 'down ${-up}' : 'no change',
                  ),
          ),
          const SizedBox(width: 8),
          if (round)
            ArtistPhoto(image: t.cover, name: t.name, size: 52)
          else
            Cover(image: t.cover, albumId: t.cover, size: 52),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
              Text(t.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.title),
              Text([if (t.by.isNotEmpty) t.by, plural(t.plays, 'play')].join(' • '),
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.second),
            ]),
          ),
          const SizedBox(width: 10),
          Text(length(t.time.inSeconds), style: Type.second),
        ]),
      ),
    );
  }
}
