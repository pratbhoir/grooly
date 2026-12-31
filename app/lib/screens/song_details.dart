import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app.dart';
import '../core/models.dart';
import '../core/song_edit.dart';
import '../core/theme.dart';
import '../widgets/common.dart';
import '../widgets/cover.dart';
import '../widgets/page.dart';
import '../widgets/requests.dart';
import 'edit_song.dart';
import 'find_online.dart';

final _detailsProvider = FutureProvider.autoDispose.family<Map<String, dynamic>, String>(
  (ref, id) {
    ref.watch(libraryProvider);
    return ref.watch(appProvider).api.songDetails(id);
  },
);

/// What is behind the form, for the owner. Null on a server that cannot save one song at once.
final _editProvider = FutureProvider.autoDispose.family<SongEdit?, String>((ref, id) async {
  ref.watch(libraryProvider);
  if (!ref.watch(mayEditProvider)) return null;
  try {
    return await ref.watch(appProvider).api.songEdit(id);
  } on ServerSaid catch (e) {
    if (e.status == 404) return null;
    rethrow;
  }
});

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
  'you': 'You',
  'online': 'Online',
  'tidied': 'Tidied',
  'file': 'File',
  'name': 'File name',
  'artist': 'Artist’s genre',
  'folder': 'Folder',
  'script': 'Letters',
};

/// One line of the page: what it is called, its value, where that came from, and what the file says instead.
typedef DetailRow = ({String label, String text, String from, String file});

List<DetailRow> detailRows(Map<String, dynamic> d) {
  final fields = d['fields'] is Map ? d['fields'] as Map : const {};
  DetailRow plain(String label, String text, [String from = '']) => (label: label, text: text, from: from, file: '');
  DetailRow row(String label, String key, [String? value]) {
    final f = fields[key] is Map ? fields[key] as Map : const {}, file = '${f['file'] ?? ''}';
    final other = const {'you', 'online', 'tidied'}.contains(f['from']) && file != '${f['value'] ?? ''}';
    return (label: label, text: value ?? '${f['value'] ?? ''}', from: _from['${f['from'] ?? ''}'] ?? '', file: other ? file : '');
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
    row('Title', 'title'),
    row('Artists', 'artist'),
    row('Album', 'album'),
    row('Album artist', 'albumArtist'),
    row('Year', 'year'),
    row('Track', 'no', no.isEmpty ? '' : (disc.isEmpty ? no : '$no of disc $disc')),
    row('Genre', 'genre'),
    row('Language', 'lang'),
    plain('Cover', cover),
    plain('Lyrics', lyrics, words.startsWith('timed ') || words.startsWith('plain ') ? (words.endsWith('file') ? 'File' : 'LRCLIB') : ''),
    plain('Length', clock(Duration(milliseconds: ms))),
    plain(
      'File',
      [
        if ('${d['format'] ?? ''}'.isNotEmpty) '${d['format']}'.toUpperCase(),
        if (kbps > 0) '$kbps kbps',
        if (size > 0) '${(size / (1024 * 1024)).toStringAsFixed(1)} MB',
      ].join(' · '),
    ),
    if ('${d['path'] ?? ''}'.isNotEmpty) plain('Where', '${d['path']}'),
  ];
}

class _Sheet extends ConsumerStatefulWidget {
  const _Sheet(this.id, this.d);
  final String id;
  final Map<String, dynamic> d;

  @override
  ConsumerState<_Sheet> createState() => _SheetState();
}

class _SheetState extends ConsumerState<_Sheet> {
  late final App _app = ref.read(appProvider);
  var _busy = false;
  String? _error;

  String get id => widget.id;

  @override
  void initState() {
    super.initState();
    _app;
  }

  @override
  void dispose() {
    // It was read here. The next visit starts without it.
    final app = _app, told = app.told.value;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (identical(app.told.value, told)) app.told.value = null;
    });
    super.dispose();
  }

  Future<void> _do(Future<void> Function() what) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await what();
    } on Exception catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit({bool seek = false}) => _do(() async {
        final t = (await _app.api.songsById([id])).firstOrNull;
        if (t == null || !mounted) return;
        _app.told.value = null;
        editSong(context, t, seek: seek, quiet: true);
      });

  /// Writes to the file what only Grooly shows, or goes on with files that could not be written.
  Future<void> _write(SongEdit? e, SaveNote? told) => _do(() async {
        if (told != null && told.failed.isNotEmpty) {
          final files = await _app.api.saveFiles(id, told.change, [for (final f in told.failed) f.path]);
          final failed = [for (final f in files) if (!f.saved) f];
          _app.told.value = SaveNote(id, failed.isEmpty ? 'Saved in the file too' : told.text, told.change, failed);
        } else if (e != null) {
          final r = await _app.api.saveSong(id, e.version, file: true);
          final failed = [for (final f in r.files) if (!f.saved) f];
          _app.told.value = SaveNote(id, failed.isEmpty ? 'Saved in the file' : 'It could not be saved in the file', r.change, failed);
        }
        await _app.namesChanged([id]);
      });

  Future<void> _undo(SongEdit e) => _do(() async {
        final r = await _app.undoSong(e.last, id, {e.albumId});
        if (mounted) say(context, undoneText(r.left));
      });

  Widget? _state(SongEdit? e, SaveNote? told) {
    if (told != null && told.failed.isNotEmpty) {
      final several = told.failed.length > 1;
      return Notice(
        told.text,
        [for (final f in told.failed) '${several ? '${fileName(f.path)}: ' : ''}${f.problem}'].join('\n'),
        icon: Icons.error_outline_rounded,
        warn: true,
        child: Pill(_busy ? 'Saving…' : several ? 'Try these files again' : 'Try the file again', on: true, onTap: _busy ? null : () => _write(e, told)),
      );
    }
    if (e != null && e.waiting.isNotEmpty) {
      final good = e.files.where((f) => f.problem.isEmpty).length, first = e.files.firstOrNull;
      return Notice(
        told?.text ?? 'Only Grooly shows your changes',
        [
          'Other apps still read the old ${inWords(e.waiting)}.',
          if (good == 0 && first != null) first.locked ? 'Grooly may not change the files in this folder.' : first.problem,
        ].join('\n'),
        icon: Icons.audio_file_outlined,
        child: good == 0 ? null : Pill(_busy ? 'Saving…' : good > 1 ? 'Save in $good files' : 'Save in the file', onTap: _busy ? null : () => _write(e, null)),
      );
    }
    if (told == null) return null;
    return Notice(told.text, told.text.contains('file') ? 'Most other apps show it too. Some need to scan your music again.' : '', icon: Icons.check_rounded);
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.d, fields = d['fields'] is Map ? d['fields'] as Map : const {};
    String value(String k) => fields[k] is Map ? '${(fields[k] as Map)['value'] ?? ''}' : '';
    final under = [value('artist').split(';').map((s) => s.trim()).join(', '), value('album')].where((s) => s.isNotEmpty).join(' · ');
    final owner = ref.watch(mayEditProvider), read = ref.watch(_editProvider(id)), e = read.value;
    final noted = ref.watch(toldProvider), told = noted?.song == id ? noted : null;
    final state = owner ? _state(e, told) : null;
    final album = e?.albumId ?? '';
    final head = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(value('title'), style: Type.title.copyWith(fontSize: 22, height: 1.25)),
      if (under.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(under, style: Type.second)),
    ]);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (album.isEmpty || roomy(context)) head else Row(spacing: 16, children: [Cover(image: album, albumId: album, size: 72, radius: 8), Expanded(child: head)]),
        const SizedBox(height: 14),
        if (owner) ...[
          Wrap(spacing: 10, children: [
            Pill('Edit details', icon: Icons.edit_outlined, onTap: _busy ? null : _edit),
            // A server from before this has no such search.
            if (e != null || read.isLoading) Pill('Find online', icon: Icons.travel_explore_rounded, onTap: _busy ? null : () => _edit(seek: true)),
          ]),
          if (e != null && e.last.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: Transform.translate(offset: const Offset(-12, 0), child: TextButton(onPressed: _busy ? null : () => _undo(e), child: const Text('Undo the last change'))),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Semantics(liveRegion: true, child: Text(_error!, style: const TextStyle(color: warnColour, height: 1.4))),
            ),
          if (state != null) Padding(padding: const EdgeInsets.only(top: 6, bottom: 4), child: state),
          const SizedBox(height: 4),
        ],
        for (final r in detailRows(d)) _row(r),
        const SizedBox(height: 14),
        Text(
          owner
              ? 'You: typed by you. Online: found online. Tidied: junk taken out. File: as the file says.'
              : 'Only the owner of the server can correct these.',
          style: Type.second.copyWith(fontSize: 13, height: 1.4),
        ),
      ]),
    );
  }

  Widget _row(DetailRow r) {
    final value = Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
      Text(r.text.isEmpty ? 'Not set' : r.text, style: r.text.isEmpty ? Type.second : const TextStyle(fontSize: 15)),
      if (r.file.isNotEmpty) Text('In the file: ${r.file}', style: Type.second.copyWith(fontSize: 13)),
    ]);
    final from = r.from.isEmpty || r.text.isEmpty ? null : Text(r.from, style: Type.second.copyWith(fontSize: 12));
    return DecoratedBox(
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0x1FFFFFFF)))),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        // Large letters need the whole width.
        child: roomy(context)
            ? Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [Text(r.label, style: Type.second), value, ?from])
            : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 104, child: Text(r.label, style: Type.second)),
                const SizedBox(width: 12),
                Expanded(child: value),
                if (from != null) ...[const SizedBox(width: 10), from],
              ]),
      ),
    );
  }
}
