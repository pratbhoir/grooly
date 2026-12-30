import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/quality.dart';
import '../core/settings.dart';
import '../core/theme.dart';
import '../widgets/common.dart';
import '../widgets/controls.dart';
import '../widgets/page.dart';

/// Settings that belong together, on one raised panel.
class _Panel extends StatelessWidget {
  const _Panel({required this.title, required this.about, required this.children});
  final String title, about;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(gutter, 6, gutter, 8),
        child: Material(
          color: Shade.bar,
          borderRadius: BorderRadius.circular(18),
          clipBehavior: Clip.antiAlias,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
                Semantics(
                  header: true,
                  child: Text(title, style: const TextStyle(fontSize: 18, height: 24 / 18, fontWeight: FontWeight.w600)),
                ),
                Text(about, style: Type.second),
              ]),
            ),
            for (final c in children) ...[const Divider(height: 1, thickness: 1, indent: 18, endIndent: 18, color: Color(0xFF303030)), c],
          ]),
        ),
      );
}

const _title = TextStyle(fontSize: 16, height: 22 / 16, fontWeight: FontWeight.w500);
const _sides = EdgeInsets.symmetric(horizontal: 18, vertical: 2);

/// Settings > Playback.
class PlaybackScreen extends ConsumerWidget {
  const PlaybackScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final app = ref.watch(appProvider), s = ref.watch(settingsProvider);
    void change(Settings Function(Settings) f) => app.settings.change(f);
    Widget toggle(String title, String about, bool value, Settings Function(Settings, bool) f) => SwitchListTile(
          contentPadding: _sides,
          title: Text(title, style: _title),
          subtitle: Text(about, style: Type.second),
          value: value,
          onChanged: (v) => change((x) => f(x, v)),
        );
    return ScrollingPage(title: 'Playback', slivers: [
      SliverList.list(children: [
        _Panel(
          title: 'Between songs',
          about: s.fade
              ? 'One song fades into the next. Songs of an album played in order still follow each other as they were made.'
              : 'Songs follow each other without a gap, so live albums and mixes stay whole.',
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
              child: Column(children: [
                _Choose(const ['No gaps', 'Fade'], s.fade ? 1 : 0, (i) => change((x) => x.copyWith(fade: i == 1))),
                if (s.fade)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Row(spacing: 6, children: [
                      Text('${s.fadeSeconds} s', style: _title),
                      Expanded(
                        child: Slider(
                          value: s.fadeSeconds.toDouble(),
                          min: 1,
                          max: 12,
                          divisions: 11,
                          label: '${s.fadeSeconds} s',
                          semanticFormatterCallback: (v) => 'Fade of ${v.round()} seconds',
                          onChanged: (v) => change((x) => x.copyWith(fadeSeconds: v.round())),
                        ),
                      ),
                      const Text('12 s', style: Type.second),
                    ]),
                  ),
              ]),
            ),
          ],
        ),
        _Panel(title: 'Sound', about: 'How songs sound on this phone', children: [
          toggle('Even volume', 'Quiet and loud recordings play at the same level', s.even, (x, v) => x.copyWith(even: v)),
          toggle('Skip silence', 'At the start and end of a song', s.skip, (x, v) => x.copyWith(skip: v)),
          const Padding(
            padding: EdgeInsets.fromLTRB(18, 12, 18, 14),
            child: Text('Both need your server to measure its songs. The owner switches that on in the web client, under This server.', style: Type.second),
          ),
        ]),
        _Panel(title: 'Queue', about: 'What happens when you shuffle or fall asleep', children: [
          toggle('Shuffle artists apart', 'No artist follows itself, when there are enough others', s.apart, (x, v) => x.copyWith(apart: v)),
          SleepClock(builder: (context, text) => ListTile(
                contentPadding: _sides,
                title: const Text('Sleep timer', style: _title),
                subtitle: Text(text ?? 'Off', style: Type.second),
                trailing: FilledButton(
                  onPressed: () => showSleepTimer(context),
                  style: FilledButton.styleFrom(
                    backgroundColor: Shade.raised,
                    foregroundColor: Shade.text,
                    minimumSize: const Size(64, 44),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: Text(text == null ? 'Set' : 'Change'),
                ),
              )),
        ]),
      ]),
    ]);
  }
}

/// Two or three choices side by side.
class _Choose extends StatelessWidget {
  const _Choose(this.items, this.chosen, this.pick);
  final List<String> items;
  final int chosen;
  final void Function(int) pick;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(color: Shade.raised, borderRadius: BorderRadius.circular(14)),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Row(children: [
            for (final (i, t) in items.indexed)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: i == chosen,
                  child: Material(
                    color: i == chosen ? Shade.text : Colors.transparent,
                    borderRadius: BorderRadius.circular(11),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => pick(i),
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 48),
                        alignment: Alignment.center,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        child: Text(
                          t,
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: i == chosen ? Shade.onWhite : Shade.text),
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

String _size(Quality q) => q == Quality.original ? 'as the file' : '${q.mbPerHour} MB/h';

/// Settings > Music quality.
class QualityScreen extends ConsumerWidget {
  const QualityScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final app = ref.watch(appProvider), s = ref.watch(settingsProvider);
    final offered = ref.watch(qualitiesProvider);
    void change(Settings Function(Settings) f) => app.settings.change(f);
    final list = offered.value;
    // With large text the size goes under the name, so words keep their width.
    final stacked = MediaQuery.textScalerOf(context).scale(1) > 1.4;
    Widget panel(String title, String about, Quality chosen, Settings Function(Settings, Quality) f) => _Panel(
          title: title,
          about: about,
          children: [
            // The owner may offer less than what was chosen here. The server then sends its best.
            for (final q in list!)
              Semantics(
                inMutuallyExclusiveGroup: true,
                checked: q == (list.contains(chosen) ? chosen : list.first),
                child: ListTile(
                  contentPadding: _sides,
                  minTileHeight: 52,
                  horizontalTitleGap: 14,
                  leading: Icon(
                    q == (list.contains(chosen) ? chosen : list.first) ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                    color: q == (list.contains(chosen) ? chosen : list.first) ? Shade.text : Shade.soft,
                  ),
                  title: Text(q.label, style: _title),
                  subtitle: stacked ? Text(_size(q), style: Type.second) : null,
                  trailing: stacked ? null : Text(_size(q), style: Type.second),
                  onTap: () => change((x) => f(x, q)),
                ),
              ),
          ],
        );
    return ScrollingPage(title: 'Music quality', slivers: [
      if (list == null)
        SliverFillRemaining(
          hasScrollBody: false,
          child: Loaded(offered, onRetry: () => ref.invalidate(qualitiesProvider), data: (_) => const SizedBox()),
        )
      else if (list.length == 1 && list.first == Quality.original)
        const SliverFillRemaining(
          hasScrollBody: false,
          child: Message(
            icon: Icons.high_quality_outlined,
            title: 'Original files only',
            text: 'This server does not offer smaller files. A Grooly server can make them when it has ffmpeg and its owner allows it.',
          ),
        )
      else
        SliverList.list(children: [
          panel('On Wi-Fi', 'Also used at home', s.wifi, (x, q) => x.copyWith(wifi: q)),
          panel('On mobile data', 'Grooly changes over by itself when you leave Wi-Fi', s.mobile, (x, q) => x.copyWith(mobile: q)),
          panel('Downloads', 'Smaller files leave more room on the phone. For new downloads', s.keep, (x, q) => x.copyWith(keep: q)),
        ]),
    ]);
  }
}
