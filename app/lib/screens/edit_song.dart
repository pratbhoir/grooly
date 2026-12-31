import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app.dart';
import '../core/models.dart';
import '../core/song_edit.dart';
import '../core/theme.dart';
import '../nav.dart';
import '../widgets/common.dart';
import '../widgets/cover.dart';
import '../widgets/requests.dart';
import 'edit_songs.dart';
import 'find_online.dart';
import 'pick_cover.dart';

/// Opens the form for one song. [seek] begins with looking online. The page with its details says
/// itself what came of saving, so it passes [quiet].
void editSong(BuildContext context, Track t, {bool seek = false, bool quiet = false, bool fromPlayer = false}) {
  // An older message would lie over the Save button. Undo is on the page with the details too.
  ScaffoldMessenger.of(context).hideCurrentSnackBar();
  Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => EditSongScreen(
        t,
        seek: seek,
        quiet: quiet,
        onFailed: () {
          if (!quiet && context.mounted) openSongDetails(context, t.id, fromPlayer: fromPlayer);
        },
      ),
    ));
}

/// Everything about changing one song: typing, finding it online, its cover, and saving, with the
/// file if that is asked for.
class EditSongScreen extends ConsumerStatefulWidget {
  const EditSongScreen(this.song, {super.key, required this.seek, required this.quiet, required this.onFailed});
  final Track song;
  final bool seek, quiet;

  /// Saved, but not in every file.
  final VoidCallback onFailed;

  @override
  ConsumerState<EditSongScreen> createState() => _EditSongScreenState();
}

const _digits = {'year': 4, 'no': 3, 'disc': 3};

class _EditSongScreenState extends ConsumerState<EditSongScreen> {
  final _text = {for (final k in songFields.keys) k: TextEditingController()};
  final _focus = {for (final k in songFields.keys) k: FocusNode()};
  final _scroll = ScrollController();
  SongEdit? _e;

  /// Where changed values came from, and which of them were found online.
  final _how = <String, String>{};
  var _online = <String>{};

  /// The form and the cover as they were before anything found online.
  var _before = <String, String>{};
  Pic? _pic, _picBefore;
  var _all = false, _box = false, _busy = false, _hasCover = true;
  late var _via = widget.seek;
  String? _error;
  String _clash = '';

  Api get _api => ref.read(appProvider).api;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in _text.values) {
      c.dispose();
    }
    for (final f in _focus.values) {
      f.dispose();
    }
    _scroll.dispose();
    super.dispose();
  }

  Map<String, String> get _now => {for (final MapEntry(:key, :value) in _text.entries) key: value.text};
  void _fill(Map<String, String> values) {
    for (final MapEntry(:key, :value) in values.entries) {
      if (_text[key]!.text != value) _text[key]!.text = value;
    }
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final e = await _api.songEdit(widget.song.id);
      if (!mounted) return;
      _fill(e.values);
      setState(() {
        _e = e;
        _hasCover = e.cover.isNotEmpty;
      });
      if (_via) await _find();
    } on ServerSaid catch (e) {
      if (!mounted) return;
      // A server from before this can still change the names.
      if (e.status == 404) {
        await Navigator.of(context).pushReplacement(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => editSongPlainly(widget.song)));
      } else {
        setState(() => _error = '$e');
      }
    } on Exception catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  // --- What the form holds ------------------------------------------------

  bool _empty(String k) => (k == 'title' || k == 'album') && _text[k]!.text.trim().isEmpty;
  bool get _any => _pic != null || _all || changedIn(_e!, _now).isNotEmpty;
  bool get _moved => movedTo(_e!, _now);
  List<String> get _write => toWrite(_e!, _now, _pic, all: _all, moved: _moved);
  List<EditFile> get _good => [for (final f in _e!.files) if (f.problem.isEmpty) f];
  List<EditFile> get _bad => [for (final f in _e!.files) if (f.problem.isNotEmpty) f];
  bool get _on => _box && _good.isNotEmpty;

  Map<String, String> get _bare => {for (final k in songFields.keys) k: _online.contains(k) ? _before[k] ?? '' : _text[k]!.text};
  Pic? get _barePic => _online.contains('cover') ? _picBefore : _pic;

  void _typed(String k) => setState(() {
        _how[k] = 'you typed this';
        _online = {..._online}..remove(k);
      });

  void _putBack(String k) {
    final c = _text[k]!..text = _e!.fields[k]!.base;
    c.selection = TextSelection.collapsed(offset: c.text.length);
    setState(() {
      _how[k] = 'from the file';
      _online = {..._online}..remove(k);
    });
  }

  void _putAllBack() {
    setState(() {
      for (final MapEntry(key: k, value: f) in _e!.fields.entries) {
        if (_text[k]!.text != f.plain) _how[k] = 'from the file';
        _text[k]!.text = f.plain;
      }
      _online = {};
      _all = true;
    });
    _toTop();
  }

  void _unfind() => setState(() {
        _fill(_bare);
        _pic = _barePic;
        _online = {};
      });

  void _toTop() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_scroll.hasClients) return;
        if (MediaQuery.disableAnimationsOf(context)) return _scroll.jumpTo(0);
        _scroll.animateTo(0, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      });

  // --- Finding ------------------------------------------------------------

  Future<T?> _open<T>(Widget page) {
    FocusManager.instance.primaryFocus?.unfocus();
    return Navigator.of(context).push(MaterialPageRoute<T>(fullscreenDialog: true, builder: (_) => page));
  }

  Future<void> _find() async {
    final before = _bare, art = _barePic;
    final got = await _open<(Hit, Set<String>)>(FindOnlineScreen(
      song: widget.song,
      edit: _e!,
      before: before,
      how: {..._how},
      covered: art != null ? !art.ofFile : _hasCover,
      art: (size) => _art(art, size, 6),
      onAllowed: () {
        if (mounted) setState(() => _e = _e!.copyWith(online: true));
      },
    ));
    if (!mounted) return;
    if (got == null) {
      // Looking online was all that was asked for.
      if (_via && !_any) Navigator.pop(context);
      _via = false;
      return;
    }
    _via = false;
    final (hit, ticks) = got;
    setState(() {
      _before = before;
      _picBefore = art;
      _pic = art;
      for (final k in ticks) {
        _how.remove(k);
      }
      _fill({...before, for (final k in ticks) if (k != 'cover') k: hit.to[k] ?? ''});
      if (ticks.contains('cover')) _pic = Pic.found(hit.group);
      _online = ticks;
    });
    _toTop();
  }

  Future<void> _cover() async {
    final by = _text['albumArtist']!.text.trim();
    final got = await _open<PickedCover>(PickCoverScreen(
      edit: _e!,
      album: _text['album']!.text,
      artist: by.isEmpty ? _text['artist']!.text : by,
      pic: _pic,
      onAllowed: () {
        if (mounted) setState(() => _e = _e!.copyWith(covers: true));
      },
    ));
    if (got != null && mounted) _setCover(got.pic, got.how);
  }

  void _setCover(Pic? pic, String how) => setState(() {
        _pic = pic;
        pic == null ? _how.remove('cover') : _how['cover'] = how;
        _online = {..._online}..remove('cover');
      });

  // --- Saving -------------------------------------------------------------

  Future<void> _save() async {
    final e = _e!, file = _on && _write.isNotEmpty;
    if (_busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _busy = true;
      _error = null;
      _clash = '';
    });
    final app = ref.read(appProvider), router = GoRouter.of(context), id = widget.song.id;
    final nav = Navigator.of(context), pic = _pic;
    try {
      final r = await app.api.saveSong(id, e.version, what: toSend(e, _now, _online, all: _all), cover: pic, file: file);
      final albums = {e.albumId, r.song.albumId};
      if (pic != null || albums.length > 1) await app.coversChanged(albums);
      final now = await app.namesChanged([id]);
      final failed = [for (final f in r.files) if (!f.saved) f], saved = r.files.length - failed.length;
      final text = r.files.isEmpty
          ? 'Saved in Grooly'
          : failed.isEmpty
              ? 'Saved in Grooly and in ${saved == 1 ? 'the file' : plural(saved, 'file')}'
              : saved > 0
                  ? 'Saved in Grooly and in $saved of ${r.files.length} files'
                  : 'Saved in Grooly, but not in the file';
      app.told.value = SaveNote(id, text, r.change, failed);
      if (!mounted) return;
      nav.pop();
      if (failed.isNotEmpty) {
        widget.onFailed();
      } else if (!widget.quiet && nav.mounted) {
        say(nav.context, text, action: 'Undo', seconds: 8, onAction: () async {
          try {
            final done = await app.undoSong(r.change, id, albums);
            if (nav.mounted) say(nav.context, undoneText(done.left));
            await followAlbum(router, app, done.now);
          } on Exception catch (e) {
            if (nav.mounted) say(nav.context, 'Not undone. $e');
          }
        });
      }
      await followAlbum(router, app, now);
    } on Exception catch (x) {
      if (!mounted) return;
      final SongEdit? next;
      if (x is ServerSaid && x.status == 409) {
        next = await app.api.songEdit(id).then<SongEdit?>((v) => v, onError: (Object _) => null);
      } else {
        next = null;
      }
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '$x';
        if (next == null || next.version == e.version) return;
        // Somebody else changed the song: show it, and keep what was typed here.
        final news = newsIn(e, next), mine = changedIn(e, _now);
        for (final k in news) {
          if (!mine.contains(k)) _text[k]!.text = next.fields[k]!.value;
        }
        _e = next;
        _error = null;
        _clash = news.isEmpty
            ? 'This song was changed in the meantime.'
            : 'The ${inWords(news)} of this song ${news.length > 1 ? 'were' : 'was'} changed in the meantime.';
      });
      _toTop();
    }
  }

  Future<void> _leave() async {
    if (await sure(context, title: 'Discard your changes?', text: 'They are not saved yet.', button: 'Discard') && mounted) {
      Navigator.pop(context);
    }
  }

  Future<void> _howToAllow() async {
    var still = false;
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, set) => AlertDialog(
          scrollable: true,
          title: const Text('Let Grooly change your music files'),
          content: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, spacing: 12, children: [
            if (_bad.where((f) => f.locked).firstOrNull case final f?) Text(f.problem),
            const Text('In CasaOS, open the app’s settings and set the music folder like this:'),
            const _Code('- read_only: false\n  target: /music'),
            const Text('With Grooly’s own compose.yaml, write this in the .env file instead:'),
            const _Code('MUSIC_READ_ONLY=false'),
            const Text('Then save, so that the app starts again. Grooly can then change every file in this folder.'),
            if (still) Semantics(liveRegion: true, child: const Text('Grooly still may not write there.', style: TextStyle(color: warnColour))),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
            TextButton(
              onPressed: () async {
                List<EditFile>? files;
                try {
                  files = (await _api.songEdit(widget.song.id)).files;
                } on Exception {
                  // Said below, like a folder that is still closed.
                }
                if (!mounted || !context.mounted) return;
                if (files != null) setState(() => _e = _e!.copyWith(files: files));
                if (_good.isEmpty) return set(() => still = true);
                Navigator.pop(context);
                say(this.context, 'Grooly can change this folder now');
              },
              child: const Text('Check again'),
            ),
          ],
        ),
      ),
    );
  }

  // --- The page -----------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final e = _e, any = e != null && _any;
    // With large letters or little height the explanation scrolls with the form, so that Save stays in reach.
    final typing = MediaQuery.viewInsetsOf(context).bottom > 0;
    final inside = roomy(context) || MediaQuery.sizeOf(context).height < 600;
    return PopScope(
      canPop: !any && !_busy,
      onPopInvokedWithResult: (gone, _) {
        if (!gone && !_busy) _leave();
      },
      child: Scaffold(
        appBar: sheetBar(context, 'Edit song', onClose: _busy ? null : () => Navigator.maybePop(context)),
        body: SafeArea(
          child: e == null
              ? ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 28), children: [
                  if (_error == null) const Busy() else Notice(_error!, '', icon: Icons.error_outline_rounded, warn: true, child: Pill('Try again', on: true, onTap: _load)),
                ])
              : Column(children: [
                  Expanded(
                    child: SingleChildScrollView(
                      controller: _scroll,
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                      child: AbsorbPointer(
                        absorbing: _busy,
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          ..._form(e, any),
                          if (inside) ...[const SizedBox(height: 20), _tick()],
                        ]),
                      ),
                    ),
                  ),
                  DecoratedBox(
                    decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color(0x1FFFFFFF)))),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        if (!inside && !typing) ...[_tick(), const SizedBox(height: 10)],
                        _saveButton(any),
                      ]),
                    ),
                  ),
                ]),
        ),
      ),
    );
  }

  Widget _saveButton(bool any) {
    final file = _on && _write.isNotEmpty;
    final can = !_busy && !_empty('title') && !_empty('album') && (any || file);
    return FilledButton(
      key: const ValueKey('save'),
      onPressed: can ? _save : null,
      child: _busy
          ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.5, semanticsLabel: 'Saving'))
          : Text(file ? 'Save to ${plural(_good.length, 'file')}' : 'Save', textAlign: TextAlign.center),
    );
  }

  /// The box that puts the details into the music file too, and what exactly that does.
  Widget _tick() {
    final good = _good, bad = _bad, locked = bad.where((f) => f.locked).firstOrNull;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      CheckboxListTile(
        key: const ValueKey('file'),
        value: _on,
        onChanged: good.isEmpty || _busy ? null : (v) => setState(() => _box = v ?? false),
        controlAffinity: ListTileControlAffinity.leading,
        contentPadding: EdgeInsets.zero,
        visualDensity: VisualDensity.compact,
        title: const Text('Also save in the music file', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
        subtitle: Text(_why(), style: Type.second.copyWith(fontSize: 13, height: 1.4)),
      ),
      if (locked != null)
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(padding: const EdgeInsets.only(left: 36), child: TextButton(onPressed: _howToAllow, child: const Text('How to allow it'))),
        ),
    ]);
  }

  String _why() {
    final e = _e!, good = _good, bad = _bad, write = _write;
    if (good.isEmpty) {
      return bad.isEmpty
          ? 'The file is not there just now.'
          : bad.first.locked
              ? 'Grooly may not change the files in this folder.'
              : bad.first.problem;
    }
    if (!_on) return 'Off: only Grooly shows your changes, and the file stays as it is.';
    if (write.isEmpty) return 'The file has these details already.';
    final side = write.contains('cover') ? good.map((f) => f.width < f.height ? f.width : f.height).reduce((a, b) => a > b ? a : b) : 0;
    return [
      'Writes to ${good.length > 1 ? '${good.length} files of this song' : fileName(good.first.path)}: ${inWords(write)}.',
      if (side > 1000) 'Its cover of $side × $side is replaced by one of up to 1000 × 1000.',
      if ((write.contains('cover') || write.contains('year')) && e.albumSongs > 1 && !_moved) 'The files of the other songs on the album stay as they are.',
      if (bad.isNotEmpty) 'Not to ${bad.length == 1 ? fileName(bad.first.path) : '${bad.length} other files'}: ${bad.first.problem}',
    ].join(' ');
  }

  /// The cover that would show after saving.
  Widget _art(Pic? pic, double size, double radius) {
    final e = _e!;
    if (pic?.bytes case final bytes?) {
      return ExcludeSemantics(
        child: ClipRRect(borderRadius: BorderRadius.circular(radius), child: Image.memory(bytes, width: size, height: size, fit: BoxFit.cover, cacheWidth: 600)),
      );
    }
    if (pic != null && pic.from.isNotEmpty) return FoundCover(pic.from, size: size, radius: radius);
    if (pic != null && !e.files.any((f) => f.width > 0)) {
      return ClipRRect(borderRadius: BorderRadius.circular(radius), child: SizedBox.square(dimension: size, child: DrawnCover(e.albumId)));
    }
    return Cover(image: e.albumId, albumId: e.albumId, size: size, radius: radius);
  }

  List<Widget> _form(SongEdit e, bool any) {
    final own = !_all &&
        e.fields.entries.any((x) => _text[x.key]!.text.trim() != x.value.plain && !guessedFrom.contains(x.value.from));
    final buttons = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Pill('Find online', icon: Icons.travel_explore_rounded, on: !any, onTap: _find),
      Pill(_hasCover || _pic != null ? 'Change cover' : 'Add a cover', icon: Icons.image_outlined, onTap: _cover),
      if (_pic != null) TextButton(onPressed: () => _setCover(null, ''), child: const Text('Undo cover change')),
    ]);
    return [
      if (_error != null) ...[Notice(_error!, '', icon: Icons.error_outline_rounded, warn: true), const SizedBox(height: 14)],
      if (_clash.isNotEmpty) ...[
        Notice(_clash, 'What you changed here is still in the form. Save again if yours is right.', icon: Icons.warning_amber_rounded, warn: true),
        const SizedBox(height: 14),
      ],
      if (_online.isNotEmpty) ...[
        Semantics(
          liveRegion: true,
          container: true,
          child: DecoratedBox(
            decoration: BoxDecoration(color: const Color(0xFF17301F), borderRadius: BorderRadius.circular(16)),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 8, 2),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${plural(_online.length, 'detail')} found online, not saved yet', style: Type.title),
                Transform.translate(offset: const Offset(-12, 0), child: TextButton(onPressed: _unfind, child: const Text('Undo online details'))),
              ]),
            ),
          ),
        ),
        const SizedBox(height: 16),
      ],
      if (roomy(context)) ...[Align(alignment: Alignment.centerLeft, child: _art(_pic, 112, 10)), const SizedBox(height: 10), buttons] else
        Row(children: [_art(_pic, 112, 10), const SizedBox(width: 16), Expanded(child: buttons)]),
      if (_pic != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            [
              if (_pic!.ofFile && e.files.any((f) => f.width > 0)) 'The file’s own cover shows after you save.',
              _moved
                  ? 'For the album this song moves to'
                  : e.albumSongs > 1
                      ? 'Shown on all ${e.albumSongs} songs of “${e.fields['album']!.value}”'
                      : 'Shown for the whole album',
            ].join(' '),
            style: Type.second.copyWith(fontSize: 13),
          ),
        ),
      const SizedBox(height: 18),
      for (final k in const ['title', 'artist', 'album', 'albumArtist']) ...[_field(k), const SizedBox(height: 14)],
      _side(const ['year', 'no', 'disc']),
      const SizedBox(height: 14),
      _side(const ['genre', 'lang']),
      if (own)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: _putAllBack, child: const Text('Put back all of the file’s details'))),
        ),
    ];
  }

  Widget _side(List<String> keys) => roomy(context)
      ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 14, children: [for (final k in keys) _field(k)])
      : Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: [for (final k in keys) Expanded(child: _field(k))]);

  List<String> _notes(String k) {
    final e = _e!, f = e.fields[k]!, v = _text[k]!.text.trim(), file = inFile(e, k);
    if (_empty(k)) return const ['This can’t be empty'];
    if (k == 'year' && v == f.value && _moved) return const ['The other album keeps its own year. Type one to change it'];
    final t = [
      if (k == 'album' && v != f.value) 'Only this song moves to “$v”. To rename the whole album, edit it on its own page.',
      if (k == 'year' && v != f.value && e.albumSongs > 1 && !_moved) 'For all ${e.albumSongs} songs of the album',
      if (v == f.value && guessedFrom.contains(f.from) && v.isNotEmpty)
        f.from == 'name' ? 'From the file or folder name' : 'A guess, not in the file'
      else if (v != file && (file.isNotEmpty || !_online.contains(k)))
        'In the file: ${file.isEmpty ? 'empty' : file}',
    ];
    return t.isEmpty && k == 'artist' && !_online.contains(k) ? const ['Separate several artists with a semicolon'] : t;
  }

  bool _returns(String k) {
    final f = _e!.fields[k]!, v = _text[k]!.text.trim();
    return f.base.isNotEmpty && f.base != v && (f.from == 'you' || f.from == 'online' || v != f.value) && !(_all && f.plain == v);
  }

  Widget _field(String k) {
    final digits = _digits[k], found = _online.contains(k), empty = _empty(k), notes = _notes(k);
    final edge = empty ? const Color(0xFFFFB4AB) : foundColour;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: found || empty ? Border.all(color: edge, width: 1.5) : null,
        ),
        child: TextField(
          key: ValueKey(k),
          controller: _text[k],
          focusNode: _focus[k],
          enabled: !_busy,
          onChanged: (_) => _typed(k),
          keyboardType: digits == null ? TextInputType.text : TextInputType.number,
          textCapitalization: digits == null ? TextCapitalization.words : TextCapitalization.none,
          textInputAction: k == 'lang' ? TextInputAction.done : TextInputAction.next,
          inputFormatters: [
            if (digits != null) FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(digits ?? 300),
          ],
          decoration: boxed(songFields[k]!),
        ),
      ),
      if (found || notes.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 5, 8, 0),
          child: Text.rich(
            TextSpan(children: [
              if (found) TextSpan(text: notes.isEmpty ? 'Found online' : 'Found online\n', style: const TextStyle(color: foundColour, fontWeight: FontWeight.w500)),
              TextSpan(text: notes.join('\n')),
            ]),
            style: Type.second.copyWith(fontSize: 13, height: 1.35, color: empty ? edge : null),
          ),
        ),
      if (_returns(k))
        Semantics(
          label: 'Put back the file’s ${inWords([k])}',
          button: true,
          excludeSemantics: true,
          onTap: () => _putBack(k),
          child: TextButton(
            onPressed: () => _putBack(k),
            style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 14), minimumSize: const Size(48, 44)),
            child: Text(_e!.fields[k]!.base == _e!.fields[k]!.file && digits == null ? 'Put back the file’s' : 'Put back'),
          ),
        ),
    ]);
  }
}

class _Code extends StatelessWidget {
  const _Code(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(color: Shade.page, borderRadius: BorderRadius.circular(10)),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: SelectableText(text, style: const TextStyle(fontFamily: 'monospace', fontSize: 14, height: 1.5)),
        ),
      );
}
