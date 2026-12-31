import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app.dart';
import '../core/models.dart';
import '../core/song_edit.dart';
import '../core/theme.dart';
import '../widgets/common.dart';
import '../widgets/cover.dart';
import '../widgets/requests.dart';
import '../widgets/track_menu.dart';

/// One song on a server from before [EditSongScreen].
Widget editSongPlainly(Track t) => EditSongsScreen(
      title: t.title,
      subtitle: t.artistLine,
      art: Cover(image: t.image, albumId: t.albumId, size: 54),
      load: (api) => api.editSong(t.id),
    );

/// Lets the owner correct what every song of an album is called.
void editAlbum(BuildContext context, Album a) => _open(
      context,
      EditSongsScreen(
        title: a.title,
        subtitle: a.artistLine,
        art: Cover(image: a.image, albumId: a.id, size: 54),
        album: true,
        load: (api) => api.editAlbum(a.id),
      ),
    );

void _open(BuildContext context, Widget page) =>
    Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => page));

const _labels = {
  'title': 'Title',
  'artist': 'Artists',
  'album': 'Album',
  'albumArtist': 'Album artist',
  'year': 'Year',
  'no': 'Track',
  'disc': 'Disc',
  'genre': 'Genre',
  'lang': 'Language',
};
const _digits = {'year': 4, 'no': 3, 'disc': 2};

/// Only the fields that are changed are saved.
class EditSongsScreen extends ConsumerStatefulWidget {
  const EditSongsScreen({
    super.key,
    required this.title,
    required this.subtitle,
    required this.art,
    required this.load,
    this.album = false,
  });
  final String title, subtitle;
  final Widget art;
  final bool album;
  final Future<Editing> Function(Api) load;

  @override
  ConsumerState<EditSongsScreen> createState() => _EditSongsScreenState();
}

class _EditSongsScreenState extends ConsumerState<EditSongsScreen> {
  late final _keys = [for (final k in _labels.keys) if (!widget.album || !_digits.keys.skip(1).contains(k) && k != 'title') k];
  late final _text = {for (final k in _keys) k: TextEditingController()..addListener(_typed)};
  Editing? _was;
  String? _error;
  var _busy = false, _numbers = false;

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
    super.dispose();
  }

  void _typed() {
    if (mounted && _was != null) setState(() {});
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final e = await widget.load(ref.read(appProvider).api);
      if (!mounted) return;
      for (final k in _keys) {
        _text[k]!.text = e.values[k] ?? '';
      }
      setState(() => _was = e);
    } on Exception catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Map<String, String> get _set => {
        for (final k in _keys)
          if (_text[k]!.text.trim() != (_was?.values[k] ?? '')) k: _text[k]!.text.trim(),
      };

  /// What is wrong with a field, before the server is asked.
  String? _wrong(String k) =>
      (k == 'title' || k == 'album') && _set[k] == '' ? 'This can’t be empty' : null;

  Future<void> _save() async {
    final was = _was!, set = _set;
    if (_busy || set.isEmpty && !_numbers || _keys.any((k) => _wrong(k) != null)) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    final app = ref.read(appProvider), router = GoRouter.of(context);
    final nav = Navigator.of(context, rootNavigator: true);
    try {
      final done = await app.api.edit(was.ids, set, numbers: _numbers);
      final now = await app.namesChanged(was.ids);
      if (!mounted) return;
      nav.pop();
      if (!nav.mounted) return;
      if (done.id != '0') {
        say(nav.context, 'Changed ${plural(done.songs, 'song')}', action: 'Undo', seconds: 8, onAction: () async {
          try {
            final left = await app.api.undoEdit(done.id);
            final back = await app.namesChanged(was.ids);
            if (nav.mounted) say(nav.context, undoneText(left));
            await followAlbum(router, app, back);
          } on Exception catch (e) {
            if (nav.mounted) say(nav.context, 'Not undone. $e');
          }
        });
      }
      await followAlbum(router, app, now);
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '$e';
      });
    }
  }

  Future<void> _leave() async {
    if (await sure(context, title: 'Discard your changes?', text: 'What you typed is not saved yet.', button: 'Discard') && mounted) {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final was = _was, set = was == null ? const <String, String>{} : _set;
    final changed = set.isNotEmpty || _numbers;
    final ready = changed && !_busy && !_keys.any((k) => _wrong(k) != null);
    final heading = widget.album ? 'Edit album' : 'Edit song';
    return PopScope(
      canPop: !changed && !_busy,
      onPopInvokedWithResult: (gone, _) {
        if (!gone && !_busy) _leave();
      },
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: Shade.page,
          surfaceTintColor: Colors.transparent,
          leading: IconButton(
            onPressed: _busy ? null : () => Navigator.maybePop(context),
            tooltip: 'Close',
            icon: const Icon(Icons.close_rounded),
          ),
          titleSpacing: 4,
          title: Text(
            heading,
            textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.5),
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
          ),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: FilledButton(
                style: whiteButton.copyWith(minimumSize: const WidgetStatePropertyAll(Size(76, 40))),
                onPressed: ready ? _save : null,
                child: _busy
                    ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, semanticsLabel: 'Saving'))
                    : Text('Save', textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.5)),
              ),
            ),
          ],
        ),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              MenuHead(art: widget.art, title: widget.title, subtitle: widget.subtitle),
              const SizedBox(height: 20),
              if (was == null && _error == null) const Busy(),
              if (_error != null) ...[
                Semantics(liveRegion: true, child: Text(_error!, style: const TextStyle(color: warnColour, height: 1.4))),
                const SizedBox(height: 14),
              ],
              if (was == null && _error != null)
                Align(alignment: Alignment.centerLeft, child: Pill('Try again', on: true, onTap: _load)),
              if (was != null) ..._form(context, was, set),
            ]),
          ),
        ),
      ),
    );
  }

  List<Widget> _form(BuildContext context, Editing was, Map<String, String> set) => [
        if (widget.album) ...[
          Text('This changes all ${plural(was.ids.length, 'song')}. Only the fields you change are saved.', style: Type.second),
          const SizedBox(height: 16),
        ],
        if (!widget.album) ...[_field('title'), const SizedBox(height: 14)],
        _field('artist', help: 'Separate several artists with a semicolon'),
        const SizedBox(height: 14),
        _field('album'),
        if (set['album'] case final String to when to.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: DecoratedBox(
              decoration: BoxDecoration(color: const Color(0xFF3A3020), borderRadius: BorderRadius.circular(12)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Text(
                  widget.album
                      ? 'If this artist already has an album called “$to”, these songs join it. Favourites and playlists keep them.'
                      : 'Only this song moves to “$to”. To rename the whole album, edit it on its own page.',
                  style: const TextStyle(fontSize: 13, height: 1.4),
                ),
              ),
            ),
          ),
        const SizedBox(height: 14),
        _field('albumArtist'),
        const SizedBox(height: 14),
        _side(context, [for (final k in ['year', 'no', 'disc']) if (_keys.contains(k)) k]),
        const SizedBox(height: 14),
        _side(context, const ['genre', 'lang']),
        if (widget.album) ...[
          const SizedBox(height: 8),
          CheckboxListTile(
            value: _numbers,
            onChanged: _busy ? null : (v) => setState(() => _numbers = v ?? false),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('Number the tracks from their file names', style: TextStyle(fontSize: 15)),
          ),
        ],
        const SizedBox(height: 16),
        Text('What you save here stays, also after a rescan. Your music files are not changed.',
            style: Type.second.copyWith(fontSize: 13, height: 1.4)),
      ];

  Widget _side(BuildContext context, List<String> keys) => roomy(context)
      ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 14, children: [for (final k in keys) _field(k)])
      : Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: [for (final k in keys) Expanded(child: _field(k))]);

  Widget _field(String k, {String? help}) {
    final was = _was!, digits = _digits[k], file = was.files[k] ?? '';
    final differs = was.mixed.contains(k);
    return TextField(
      key: ValueKey(k),
      controller: _text[k],
      enabled: !_busy,
      keyboardType: digits == null ? TextInputType.text : TextInputType.number,
      textCapitalization: digits == null ? TextCapitalization.words : TextCapitalization.none,
      textInputAction: k == 'lang' ? TextInputAction.done : TextInputAction.next,
      inputFormatters: [
        if (digits != null) FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(digits ?? 300),
      ],
      decoration: InputDecoration(
        // The label stays inside the box, clear of the field above.
        border: const UnderlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(14)), borderSide: BorderSide.none),
        focusedBorder: const UnderlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(14)),
          borderSide: BorderSide(color: Colors.white70, width: 2),
        ),
        contentPadding: const EdgeInsets.fromLTRB(16, 9, 16, 10),
        labelText: _labels[k],
        hintText: differs ? (digits == null ? 'Differs between songs' : 'Differs') : null,
        floatingLabelBehavior: differs ? FloatingLabelBehavior.always : null,
        errorText: _wrong(k),
        helperText: file.isNotEmpty && file != was.values[k] ? 'In the file: $file' : help,
        helperMaxLines: 3,
        errorMaxLines: 3,
      ),
    );
  }
}

/// An album whose songs all went to another one is gone. Its page then shows where they are.
Future<void> followAlbum(GoRouter router, App app, List<Track> now) async {
  final path = router.state.uri.path;
  final id = RegExp(r'/album/([^/]+)$').firstMatch(path)?.group(1);
  if (id == null || now.isEmpty || now.any((t) => t.albumId == id)) return;
  try {
    await app.api.album(id);
  } on ServerSaid catch (e) {
    if (e.status == 404 && router.state.uri.path == path) {
      router.pushReplacement(path.replaceFirst(RegExp(r'[^/]+$'), now.first.albumId)).ignore();
    }
  } on Unreachable {
    // The page says so itself.
  }
}
