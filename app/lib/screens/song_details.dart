import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../widgets/common.dart';
import '../widgets/page.dart';
import 'edit_songs.dart';

final _detailsProvider = FutureProvider.autoDispose.family<Map<String, dynamic>, String>(
  (ref, id) {
    ref.watch(libraryProvider);
    return ref.watch(appProvider).api.songDetails(id);
  },
);

/// What the server knows about a song, and where each value came from.
class SongDetailsScreen extends ConsumerWidget {
  const SongDetailsScreen(this.id, {super.key});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final got = ref.watch(_detailsProvider(id));
    final d = got.value;
    return ScrollingPage(
      title: 'Song details',
      slivers: [
        SliverToBoxAdapter(
          child: d == null
              ? Loaded(got, onRetry: () => ref.invalidate(_detailsProvider(id)), data: (_) => const SizedBox())
              : _Sheet(id, d),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 28)),
      ],
    );
  }
}

const _from = {
  'you': 'typed',
  'online': 'online',
  'tidied': 'tidied',
  'file': 'file',
  'name': 'file name',
  'artist': 'artist',
  'folder': 'folder',
  'script': 'script',
};

/// The rows of the page: what it is called, its value, and where that came from.
List<(String, String, String)> detailRows(Map<String, dynamic> d) {
  final fields = d['fields'] is Map ? d['fields'] as Map : const {};
  (String, String, String) row(String label, String key, [String? value]) {
    final f = fields[key] is Map ? fields[key] as Map : const {};
    return (label, value ?? '${f['value'] ?? ''}', _from['${f['from'] ?? ''}'] ?? '');
  }

  final no = fields['no'] is Map ? '${(fields['no'] as Map)['value'] ?? ''}' : '';
  final disc = fields['disc'] is Map ? '${(fields['disc'] as Map)['value'] ?? ''}' : '';
  final ms = d['ms'] is num ? (d['ms'] as num).toInt() : 0;
  final size = d['size'] is num ? (d['size'] as num) : 0;
  final kbps = d['kbps'] is num ? (d['kbps'] as num).toInt() : 0;
  final lines = d['lines'] is num ? (d['lines'] as num).toInt() : 0;
  final words = '${d['words'] ?? ''}';
  final cover = switch ('${d['cover'] ?? ''}') {
    'file' => 'From the file or its folder',
    'online' => 'Found online',
    'chosen' => 'Chosen by the owner',
    _ => 'No cover',
  };
  final lyrics = switch (words) {
    'music' => 'This song has no words',
    'unasked' => 'Not looked up yet',
    '' => 'None found',
    _ => '${words.startsWith('timed') ? 'Follow the song' : 'Without times'}, $lines ${lines == 1 ? 'line' : 'lines'}',
  };
  return [
    row('Album artist', 'albumArtist'),
    row('Year', 'year'),
    row('Track', 'no', no.isEmpty ? '' : (disc.isEmpty ? no : '$no of disc $disc')),
    row('Genre', 'genre'),
    row('Language', 'lang'),
    ('Cover', cover, ''),
    ('Lyrics', lyrics, words.startsWith('timed ') || words.startsWith('plain ') ? (words.endsWith('file') ? 'file' : 'LRCLIB') : ''),
    (
      'File',
      [
        if ('${d['format'] ?? ''}'.isNotEmpty) '${d['format']}'.toUpperCase(),
        if (kbps > 0) '$kbps kbps',
        clock(Duration(milliseconds: ms)),
        if (size > 0) '${(size / (1024 * 1024)).toStringAsFixed(1)} MB',
      ].join(' · '),
      '',
    ),
    if ('${d['path'] ?? ''}'.isNotEmpty) ('Where', '${d['path']}', ''),
  ];
}

class _Sheet extends ConsumerWidget {
  const _Sheet(this.id, this.d);
  final String id;
  final Map<String, dynamic> d;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fields = d['fields'] is Map ? d['fields'] as Map : const {};
    String value(String k) => fields[k] is Map ? '${(fields[k] as Map)['value'] ?? ''}' : '';
    final under = [value('artist'), value('album')].where((s) => s.isNotEmpty).join(' · ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(value('title'), style: Type.title.copyWith(fontSize: 22)),
        if (under.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(under, style: Type.second)),
        const SizedBox(height: 12),
        for (final (label, text, from) in detailRows(d))
          DecoratedBox(
            decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0x1FFFFFFF)))),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 104, child: Text(label, style: Type.second)),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(text.isEmpty ? 'Not set' : text,
                      style: text.isEmpty ? Type.second : const TextStyle(fontSize: 15)),
                ),
                if (from.isNotEmpty && text.isNotEmpty) ...[
                  const SizedBox(width: 10),
                  Text(from, style: Type.second.copyWith(fontSize: 12)),
                ],
              ]),
            ),
          ),
        const SizedBox(height: 16),
        if (ref.watch(mayEditProvider))
          Align(
            alignment: Alignment.centerLeft,
            child: Pill('Edit details', icon: Icons.edit_outlined, onTap: () async {
              final app = ref.read(appProvider);
              try {
                final t = (await app.api.songsById([id])).firstOrNull;
                if (t != null && context.mounted) editSong(context, t);
              } on Exception catch (e) {
                if (context.mounted) say(context, '$e');
              }
            }),
          )
        else
          Text('Only the owner of the server can correct these.', style: Type.second.copyWith(fontSize: 13)),
      ]),
    );
  }
}
