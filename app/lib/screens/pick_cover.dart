import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/song_edit.dart';
import '../core/theme.dart';
import '../widgets/common.dart';
import '../widgets/cover.dart';
import '../widgets/requests.dart';
import 'find_online.dart';

/// What was chosen: a cover, or null for the one that was there before.
typedef PickedCover = ({Pic? pic, String how});

const _pictures = MethodChannel('app.grooly/picture');

/// A cover for the form of one song: a picture from this phone, one found online, or the file's own.
class PickCoverScreen extends ConsumerStatefulWidget {
  const PickCoverScreen({super.key, required this.edit, required this.album, required this.artist, required this.pic, required this.onAllowed});
  final SongEdit edit;
  final String album, artist;
  final Pic? pic;
  final VoidCallback onAllowed;

  @override
  ConsumerState<PickCoverScreen> createState() => _PickCoverScreenState();
}

class _PickCoverScreenState extends ConsumerState<PickCoverScreen> {
  late final _album = TextEditingController(text: _bare(widget.album));
  late final _artist = TextEditingController(
      text: RegExp(r'^various artists$', caseSensitive: false).hasMatch(widget.artist.trim()) ? '' : widget.artist.split(';').first.trim());
  late var _allowed = widget.edit.covers;
  List<CoverHit>? _found;
  final _gone = <String>{};
  var _looking = false, _sending = false, _turn = 0;
  String? _error, _refused;

  /// Without what stands in brackets, which the archive often does not know.
  static String _bare(String album) {
    final s = album.replaceAll(RegExp(r'\([^()]*\)|\[[^\[\]]*\]'), '').trim();
    return s.isEmpty ? album : s;
  }

  @override
  void initState() {
    super.initState();
    if (_allowed) _look();
  }

  @override
  void dispose() {
    _turn++;
    _album.dispose();
    _artist.dispose();
    super.dispose();
  }

  Future<void> _look() async {
    if (_album.text.trim().isEmpty) return;
    final mine = ++_turn;
    setState(() {
      _looking = true;
      _error = _found = null;
      _gone.clear();
    });
    try {
      final l = await ref.read(appProvider).api.findCovers(_album.text.trim(), _artist.text.trim());
      if (mounted && mine == _turn) setState(() => _found = l);
    } on Exception catch (e) {
      if (mounted && mine == _turn) setState(() => _error = '$e');
    } finally {
      if (mounted && mine == _turn) setState(() => _looking = false);
    }
  }

  Future<void> _allow() async {
    try {
      await ref.read(appProvider).api.allowOnline(covers: true);
      widget.onAllowed();
      if (!mounted) return;
      setState(() => _allowed = true);
      await _look();
    } on Exception catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _send() async {
    setState(() {
      _sending = true;
      _refused = null;
    });
    try {
      final bytes = await _pictures.invokeMethod<Uint8List>('pick');
      if (bytes == null) return;
      final id = await ref.read(appProvider).api.sendPicture(bytes);
      if (mounted) _done(Pic.sent(id, bytes), 'chosen by you');
    } on PlatformException catch (e) {
      if (mounted) setState(() => _refused = e.message);
    } on MissingPluginException {
      if (mounted) setState(() => _refused = 'No app on this phone can show pictures.');
    } on Exception catch (e) {
      if (mounted) setState(() => _refused = '$e');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _done(Pic? pic, String how) => Navigator.pop<PickedCover>(context, (pic: pic, how: how));

  @override
  Widget build(BuildContext context) {
    final e = widget.edit, pic = widget.pic;
    final chosen = e.cover == 'chosen' || e.cover == 'online';
    final given = pic != null ? !pic.ofFile : chosen, inFile = e.files.any((f) => f.width > 0);
    final left = [for (final x in _found ?? const <CoverHit>[]) if (!_gone.contains(x.id)) x];
    Widget field(TextEditingController c, String label, String key, {bool last = false}) => TextField(
          key: ValueKey(key),
          controller: c,
          textCapitalization: TextCapitalization.words,
          textInputAction: last ? TextInputAction.search : TextInputAction.next,
          onSubmitted: last ? (_) => _look() : null,
          inputFormatters: [LengthLimitingTextInputFormatter(200)],
          decoration: boxed(label),
        );
    return Scaffold(
      appBar: sheetBar(context, 'Cover', onClose: () => Navigator.pop(context)),
      body: SafeArea(
        child: CustomScrollView(keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
            sliver: SliverToBoxAdapter(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Wrap(spacing: 10, runSpacing: 2, children: [
                  Pill(_sending ? 'Reading…' : 'Choose from this phone', icon: Icons.photo_library_outlined, onTap: _sending ? null : _send),
                  if (given)
                    Pill(
                      inFile ? 'Use the file’s cover' : 'Remove the cover',
                      icon: inFile ? Icons.audio_file_outlined : Icons.hide_image_outlined,
                      onTap: () => _done(chosen ? const Pic.file() : null, 'from the file'),
                    ),
                ]),
                if (_refused != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Semantics(liveRegion: true, child: Text(_refused!, style: const TextStyle(color: warnColour, height: 1.4))),
                  ),
                const SizedBox(height: 20),
                Semantics(header: true, child: Text(_allowed ? 'Or choose one found online' : 'Covers from online', style: Type.section)),
                const SizedBox(height: 12),
                if (!_allowed) ...[
                  Text(
                    'Finding covers online is off on this server. If you switch it on, Grooly also looks for covers of albums that have none.',
                    style: Type.second.copyWith(height: 1.45),
                  ),
                  const SizedBox(height: 10),
                  Align(alignment: Alignment.centerLeft, child: Pill('Switch it on', on: true, onTap: _allow)),
                ] else ...[
                  field(_album, 'Album', 'cover album'),
                  const SizedBox(height: 12),
                  field(_artist, 'Artist', 'cover artist', last: true),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Pill('Search', icon: Icons.search_rounded, onTap: () {
                      FocusManager.instance.primaryFocus?.unfocus();
                      _look();
                    }),
                  ),
                  const SizedBox(height: 12),
                  if (_looking) const Busy(),
                  if (_found != null && left.isEmpty && !_looking)
                    const Text('No cover found. Try a shorter name, or leave the artist empty.', style: Type.second),
                ],
                if (_error != null) Semantics(liveRegion: true, child: Text(_error!, style: const TextStyle(color: warnColour, height: 1.4))),
              ]),
            ),
          ),
          if (_allowed && left.isNotEmpty)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              sliver: SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 200,
                  mainAxisSpacing: 14,
                  crossAxisSpacing: 14,
                  mainAxisExtent: _tall(context),
                ),
                itemCount: left.length,
                itemBuilder: (_, i) => _cover(left[i]),
              ),
            ),
          if (_allowed)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              sliver: SliverToBoxAdapter(
                child: Text('Only these two names are sent, to MusicBrainz. The pictures come from the Cover Art Archive.',
                    style: Type.second.copyWith(fontSize: 13, height: 1.4)),
              ),
            ),
        ]),
      ),
    );
  }

  /// A picture as wide as its column, with three lines below.
  double _tall(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width - MediaQuery.paddingOf(context).horizontal - 40;
    final columns = (width / (200 + 14)).ceil();
    return (width - 14 * (columns - 1)) / columns + 8 + MediaQuery.textScalerOf(context).scale(1) * 62;
  }

  Widget _cover(CoverHit x) => Semantics(
        button: true,
        label: 'Use the cover of ${[x.title, x.artist, if (x.year > 0) '${x.year}'].join(', ')}',
        excludeSemantics: true,
        onTap: () => _done(Pic.found(x.id), 'chosen by you'),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => _done(Pic.found(x.id), 'chosen by you'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            FoundCover(x.id, radius: 8, onGone: () {
              if (mounted && !_gone.contains(x.id)) setState(() => _gone.add(x.id));
            }),
            const SizedBox(height: 6),
            Text(x.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: Type.title.copyWith(fontSize: 14, height: 1.3)),
            Text([x.artist, if (x.year > 0) '${x.year}'].where((s) => s.isNotEmpty).join(', '), maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.second.copyWith(fontSize: 13)),
          ]),
        ),
      );
}

/// A field whose label stays inside the box, clear of the field above.
InputDecoration boxed(String label) => InputDecoration(
      border: const UnderlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(14)), borderSide: BorderSide.none),
      focusedBorder: const UnderlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(14)),
        borderSide: BorderSide(color: Colors.white70, width: 2),
      ),
      contentPadding: const EdgeInsets.fromLTRB(16, 9, 16, 10),
      labelText: label,
    );
