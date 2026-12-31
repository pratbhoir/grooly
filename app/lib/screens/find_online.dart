import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/models.dart';
import '../core/song_edit.dart';
import '../core/theme.dart';
import '../widgets/common.dart';
import '../widgets/cover.dart';
import '../widgets/listen.dart';
import '../widgets/requests.dart';

/// Green marks what was found online, here and in the form.
const foundColour = Color(0xFF8FE3A5);

/// A notice with an icon, for something that went wrong or is good to know.
class Notice extends StatelessWidget {
  const Notice(this.title, this.text, {super.key, this.icon = Icons.info_outline_rounded, this.warn = false, this.child});
  final String title, text;
  final IconData icon;
  final bool warn;
  final Widget? child;

  @override
  Widget build(BuildContext context) => Semantics(
        liveRegion: true,
        container: true,
        child: DecoratedBox(
          decoration: BoxDecoration(color: warn ? const Color(0xFF3A3020) : Shade.bar, borderRadius: BorderRadius.circular(16)),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: [
              Icon(icon, size: 22, color: warn ? warnColour : Shade.soft),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: Type.title),
                  if (text.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 2), child: Text(text, style: Type.second.copyWith(height: 1.4))),
                  if (child case final c?) Padding(padding: const EdgeInsets.only(top: 6), child: c),
                ]),
              ),
            ]),
          ),
        ),
      );
}

/// The top of a page that opens over the form.
AppBar sheetBar(BuildContext context, String title, {VoidCallback? onBack, VoidCallback? onClose}) => AppBar(
      backgroundColor: Shade.page,
      surfaceTintColor: Colors.transparent,
      leading: onBack != null
          ? IconButton(onPressed: onBack, tooltip: 'Back to the results', icon: const Icon(Icons.arrow_back_rounded))
          : IconButton(onPressed: onClose, tooltip: 'Close', icon: const Icon(Icons.close_rounded)),
      titleSpacing: 4,
      title: Text(
        title,
        textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.5),
        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
      ),
    );

/// Looks one song up online. Choosing fills the form; nothing is saved here.
class FindOnlineScreen extends ConsumerStatefulWidget {
  const FindOnlineScreen({
    super.key,
    required this.song,
    required this.edit,
    required this.before,
    required this.how,
    required this.covered,
    required this.art,
    required this.onAllowed,
  });
  final Track song;
  final SongEdit edit;

  /// The form without anything found online, and where its changed values came from.
  final Map<String, String> before, how;
  final bool covered;

  /// The cover that the form shows now.
  final Widget Function(double size) art;
  final VoidCallback onAllowed;

  @override
  ConsumerState<FindOnlineScreen> createState() => _FindOnlineScreenState();
}

class _FindOnlineScreenState extends ConsumerState<FindOnlineScreen> {
  late final _words = TextEditingController(text: _start())..addListener(() => setState(() {}));
  late final _song = TryOut(ref.read(appProvider), widget.song);
  late SongEdit _e = widget.edit;
  List<Hit>? _found;
  var _busy = false, _slow = false, _missed = false, _turn = 0;
  String? _error;
  Timer? _late;
  Hit? _hit;
  var _ticks = <String>{};
  final _gone = <String>{};

  /// What the server suggests, unless other names were typed.
  String _start() {
    final e = widget.edit, b = widget.before;
    return b['title'] == e.fields['title']!.value && b['artist'] == e.fields['artist']!.value
        ? e.query
        : '${b['title']} ${(b['artist'] ?? '').split(';').first}'.trim();
  }

  @override
  void initState() {
    super.initState();
    if (_e.online) _seek();
  }

  @override
  void dispose() {
    _turn++;
    _late?.cancel();
    _words.dispose();
    _song.dispose();
    super.dispose();
  }

  Future<void> _seek() async {
    final text = _words.text.trim();
    if (text.isEmpty) return;
    final mine = ++_turn;
    _late?.cancel();
    _late = Timer(const Duration(seconds: 4), () {
      if (mounted && mine == _turn) setState(() => _slow = true);
    });
    setState(() {
      _busy = true;
      _slow = _missed = false;
      _error = _found = null;
    });
    try {
      final r = await ref.read(appProvider).api.findSong(widget.song.id, text);
      if (!mounted || mine != _turn) return;
      setState(() {
        _found = r.found;
        _missed = r.missed;
      });
    } on Exception catch (e) {
      if (mounted && mine == _turn) setState(() => _error = '$e');
    } finally {
      if (mounted && mine == _turn) {
        _late?.cancel();
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _allow() async {
    setState(() => _busy = true);
    try {
      await ref.read(appProvider).api.allowOnline();
      widget.onAllowed();
      if (!mounted) return;
      setState(() => _e = _e.copyWith(online: true));
      await _seek();
    } on Exception catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _busy = false;
        });
      }
    }
  }

  List<Pair> _pairs(Hit h) => [
        for (final r in pairs(_e, widget.before, widget.how, h, hasCover: widget.covered))
          if (r.k != 'cover' || !_gone.contains(h.group)) r,
      ];

  void _compare(Hit h) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _hit = h;
      _ticks = tickedAtFirst(_pairs(h), h);
    });
  }

  void _tick(String k, bool on) => setState(() {
        on ? _ticks.add(k) : _ticks.remove(k);
        if (k == 'album' && !coverFits(_pairs(_hit!), _ticks)) _ticks.remove('cover');
      });

  /// There is no picture after all.
  void _lost(String group) {
    if (!mounted || _gone.contains(group)) return;
    setState(() {
      _gone.add(group);
      if (_hit?.group == group) _ticks.remove('cover');
    });
  }

  @override
  Widget build(BuildContext context) {
    final hit = _hit;
    return PopScope(
      canPop: hit == null,
      onPopInvokedWithResult: (gone, _) {
        if (!gone) setState(() => _hit = null);
      },
      child: Scaffold(
        appBar: sheetBar(context, hit == null ? 'Find online' : 'Choose what to use',
            onBack: hit == null ? null : () => setState(() => _hit = null), onClose: () => Navigator.pop(context)),
        body: SafeArea(
          child: !_e.online
              ? _off()
              : Stack(children: [
                  // The results stay where they were while one of them is looked at.
                  Offstage(offstage: hit != null, child: _results(hit == null)),
                  if (hit != null) _choice(hit),
                ]),
        ),
      ),
    );
  }

  Widget _off() => ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 24), children: [
        Text(
          'Finding details online is off on this server. If you switch it on, Grooly also looks up songs that lack details by itself. '
          'It sends their names and lengths to music databases, never the files.',
          style: Type.second.copyWith(fontSize: 15, height: 1.45),
        ),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 14), child: Text(_error!, style: const TextStyle(color: warnColour))),
        const SizedBox(height: 20),
        BigButtons([
          FilledButton(style: greyButton, onPressed: () => Navigator.pop(context), child: const Text('Not now')),
          FilledButton(style: whiteButton, onPressed: _busy ? null : _allow, child: const Text('Switch it on')),
        ]),
      ]);

  Widget _results(bool shown) {
    final found = _found;
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.only(top: 4, bottom: 24),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(
              key: const ValueKey('seek'),
              controller: _words,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _seek(),
              inputFormatters: [LengthLimitingTextInputFormatter(500)],
              decoration: InputDecoration(
                hintText: 'Song, singer, album or a link',
                suffixIcon: IconButton(
                  onPressed: _words.text.trim().isEmpty ? null : () {
                    FocusManager.instance.primaryFocus?.unfocus();
                    _seek();
                  },
                  tooltip: 'Search',
                  icon: const Icon(Icons.search_rounded),
                ),
              ),
            ),
            const SizedBox(height: 12),
            if (shown) ListenBar(_song),
            const SizedBox(height: 12),
            if (_missed && found != null) ...[
              Notice(
                'One of the music databases is busy',
                '${found.isEmpty ? 'There may be more to find.' : 'Albums, years and covers may be missing below.'} Search again in a minute.',
              ),
              const SizedBox(height: 8),
            ],
            if (_busy)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Column(spacing: 14, children: [
                  const SizedBox.square(dimension: 28, child: CircularProgressIndicator(strokeWidth: 3)),
                  Semantics(
                    liveRegion: true,
                    child: Text(_slow ? 'Still looking. The music databases are slow today.' : 'Looking…', textAlign: TextAlign.center, style: Type.second),
                  ),
                ]),
              )
            else if (_error != null)
              Notice(_error!, 'You can also type the details yourself.',
                  icon: Icons.error_outline_rounded, warn: true, child: Pill('Try again', on: true, onTap: _seek))
            else if (found != null && found.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'Nothing found. Try only the song and the singer, or paste a YouTube or Spotify link. You can also type the details yourself.',
                  style: Type.second,
                ),
              ),
          ]),
        ),
        if (!_busy)
          for (final h in found ?? const <Hit>[]) _row(h),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
          child: Text(
            'These words and the song’s length go to ${listed(['MusicBrainz', if (_e.apple) 'Apple'])}, and the words also to LRCLIB. '
            'A link is opened at its own site. Your file is never sent.',
            style: Type.second.copyWith(fontSize: 13, height: 1.4),
          ),
        ),
      ],
    );
  }

  Widget _row(Hit h) {
    final kind = const {'compilation': 'a compilation', 'soundtrack': 'a soundtrack', 'single': 'a single'}[h.kind];
    return InkWell(
      onTap: () => _compare(h),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 12, 10),
        child: Row(children: [
          if (h.group.isNotEmpty && _e.covers && !_gone.contains(h.group))
            FoundCover(h.group, size: 60, radius: 8, onGone: () => _lost(h.group))
          else
            ClipRRect(borderRadius: BorderRadius.circular(8), child: const SizedBox.square(dimension: 60, child: DrawnCover(''))),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 1, children: [
              Text(h.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: Type.title),
              if (h.artists.isNotEmpty) Text(h.artists.join(', '), maxLines: 2, overflow: TextOverflow.ellipsis, style: Type.second),
              if (h.album.isNotEmpty)
                Text([h.album, if (h.year > 0) '${h.year}', ?kind].join(', '), maxLines: 2, overflow: TextOverflow.ellipsis, style: Type.second),
              if (h.off != 0 || !h.far)
                Text(
                  '${lengthNote(h.off)}${h.far ? ', likely not yours' : ''}',
                  style: Type.second.copyWith(fontSize: 13, color: h.far ? warnColour : h.off.abs() <= 2500 ? foundColour : null),
                ),
            ]),
          ),
          const Icon(Icons.chevron_right_rounded, color: Shade.soft),
        ]),
      ),
    );
  }

  Widget _choice(Hit hit) {
    final l = _pairs(hit), all = {for (final r in l) r.k};
    final blank = {for (final r in l) if (r.blank) r.k};
    if (!coverFits(l, blank)) blank.remove('cover');
    bool ticked(Set<String> s) => s.length == _ticks.length && _ticks.containsAll(s);
    final moving = movesWith(l, _ticks);
    return Column(children: [
      Expanded(
        child: ListView(key: ValueKey(hit), padding: const EdgeInsets.only(top: 4, bottom: 16), children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [
              Text('${hit.title}${hit.album.isEmpty ? '' : ', from ${hit.album}'}. Found at ${listed(hit.sources)}.', style: Type.second),
              ListenBar(_song),
              if (hit.far)
                Notice('This is probably another song', 'It is ${lengthNote(hit.off)} than yours, so nothing is ticked.', icon: Icons.warning_amber_rounded, warn: true),
              if (l.isEmpty)
                const Notice('Nothing new here', 'Your song has all of these details already.', icon: Icons.check_rounded)
              else
                Wrap(spacing: 8, runSpacing: 4, children: [
                  if (blank.isNotEmpty) Pill('Empty only (${blank.length})', on: ticked(blank), onTap: () => setState(() => _ticks = {...blank})),
                  Pill('All (${all.length})', on: ticked(all), onTap: () => setState(() => _ticks = {...all})),
                ]),
            ]),
          ),
          const SizedBox(height: 4),
          for (final r in l) _pair(hit, r, l, moving),
        ]),
      ),
      if (l.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _ticks.isEmpty ? null : () => Navigator.pop(context, (hit, {..._ticks})),
              child: Text(_ticks.isEmpty ? 'Tick a detail first' : 'Use ${plural(_ticks.length, 'detail')}'),
            ),
          ),
        ),
    ]);
  }

  Widget _pair(Hit hit, Pair r, List<Pair> l, bool moving) {
    final on = _ticks.contains(r.k), label = songFields[r.k] ?? 'Cover';
    final warned = movesWith([r], _ticks)
        ? 'Moves only this song to another album'
        : r.k == 'cover' && on && !coverFits(l, _ticks)
            ? 'This is the cover of “${hit.album}”, not of the album your song is on'
            : '';
    final note = r.k == 'year' && on && _e.albumSongs > 1 && !moving
        ? 'For all ${_e.albumSongs} songs of the album'
        : r.k == 'cover' && on && warned.isEmpty
            ? 'For the whole album'
            : '';
    return CheckboxListTile(
      key: ValueKey('use ${r.k}'),
      value: on,
      onChanged: (v) => _tick(r.k, v ?? false),
      controlAffinity: ListTileControlAffinity.leading,
      contentPadding: const EdgeInsets.fromLTRB(10, 2, 20, 2),
      title: Text('$label${r.note.isEmpty ? '' : ' · ${r.note}'}', style: Type.second.copyWith(fontSize: 13)),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 3),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 3, children: [
          if (r.k == 'cover')
            Semantics(
              label: widget.covered ? 'Your cover now, and a new one' : 'No cover now, and a new one',
              child: Row(spacing: 10, children: [
                widget.art(56),
                const Icon(Icons.arrow_forward_rounded, size: 18, color: Shade.soft),
                FoundCover(hit.group, size: 56, onGone: () => _lost(hit.group)),
              ]),
            )
          else ...[
            Text(r.to, style: const TextStyle(fontSize: 16, height: 1.3, color: Shade.text)),
            Text('Now: ${r.was.isEmpty ? 'empty' : r.was}', style: Type.second),
          ],
          if (warned.isNotEmpty) Text(warned, style: Type.second.copyWith(fontSize: 13, color: warnColour)),
          if (note.isNotEmpty) Text(note, style: Type.second.copyWith(fontSize: 13)),
        ]),
      ),
    );
  }
}
