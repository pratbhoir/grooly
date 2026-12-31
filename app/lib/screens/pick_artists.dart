import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../widgets/common.dart';
import '../widgets/cover.dart';

/// What was changed, and how many artists are favourites now.
typedef PickedArtists = ({List<String> on, List<String> off, int count});

/// Chooses favourite artists from the ones in the library.
class PickArtistsScreen extends ConsumerStatefulWidget {
  const PickArtistsScreen({super.key});
  @override
  ConsumerState<PickArtistsScreen> createState() => _PickArtistsScreenState();
}

class _PickArtistsScreenState extends ConsumerState<PickArtistsScreen> {
  static const _step = 60;
  final _find = TextEditingController();
  Timer? _soon;
  var _list = const <Artist>[];
  Set<String>? _was;
  var _on = <String>{};
  var _end = true, _busy = true, _saving = false;
  String _error = '';
  int _turn = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  @override
  void dispose() {
    _soon?.cancel();
    _find.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    unawaited(_load());
    try {
      final liked = {for (final a in await ref.read(appProvider).api.likedArtists()) a.id};
      if (mounted) {
        setState(() {
          _was = liked;
          _on = {...liked};
        });
      }
    } on Exception catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _load({bool more = false}) async {
    final turn = ++_turn, find = _find.text.trim();
    setState(() => _busy = true);
    try {
      final l = await ref.read(appProvider).api.someArtists(find: find, skip: more ? _list.length : 0, limit: _step);
      if (!mounted || turn != _turn) return;
      setState(() {
        final have = {if (more) for (final a in _list) a.id};
        _list = [if (more) ..._list, for (final a in l) if (have.add(a.id)) a];
        _end = find.isNotEmpty || l.length < _step;
        _busy = false;
        _error = '';
      });
    } on Exception catch (e) {
      if (mounted && turn == _turn) {
        setState(() {
          _busy = false;
          _error = '$e';
        });
      }
    }
  }

  void _typed() {
    _soon?.cancel();
    _soon = Timer(const Duration(milliseconds: 250), () => unawaited(_load()));
  }

  Future<void> _save() async {
    final was = _was;
    if (was == null) return;
    final on = _on.difference(was).toList(), off = was.difference(_on).toList();
    if (on.isEmpty && off.isEmpty) return Navigator.of(context).pop();
    setState(() => _saving = true);
    try {
      await ref.read(appProvider).likeArtists(on, off);
      if (mounted) Navigator.of(context).pop((on: on, off: off, count: _on.length));
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      say(context, '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Shade.page,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(onPressed: () => Navigator.of(context).pop(), tooltip: 'Close', icon: const Icon(Icons.close_rounded)),
        title: const Text('Artists you like', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
      ),
      body: SafeArea(
        top: false,
        child: Column(children: [
          Expanded(
            child: NotificationListener<ScrollNotification>(
              onNotification: (n) {
                if (!_end && !_busy && _error.isEmpty && n.metrics.extentAfter < 500) unawaited(_load(more: true));
                return false;
              },
              child: CustomScrollView(
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(gutter, 4, gutter, 12),
                    sliver: SliverToBoxAdapter(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 14, children: [
                        Text('They become your favourites, and Grooly makes a first list from them. You can change this at any time.',
                            style: Type.second.copyWith(fontSize: 15, height: 21 / 15)),
                        TextField(
                          controller: _find,
                          onChanged: (_) => _typed(),
                          textInputAction: TextInputAction.search,
                          autocorrect: false,
                          style: const TextStyle(fontSize: 16),
                          decoration: const InputDecoration(
                            hintText: 'Find an artist',
                            prefixIcon: Icon(Icons.search_rounded, color: Shade.soft),
                          ),
                        ),
                      ]),
                    ),
                  ),
                  if (_error.isNotEmpty)
                    SliverToBoxAdapter(
                      child: Message(
                        icon: Icons.cloud_off_rounded,
                        title: 'That didn\'t work',
                        text: _error,
                        action: 'Try again',
                        onAction: () {
                          setState(() => _error = '');
                          _was == null ? _open() : _load();
                        },
                      ),
                    )
                  else if (_list.isEmpty && !_busy)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Text(_find.text.trim().isEmpty ? 'There are no artists here yet.' : 'No artist here has that name.',
                            textAlign: TextAlign.center, style: Type.second.copyWith(fontSize: 15)),
                      ),
                    ),
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    sliver: SliverGrid.builder(
                      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent: scale > 1.3 ? 200 : 136,
                        mainAxisExtent: 118 + 40 * scale,
                        mainAxisSpacing: 4,
                        crossAxisSpacing: 4,
                      ),
                      itemCount: _list.length,
                      itemBuilder: (_, i) => _Face(
                        _list[i],
                        on: _on.contains(_list[i].id),
                        onTap: _was == null || _saving
                            ? null
                            : () => setState(() => _on.remove(_list[i].id) || _on.add(_list[i].id)),
                      ),
                    ),
                  ),
                  SliverToBoxAdapter(child: SizedBox(height: 88, child: _busy ? const Busy() : null)),
                ],
              ),
            ),
          ),
          DecoratedBox(
            decoration: const BoxDecoration(color: Shade.bar),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(gutter, 10, gutter, 10),
              child: Row(children: [
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(_on.isEmpty ? 'None chosen yet' : '${_on.length} chosen', style: Type.title),
                  ),
                ),
                FilledButton(onPressed: _was == null || _saving ? null : _save, child: Text(_saving ? 'Saving' : 'Save')),
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}

class _Face extends StatelessWidget {
  const _Face(this.artist, {required this.on, required this.onTap});
  final Artist artist;
  final bool on;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: on,
        label: artist.name,
        excludeSemantics: true,
        onTap: onTap,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
            child: Column(children: [
              SizedBox.square(
                dimension: 100,
                child: Stack(children: [
                  Positioned.fill(
                    child: AnimatedContainer(
                      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 160),
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: on ? Shade.text : Colors.transparent, width: 3),
                      ),
                      child: ArtistPhoto(image: artist.image, name: artist.name, id: artist.id, size: 82),
                    ),
                  ),
                  if (on)
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: Shade.text,
                          shape: BoxShape.circle,
                          border: Border.all(color: Shade.page, width: 3),
                        ),
                        child: const Icon(Icons.check_rounded, size: 18, color: Shade.onWhite),
                      ),
                    ),
                ]),
              ),
              const SizedBox(height: 6),
              Flexible(
                child: Text(artist.name, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: Type.title),
              ),
            ]),
          ),
        ),
      );
}
