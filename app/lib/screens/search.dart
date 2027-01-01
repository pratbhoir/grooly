import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/models.dart';
import '../core/phone.dart';
import '../core/theme.dart';
import '../nav.dart';
import '../player/player.dart';
import '../widgets/common.dart';
import '../widgets/cover.dart';
import '../widgets/download.dart';
import '../widgets/rows.dart';

/// Results for one query and type. An empty type means everything.
final _resultsProvider = FutureProvider.autoDispose.family<Object, (String, String)>((ref, key) async {
  final app = ref.watch(appProvider);
  ref.watch(libraryProvider);
  ref.watch(reachableProvider);
  final (q, type) = key;
  if (type == 'phone') return <Object>[];
  if (!app.reachable.value) {
    // Away from home, search what is on the phone.
    final words = q.toLowerCase().split(RegExp(r'\s+'));
    return <Object>[
      for (final s in app.downloads.value.done)
        if (words.every('${s.track.title} ${s.track.artistLine} ${s.track.album}'.toLowerCase().contains)) s.track,
    ];
  }
  return type.isEmpty ? await app.api.search(q) : await app.api.searchType(q, type);
});

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});
  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  Timer? _wait;
  var _query = '', _type = '';

  @override
  void dispose() {
    _wait?.cancel();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _typed(String v) {
    _wait?.cancel();
    // Clearing is immediate. Typing waits a moment, so each letter is not a request.
    if (v.trim().isEmpty) {
      setState(() {
        _query = '';
        _type = '';
      });
    } else {
      _wait = Timer(const Duration(milliseconds: 280), () => setState(() => _query = v.trim()));
    }
  }

  void _use(String q) {
    _wait?.cancel();
    _text.text = q;
    _focus.unfocus();
    ref.read(appProvider).settings.remember(q);
    setState(() => _query = q);
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: _query.isEmpty,
        onPopInvokedWithResult: (popped, _) {
          if (popped) return;
          _text.clear();
          _typed('');
        },
        child: SafeArea(
          bottom: false,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (_query.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(gutter, 10, gutter, 4),
                child: Semantics(header: true, child: const Text('Search', style: Type.page)),
              ),
            Padding(
              // Keeps the text box, and so the keyboard, when the title above it comes and goes.
              key: const ValueKey('box'),
              padding: const EdgeInsets.fromLTRB(gutter, 8, gutter, 8),
              child: TextField(
                controller: _text,
                focusNode: _focus,
                onChanged: _typed,
                onSubmitted: (v) {
                  if (v.trim().isNotEmpty) _use(v.trim());
                },
                textInputAction: TextInputAction.search,
                autocorrect: false,
                style: const TextStyle(fontSize: 16),
                decoration: InputDecoration(
                  hintText: 'Songs, albums, artists',
                  prefixIcon: const Icon(Icons.search_rounded, color: Shade.soft),
                  suffixIcon: ListenableBuilder(
                    listenable: _text,
                    builder: (_, _) => _text.text.isEmpty
                        ? const SizedBox.shrink()
                        : IconButton(
                            onPressed: () {
                              _text.clear();
                              _typed('');
                              _focus.requestFocus();
                            },
                            tooltip: 'Clear',
                            icon: const Icon(Icons.close_rounded),
                          ),
                  ),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(28), borderSide: BorderSide.none),
                  focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(28), borderSide: BorderSide.none),
                ),
              ),
            ),
            Expanded(
              child: _query.isEmpty
                  ? _Start(onUse: _use)
                  : _Results(
                      query: _query,
                      type: _type,
                      onType: (t) => setState(() => _type = t),
                      onOpen: () => ref.read(appProvider).settings.remember(_query),
                    ),
            ),
          ]),
        ),
      );
}

class _Start extends ConsumerWidget {
  const _Start({required this.onUse});
  final ValueChanged<String> onUse;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recent = ref.watch(settingsProvider.select((s) => s.recent));
    final settings = ref.watch(appProvider).settings;
    final folders = ref.watch(folderProvider('')).value?.folders ?? const <Folder>[];
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        if (recent.isNotEmpty) ...[
          SectionTitle(
            'Recent',
            top: 8,
            action: 'Clear',
            onAction: () => settings.change((s) => s.copyWith(recent: [])),
          ),
          for (final q in recent)
            InkWell(
              onTap: () => onUse(q),
              child: Padding(
                padding: const EdgeInsets.only(left: gutter, right: 4),
                child: Row(children: [
                  const Icon(Icons.history_rounded, color: Shade.soft, size: 22),
                  const SizedBox(width: 16),
                  Expanded(child: Text(q, maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.title)),
                  IconButton(
                    onPressed: () => settings.change((s) => s.copyWith(recent: [...s.recent]..remove(q))),
                    tooltip: 'Remove $q',
                    icon: const Icon(Icons.close_rounded, size: 20, color: Shade.soft),
                  ),
                ]),
              ),
            ),
        ],
        if (folders.isNotEmpty) ...[
          const SectionTitle('Your folders', top: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: gutter),
            child: LayoutBuilder(
              builder: (_, c) => Wrap(spacing: 10, runSpacing: 10, children: [
                for (final f in folders.take(12)) _FolderTile(f, (c.maxWidth - 10) / 2),
              ]),
            ),
          ),
        ],
        if (recent.isEmpty && folders.isEmpty)
          const Message(
            icon: Icons.search_rounded,
            title: 'Find your music',
            text: 'Search by song, album or artist. Small spelling mistakes are fine.',
          ),
      ],
    );
  }
}

class _FolderTile extends StatelessWidget {
  const _FolderTile(this.folder, this.width);
  final Folder folder;
  final double width;

  @override
  Widget build(BuildContext context) {
    final hue = (folder.name.codeUnits.fold(11, (a, c) => (a * 31 + c) & 0xffffff) % 360).toDouble();
    return Material(
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      color: Colors.transparent,
      child: GradientInk(
        colors: [HSLColor.fromAHSL(1, hue, .34, .28).toColor(), HSLColor.fromAHSL(1, (hue + 30) % 360, .36, .16).toColor()],
        child: InkWell(
          onTap: () => openFolder(context, folder.path),
          onLongPress: () => showFolderMenu(context, folder),
          child: Container(
            width: width,
            constraints: const BoxConstraints(minHeight: 88),
            padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 14, children: [
              Text(folder.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
              Text(plural(folder.trackCount, 'song'), style: const TextStyle(fontSize: 14, color: Color(0xFFE4E4E4))),
            ]),
          ),
        ),
      ),
    );
  }
}

/// A gradient that ink splashes still show on.
class GradientInk extends StatelessWidget {
  const GradientInk({super.key, required this.colors, required this.child});
  final List<Color> colors;
  final Widget child;
  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colors),
        ),
        child: Material(type: MaterialType.transparency, child: child),
      );
}

class _Results extends ConsumerWidget {
  const _Results({required this.query, required this.type, required this.onType, required this.onOpen});
  final String query, type;
  final ValueChanged<String> onType;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final away = !ref.watch(reachableProvider);
    final results = ref.watch(_resultsProvider((query, type)));
    final songs = ref.watch(phoneSongsProvider);
    final phone = type.isEmpty || type == 'phone' ? searchPhone(songs, query) : const <Track>[];
    final source = PlaySource('search:$query', 'search', query);

    List<Widget> rows(List<Object> items) {
      final tracks = items.whereType<Track>().toList();
      return [
        for (final i in items)
          ObjectRow(i, onTrack: (t) {
            onOpen();
            playFrom(ref, tracks, t, source);
          }),
      ];
    }

    Widget none() => Message(
          icon: Icons.search_off_rounded,
          title: 'Nothing found for "$query"',
          text: away ? 'Only music on this phone can be searched right now.' : 'Check the spelling, or try fewer words.',
        );

    // The phone's own songs come after the server's, and need no server.
    Widget withPhone(Widget? found) {
      if (found == null && phone.isEmpty) return none();
      return Column(children: [
        ?found,
        if (phone.isNotEmpty && type.isEmpty)
          SectionTitle('On this phone', top: 10, onMore: phone.length > 5 ? () => onType('phone') : null),
        if (type == 'phone') const SizedBox(height: 6),
        for (final t in type == 'phone' ? phone.take(200) : phone.take(5))
          TrackRow(t, onTap: () {
            onOpen();
            playFrom(ref, phone, t, source);
          }),
      ]);
    }

    return Listener(
      onPointerDown: (_) => FocusScope.of(context).unfocus(),
      child: Column(children: [
        if (!away)
          PillStrip([
            for (final (t, name) in const [('', 'All'), ('tracks', 'Songs'), ('albums', 'Albums'), ('artists', 'Artists'), ('phone', 'On this phone')])
              if (t != 'phone' || songs.isNotEmpty) Pill(name, on: type == t, onTap: () => onType(t)),
          ]),
        Expanded(
          child: SingleChildScrollView(
            key: ValueKey((query, type)),
            padding: const EdgeInsets.only(bottom: 24),
            child: Loaded<Object>(
              results,
              onRetry: () => ref.invalidate(_resultsProvider((query, type))),
              data: (r) => switch (r) {
                final TopResults t => withPhone(t.isEmpty
                    ? null
                    : Column(children: [
                        const SizedBox(height: 8),
                        if (t.instead.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(gutter, 4, gutter, 8),
                            child: Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: Text('Showing results for "${t.instead}"', style: Type.second),
                            ),
                          ),
                        if (t.top case final top?) _Top(top, onOpen, (x) => ref.read(appProvider).player.playAll([x], source)),
                        if (t.tracks.isNotEmpty) const SectionTitle('Songs', top: 10),
                        ...rows(t.tracks),
                        if (t.artists.isNotEmpty) const SectionTitle('Artists', top: 10),
                        ...rows(t.artists.take(4).toList()),
                        if (t.albums.isNotEmpty) const SectionTitle('Albums', top: 10),
                        ...rows(t.albums),
                      ])),
                final List<Object> l => withPhone(l.isEmpty ? null : Column(children: [const SizedBox(height: 6), ...rows(l)])),
                _ => none(),
              },
            ),
          ),
        ),
      ]),
    );
  }
}

/// The best match, lit by its own colours.
class _Top extends ConsumerWidget {
  const _Top(this.item, this.onOpen, this.onPlay);
  final Object item;
  final VoidCallback onOpen;
  final ValueChanged<Track> onPlay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (Widget art, String title, String sub, String id, String image) = switch (item) {
      final Track t => (
          Cover(image: t.image, albumId: t.albumId, size: 76, radius: 6),
          t.title,
          'Song, ${t.artistLine}',
          t.albumId,
          t.image
        ),
      final Album a => (
          Cover(image: a.image, albumId: a.id, size: 76, radius: 6),
          a.title,
          'Album, ${a.artistLine}',
          a.id,
          a.image
        ),
      final Artist a => (
          ArtistPhoto(image: a.image, name: a.name, id: a.id, size: 76),
          a.name,
          a.trackCount > 0 ? 'Artist, ${plural(a.trackCount, 'song')}' : 'Artist',
          '',
          ''
        ),
      _ => (const SizedBox(), '', '', '', ''),
    };
    final tint = id.isEmpty ? null : ref.watch(tintProvider((id, image))).value;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: gutter),
      child: Material(
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        color: Shade.bar,
        child: GradientInk(
          colors: [tint?.main ?? Shade.raised, Shade.bar],
          child: InkWell(
            onTap: () {
              onOpen();
              switch (item) {
                case final Track t:
                  onPlay(t);
                case final Album a:
                  openAlbum(context, a.id);
                case final Artist a:
                  openArtist(context, a.id);
              }
            },
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(children: [
                art,
                const SizedBox(width: 16),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 3, children: [
                    Text(title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 20, height: 1.25, fontWeight: FontWeight.w700)),
                    Text(sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14, color: Color(0xFFD4CDD0))),
                  ]),
                ),
                Icon(item is Track ? Icons.play_arrow_rounded : Icons.chevron_right_rounded),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
