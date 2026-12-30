import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../player/player.dart';
import '../widgets/common.dart';
import '../widgets/page.dart';

/// The tests of step 0, on the phone itself: one song of each file type, and a
/// record of long playback with the screen off.
class ChecksScreen extends ConsumerStatefulWidget {
  const ChecksScreen({super.key});
  @override
  ConsumerState<ChecksScreen> createState() => _ChecksScreenState();
}

class _ChecksScreenState extends ConsumerState<ChecksScreen> {
  final _found = <String, ({Track track, int count})>{};
  var _looked = 0, _total = 0;
  var _busy = false;
  String? _error;

  Future<void> _look() async {
    setState(() {
      _busy = true;
      _error = null;
      _found.clear();
      _looked = _total = 0;
    });
    final api = ref.read(appProvider).api;
    try {
      for (var start = 0; mounted;) {
        final page = await api.albums(start, limit: 60);
        if (page.items.isEmpty) break;
        start += page.items.length;
        if (mounted) setState(() => _total = page.total);
        // Four at a time: quick enough, and gentle on a small server.
        for (var i = 0; i < page.items.length && mounted; i += 4) {
          final some = page.items.skip(i).take(4).toList();
          final pages = await Future.wait(some.map((a) => api.album(a.id)));
          for (final t in pages.expand((p) => p.tracks)) {
            final old = _found[t.type];
            _found[t.type] = (track: old?.track ?? t, count: (old?.count ?? 0) + 1);
          }
          if (mounted) setState(() => _looked += some.length);
        }
        if (start >= page.total) break;
      }
    } on Exception catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appProvider);
    final now = ref.watch(nowProvider.select((n) => n.track?.id));
    final types = _found.entries.toList()..sort((a, b) => b.value.count.compareTo(a.value.count));
    const text = TextStyle(fontSize: 15, height: 1.45, color: Color(0xFFD0D0D0));

    return ScrollingPage(title: 'Playback checks', slivers: [
      SliverList.list(children: [
        const SectionTitle('File types', top: 8),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: gutter),
          child: Text('Finds one song of each type in your library. Play each one and listen: an unsupported file can '
              'run silently instead of showing an error.', style: text),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(gutter, 14, gutter, 6),
          child: FilledButton(
            onPressed: _busy ? null : _look,
            child: Text(_busy ? 'Looked at $_looked of $_total albums' : 'Look through my library'),
          ),
        ),
        if (_error != null) Padding(padding: const EdgeInsets.symmetric(horizontal: gutter), child: Text(_error!)),
        for (final e in types)
          ListTile(
            title: Text('${e.key.isEmpty ? 'No file type' : e.key.toUpperCase()}, ${plural(e.value.count, 'song')}'),
            subtitle: Text(e.value.track.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.second),
            trailing: IconButton(
              tooltip: 'Play the ${e.key} song',
              onPressed: () => app.player.playAll([e.value.track], PlaySource('', 'file check', e.key.toUpperCase())),
              icon: Icon(now == e.value.track.id ? Icons.replay_rounded : Icons.play_arrow_rounded),
            ),
          ),
        const SectionTitle('Playing with the screen off'),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: gutter),
          child: Text('Clear the record, start a long queue, turn the screen off and leave the phone for two hours. '
              'The longest run shows how far it got without a gap.', style: text),
        ),
        ListenableBuilder(
          listenable: app.journal,
          builder: (context, _) {
            final longest = app.journal.current > app.journal.longest ? app.journal.current : app.journal.longest;
            final lines = app.journal.lines.reversed.take(150).toList();
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(gutter, 16, 4, 0),
                child: Row(children: [
                  Expanded(child: Text('Longest run: ${clock(longest)}', style: Type.title.copyWith(fontSize: 17))),
                  TextButton(
                    onPressed: () {
                      Clipboard.setData(ClipboardData(
                        text: 'Longest run: ${clock(longest)}\n${app.journal.lines.join('\n')}',
                      ));
                      say(context, 'Copied. It includes song titles');
                    },
                    child: const Text('Copy'),
                  ),
                  TextButton(onPressed: app.journal.clear, child: const Text('Clear')),
                ]),
              ),
              if (lines.isEmpty)
                const Padding(padding: EdgeInsets.symmetric(horizontal: gutter), child: Text('Nothing recorded yet.', style: Type.second)),
              for (final l in lines)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: gutter, vertical: 3),
                  child: Text(l, style: const TextStyle(fontSize: 13, height: 1.35, color: Shade.soft)),
                ),
            ]);
          },
        ),
      ]),
    ]);
  }
}
