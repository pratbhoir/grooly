import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/models.dart';
import '../core/requests.dart';
import '../core/theme.dart';
import '../nav.dart';
import '../widgets/common.dart';
import '../widgets/cover.dart';
import '../widgets/page.dart';
import '../widgets/requests.dart';
import '../widgets/track_menu.dart';

/// Ask for music with a link or a list, and see what became of earlier requests.
/// The owner answers everyone's here too.
class RequestsScreen extends ConsumerStatefulWidget {
  const RequestsScreen({super.key, this.text = '', this.turn = ''});

  /// Shared from another app.
  final String text;

  /// Another one each time something is shared, so the same link counts again.
  final String turn;

  @override
  ConsumerState<RequestsScreen> createState() => _RequestsScreenState();
}

class _RequestsScreenState extends ConsumerState<RequestsScreen> with Refreshing {
  late final App _app = ref.read(appProvider);
  late final _text = TextEditingController(text: widget.text);
  final _name = TextEditingController(), _note = TextEditingController();
  final _top = GlobalKey();
  Look? _look;

  /// The artist whose album is open, to go back to.
  Look? _before;
  var _busy = false, _playlist = true, _follow = false, _all = false;
  String? _error;
  var _group = WishGroup.open;
  var _most = 20;

  @override
  Duration get pace {
    // Files arrive while the page is open.
    if (ref.read(fetchingProvider).value?.lively ?? false) return const Duration(seconds: 2);
    final coming = ref.read(wishesProvider).value?.mine.any((w) => w.waiting > 0 && !w.held) ?? false;
    return Duration(seconds: coming ? 5 : 15);
  }

  @override
  void refresh() {
    if (!ref.read(wishesProvider).isLoading) ref.invalidate(wishesProvider);
    if (!ref.read(fetchingProvider).isLoading) ref.invalidate(fetchingProvider);
  }

  @override
  void initState() {
    super.initState();
    if (widget.text.trim().isNotEmpty) unawaited(_find());
  }

  @override
  void didUpdateWidget(RequestsScreen old) {
    super.didUpdateWidget(old);
    if (old.text == widget.text && old.turn == widget.turn || widget.text.trim().isEmpty) return;
    _text.text = widget.text;
    WidgetsBinding.instance.addPostFrameCallback((_) => _find());
  }

  @override
  void dispose() {
    _text.dispose();
    _name.dispose();
    _note.dispose();
    super.dispose();
  }

  /// Reads what is typed, or a [release] of the artist on the page.
  Future<void> _find([Release? release]) async {
    final text = release?.link ?? _text.text.trim();
    if (text.isEmpty || _busy) return;
    final from = release == null ? null : _look;
    if (from != null) _toTop();
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _busy = true;
      _error = null;
      _look = null;
      _before = from;
      _all = false;
    });
    try {
      final l = await _app.api.look(text);
      if (!mounted) return;
      _show(l);
    } on Exception catch (e) {
      _error = '$e';
    }
    if (mounted) setState(() => _busy = false);
  }

  /// An album is opened from far down the page, and what it holds is shown at the top.
  void _toTop() {
    final at = _top.currentContext;
    if (at != null) Scrollable.of(at).position.jumpTo(0);
  }

  void _show(Look l) {
    _look = l;
    _playlist = l.many;
    _follow = false;
    _note.clear();
    _name.text = l.name;
  }

  void _back() {
    final l = _before;
    if (l == null || _busy) return;
    setState(() {
      _before = null;
      _error = null;
      _all = false;
      _show(l);
    });
  }

  Future<void> _paste() async {
    final t = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim() ?? '';
    if (!mounted) return;
    if (t.isEmpty) return say(context, 'There is nothing to paste. Copy a link first');
    _text.text = t;
    await _find();
  }

  Future<void> _send(Look l) async {
    setState(() => _busy = true);
    try {
      final name = _name.text.trim();
      final w = await _app.api.wish(l, name: name.isEmpty ? 'My list' : name, playlist: _playlist, note: _note.text.trim(), follow: _follow);
      if (!mounted) return;
      ref.invalidate(wishesProvider);
      if (w.playlist.isNotEmpty) _app.lists.value++;
      setState(() {
        _look = _before = null;
        _text.clear();
        _group = WishGroup.open;
      });
      // The message stays longer than this page may, so it opens things from the app itself.
      final top = Navigator.of(context, rootNavigator: true).context;
      say(
        context,
        switch (w.state) {
          'ready' => 'Your playlist is ready',
          'asked' => 'Asked. The owner will look at it',
          _ when w.waiting > 0 => 'Approved. ${plural(w.waiting, 'song')} will be downloaded',
          _ => 'Approved. Songs join when their files are here',
        },
        action: w.playlist.isEmpty && !w.full ? null : 'Open',
        onAction: () {
          if (!top.mounted) return;
          w.playlist.isNotEmpty && (w.state == 'ready' || !w.full)
              ? openPlaylist(top, w.playlist, fromPlayer: true)
              : openRequest(top, w.id, fromPlayer: true);
        },
      );
    } on Exception catch (e) {
      if (mounted) say(context, 'Not sent. $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final wishes = ref.watch(wishesProvider);
    final away = !ref.watch(reachableProvider);
    final w = wishes.value;
    return PopScope(
      canPop: _before == null,
      onPopInvokedWithResult: (gone, _) {
        if (!gone) _back();
      },
      child: ScrollingPage(title: 'Requests', slivers: [
      if (away)
        const SliverToBoxAdapter(
          child: Message(
            icon: Icons.cloud_off_rounded,
            title: 'Can\'t reach your server',
            text: 'Asking for music needs your server. Try again when you are connected to it.',
          ),
        )
      else ...[
        SliverToBoxAdapter(child: _ask()),
        if (_look case final l?)
          ..._result(l)
        else if (w != null && w.all.isNotEmpty)
          ..._requests(w.all, owner: w.owner),
        if (w == null && !wishes.isLoading)
          SliverToBoxAdapter(
            child: Loaded(wishes, onRetry: () => ref.invalidate(wishesProvider), data: (_) => const SizedBox()),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
    ]));
  }

  /// Everyone's requests for the owner, and their own for everybody else.
  List<Widget> _requests(List<Wish> all, {required bool owner}) {
    final fetching = owner ? ref.watch(fetchingProvider).value : null;
    final names = owner
        ? const {WishGroup.open: 'Open', WishGroup.ready: 'Ready', WishGroup.tracked: 'Tracked', WishGroup.rejected: 'Rejected', WishGroup.archive: 'Archive'}
        : const {WishGroup.open: 'Current', WishGroup.tracked: 'Tracked', WishGroup.rejected: 'Not approved', WishGroup.archive: 'Archive'};
    // Somebody who asked finds what is ready among the current ones.
    WishGroup of(Wish w) => !owner && groupOf(w) == WishGroup.ready ? WishGroup.open : groupOf(w);
    bool has(Wish w, WishGroup g) => g == WishGroup.tracked ? inTracked(w) : of(w) == g;
    final counts = {for (final g in names.keys) g: all.where((w) => has(w, g)).length};
    final list = [for (final w in all) if (has(w, _group)) w];
    return [
      SliverToBoxAdapter(child: SectionTitle(owner ? 'Everyone\'s requests' : 'Your requests')),
      if (fetching != null && fetching.on) SliverToBoxAdapter(child: _Downloading(fetching, all, onChanged: refresh)),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: PillStrip([
            for (final MapEntry(key: g, value: name) in names.entries)
              Pill('$name ${counts[g]}', on: g == _group, onTap: () => setState(() {
                    _group = g;
                    _most = 20;
                  })),
          ]),
        ),
      ),
      if (list.isEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(gutter, 12, gutter, 12),
            child: Text(
              switch (_group) {
                WishGroup.open => owner ? 'No request needs anything.' : 'Nothing is on its way.',
                WishGroup.ready => 'No finished requests.',
                WishGroup.tracked => 'No playlist is tracked. Switch it on when you ask for one, or later in the request.',
                WishGroup.rejected => 'Nothing was rejected.',
                WishGroup.archive => 'The archive is empty. Finished requests move here by themselves.',
              },
              style: Type.second.copyWith(fontSize: 15),
            ),
          ),
        ),
      SliverList.builder(
        itemCount: list.length < _most ? list.length : _most,
        itemBuilder: (_, i) => _WishCard(list[i], owner: owner, fetching: fetching, tracking: _group == WishGroup.tracked, key: ValueKey(list[i].id)),
      ),
      if (_group == WishGroup.archive && list.length > 1)
        SliverToBoxAdapter(
          child: Center(
            child: Pill('Empty the archive', icon: Icons.delete_outline_rounded, onTap: () => deleteWishes(context, list, owner: owner)),
          ),
        ),
      if (list.length > _most)
        SliverToBoxAdapter(
          child: TextButton(onPressed: () => setState(() => _most += 40), child: const Text('Show more')),
        ),
    ];
  }

  Widget _ask() => Padding(
        key: _top,
        padding: const EdgeInsets.fromLTRB(gutter, 8, gutter, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Paste a link. Your server finds the songs it has and asks its owner for the rest.', style: Type.second),
          const SizedBox(height: 14),
          TextField(
            controller: _text,
            minLines: 1,
            maxLines: 6,
            keyboardType: TextInputType.multiline,
            autocorrect: false,
            enableSuggestions: false,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'Link, or a list of songs',
              suffixIcon: _text.text.isEmpty
                  ? IconButton(onPressed: _busy ? null : _paste, tooltip: 'Paste', icon: const Icon(Icons.content_paste_rounded))
                  : IconButton(
                      onPressed: () => setState(() {
                        _text.clear();
                        _look = _before = null;
                        _error = null;
                      }),
                      tooltip: 'Clear',
                      icon: const Icon(Icons.close_rounded),
                    ),
            ),
          ),
          const SizedBox(height: 10),
          if (_before case final artist? when !_busy)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Pill(artist.name, icon: Icons.arrow_back_rounded, onTap: _back),
            )
          else if (_look == null) ...[
            FilledButton(
              onPressed: _busy || _text.text.trim().isEmpty ? null : _find,
              child: Text(_busy ? 'Reading' : 'Find songs'),
            ),
            const SizedBox(height: 12),
            Text(
              'Songs, albums, artists and playlists from YouTube, YouTube Music and Spotify. '
              'In those apps you can also choose Share, then Grooly. '
              'A list has one song on each line, like: Artist - Song',
              style: Type.second.copyWith(fontSize: 13),
            ),
          ],
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Semantics(liveRegion: true, child: _Note(_error!, Icons.info_outline_rounded)),
            ),
        ]),
      );

  List<Widget> _result(Look l) {
    final chosen = l.songs.where((s) => !s.off).toList();
    final here = chosen.where((s) => s.here).length, open = chosen.where((s) => !s.sure).length;
    final missing = chosen.length - here;
    final owner = ref.watch(adminProvider).value ?? false;
    // An artist's albums should not be far down.
    final shown = _all ? l.songs : l.songs.take(l.releases.isEmpty ? 8 : 5).toList();
    final albums = l.releases.where((r) => r.album).toList(), others = l.releases.where((r) => !r.album).toList();
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(gutter, 8, gutter, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final n in l.notes) Padding(padding: const EdgeInsets.only(bottom: 10), child: _Note(n, Icons.info_outline_rounded)),
            if (l.songs.isNotEmpty || l.releases.isNotEmpty) _head(l),
            if (l.songs.isNotEmpty) ...[
              Text(
                chosen.isEmpty
                    ? 'No songs chosen'
                    : here == chosen.length
                        ? 'Everything is already here'
                        : '$here of ${chosen.length} already here',
                style: Type.section,
              ),
              const SizedBox(height: 10),
              ExcludeSemantics(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(value: chosen.isEmpty ? 0 : here / chosen.length, minHeight: 8),
                ),
              ),
              if (open > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text('${plural(open, 'song')} to check. Tap to choose the right one.', style: Type.second),
                ),
            ],
          ]),
        ),
      ),
      if (l.songs.isNotEmpty) ...[
        SliverToBoxAdapter(
          child: SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: gutter),
            title: const Text('Make it a playlist', style: TextStyle(fontSize: 16)),
            subtitle: Text(
              missing > 0 ? 'Songs that are here play at once. The others join when they arrive' : 'It appears in your library',
              style: Type.second,
            ),
            value: _playlist,
            onChanged: (v) => setState(() => _playlist = v),
          ),
        ),
        if (l.follow)
          SliverToBoxAdapter(
            child: SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: gutter),
              title: const Text('Track this playlist', style: TextStyle(fontSize: 16)),
              subtitle: Text(
                owner
                    ? 'Songs added to it later are downloaded too. Off: only the songs it has now'
                    : 'Songs added to it later are asked for too, if the owner agrees. Off: only the songs it has now',
                style: Type.second,
              ),
              value: _follow,
              onChanged: (v) => setState(() => _follow = v),
            ),
          ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(gutter, 12, gutter, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 14, children: [
              if (_playlist)
                TextField(
                  controller: _name,
                  inputFormatters: [LengthLimitingTextInputFormatter(100)],
                  decoration: const InputDecoration(labelText: 'Playlist name'),
                ),
              if (l.modern && missing > 0 && !owner)
                TextField(
                  controller: _note,
                  minLines: 1,
                  maxLines: 3,
                  inputFormatters: [LengthLimitingTextInputFormatter(300)],
                  decoration: const InputDecoration(labelText: 'Message for the owner, if you like'),
                ),
              FilledButton(
                onPressed: _busy || chosen.isEmpty || missing == 0 && !_playlist ? null : () => _send(l),
                child: Text(_busy
                    ? 'Sending'
                    : missing > 0
                        ? 'Ask for ${plural(missing, 'song')}'
                        : 'Make the playlist'),
              ),
            ]),
          ),
        ),
        if (l.artist) const SliverToBoxAdapter(child: SectionTitle('Top songs')),
        SliverList.builder(itemCount: shown.length, itemBuilder: (_, i) => _WantedRow(
                  shown[i],
                  fetches: l.fetches,
                  onTap: () => _choose(shown[i]),
                  onOff: l.songs.length < 2 ? null : () => setState(() => shown[i].off = !shown[i].off),
                )),
        if (shown.length < l.songs.length)
          SliverToBoxAdapter(
            child: TextButton(onPressed: () => setState(() => _all = true), child: Text('Show all ${l.songs.length}')),
          ),
      ],
      if (albums.isNotEmpty) SliverToBoxAdapter(child: _shelf('Albums', albums)),
      if (others.isNotEmpty) SliverToBoxAdapter(child: _shelf('Singles and EPs', others)),
    ];
  }

  /// What the link leads to, with its picture.
  Widget _head(Look l) {
    final about = [
      l.source,
      if (l.by.isNotEmpty) l.by,
      if (l.songs.isNotEmpty) plural(l.songs.length, l.artist ? 'top song' : 'song'),
    ].join(', ');
    final words = Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
      Semantics(header: true, child: Text(l.name, maxLines: 3, overflow: TextOverflow.ellipsis, style: Type.section)),
      Text(about, style: Type.second),
    ]);
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 18),
      child: l.picture.isEmpty
          ? words
          : Row(spacing: 16, children: [
              LinkCover(l.picture, title: l.name, size: 88, round: l.artist),
              Expanded(child: words),
            ]),
    );
  }

  Widget _shelf(String title, List<Release> l) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SectionTitle(title),
        SizedBox(
          height: _ReleaseCard.width + 8 + MediaQuery.textScalerOf(context).scale(44),
          child: ListView.separated(
            key: PageStorageKey(title),
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: gutter),
            itemCount: l.length,
            separatorBuilder: (_, _) => const SizedBox(width: 14),
            itemBuilder: (_, i) => _ReleaseCard(l[i], onTap: () => _find(l[i])),
          ),
        ),
      ]);

  Future<void> _choose(Wanted w) async {
    if (w.found.isEmpty) return say(context, 'This song isn\'t in your library yet');
    final pick = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Text(
                'Which song is "${[w.title, w.artist].where((e) => e.isNotEmpty).join(', ')}"?',
                style: Type.section.copyWith(fontSize: 18, height: 1.35),
              ),
            ),
            for (final t in w.found)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                leading: Cover(image: t.image, albumId: t.albumId, size: 48),
                title: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.title),
                subtitle: Text('${t.artistLine}, ${t.album}', maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.second),
                trailing: w.song == t.id ? const Icon(Icons.check_rounded) : null,
                onTap: () => Navigator.pop(context, t.id),
              ),
            MenuItem(Icons.not_interested_rounded, 'None of these', () => Navigator.pop(context, '0')),
          ]),
        ),
      ),
    );
    if (pick == null || !mounted) return;
    setState(() {
      w.song = pick;
      w.sure = true;
    });
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text, this.icon);
  final String text;
  final IconData icon;
  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(color: Shade.chip, borderRadius: BorderRadius.circular(12)),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: [
            Icon(icon, size: 21),
            Expanded(child: Text(text, style: const TextStyle(fontSize: 15, height: 1.4))),
          ]),
        ),
      );
}

class _ReleaseCard extends StatelessWidget {
  const _ReleaseCard(this.r, {required this.onTap});
  static const width = 148.0;
  final Release r;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: width,
        child: Semantics(
          button: true,
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: onTap,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              LinkCover(r.picture, title: r.title, size: width),
              const SizedBox(height: 8),
              Text(r.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.title),
              Text(
                [if (!r.album) r.kind, if (r.year.isNotEmpty) r.year].join(', '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Type.second,
              ),
            ]),
          ),
        ),
      );
}

class _WantedRow extends StatelessWidget {
  const _WantedRow(this.w, {required this.onTap, required this.fetches, this.onOff});
  final Wanted w;
  final bool fetches;

  /// Leaves the song out, or takes it back in.
  final VoidCallback? onOff;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final hit = w.found.where((t) => t.id == w.song).firstOrNull;
    final (icon, state) = w.off
        ? (Icons.block_rounded, 'Left out')
        : !w.sure
        ? (Icons.help_outline_rounded, 'Choose')
        : w.here
            ? (Icons.check_rounded, 'Here')
            : fetches
                ? (Icons.download_rounded, 'To get')
                : (Icons.schedule_rounded, 'Not here');
    return InkWell(
      onTap: w.off ? onOff : onTap,
      child: Padding(
        padding: EdgeInsets.fromLTRB(gutter, 7, onOff == null ? gutter : 4, 7),
        child: Row(children: [
          if (hit != null)
            Cover(image: hit.image, albumId: hit.albumId, size: 48)
          else
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(4), border: Border.all(color: Colors.white24)),
              child: const Icon(Icons.music_note_rounded, size: 20, color: Shade.soft),
            ),
          const SizedBox(width: 14),
          Expanded(
            child: Opacity(
              opacity: w.off ? .5 : 1,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
                Text(w.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.title),
                Text(w.artist.isEmpty ? 'Artist not known' : w.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.second),
              ]),
            ),
          ),
          const SizedBox(width: 10),
          Icon(icon, size: 18, color: w.sure ? Shade.soft : Shade.text),
          const SizedBox(width: 6),
          Text(state, style: Type.second.copyWith(color: w.sure ? null : Shade.text)),
          if (onOff != null)
            IconButton(
              onPressed: onOff,
              tooltip: '${w.off ? 'Put back' : 'Leave out'} ${w.title}',
              icon: Icon(w.off ? Icons.add_rounded : Icons.close_rounded, size: 20),
            ),
        ]),
      ),
    );
  }
}

/// What the server is downloading now, for the owner.
class _Downloading extends ConsumerWidget {
  const _Downloading(this.f, this.all, {required this.onChanged});
  final Fetching f;
  final List<Wish> all;
  final VoidCallback onChanged;

  Future<void> _pause(BuildContext context, WidgetRef ref, bool on) async {
    try {
      await ref.read(appProvider).api.pauseFetching(on);
    } on Exception catch (e) {
      if (context.mounted) say(context, '$e');
    }
    if (context.mounted) onChanged();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = f.now, waits = f.waiting > 0 ? '${plural(f.waiting, 'song')} ${f.waiting == 1 ? 'waits' : 'wait'}.' : '';
    final pause = Pill('Pause all', icon: Icons.pause_rounded, onTap: () => _pause(context, ref, true));
    Widget plain(IconData icon, String title, String text, [Widget? button]) => Panel(
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 14, children: [
            Icon(icon, size: 26),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 3, children: [
                Text(title, style: Type.title.copyWith(fontSize: 16)),
                Text(text, style: Type.second),
                ?button,
              ]),
            ),
          ]),
        );
    if (f.paused) {
      return plain(Icons.pause_circle_outline_rounded, 'Downloads are paused', 'Songs that are ready can still be played. $waits'.trim(),
          Pill('Continue', icon: Icons.play_arrow_rounded, on: true, onTap: () => _pause(context, ref, false)));
    }
    if (f.problem.isNotEmpty) {
      return plain(f.until == null ? Icons.error_outline_rounded : Icons.schedule_rounded,
          f.until == null ? 'Downloads cannot go on' : 'Waiting until ${hourOf(f.until!)}', '${f.problem} $waits'.trim());
    }
    if (now == null) {
      return f.waiting == 0
          ? const SizedBox.shrink()
          : plain(Icons.schedule_rounded, waits.substring(0, waits.length - 1), 'The next one starts by itself.', pause);
    }
    final from = all.where((w) => w.id == now.request).firstOrNull;
    final loading = now.step == 'downloading' && now.percent > 0;
    final step = switch (now.step) { 'looking' => 'Looking for the right recording', 'adding' => 'Adding names and cover', _ => 'Downloading' };
    return Panel(
      onTap: from == null ? null : () => openRequest(context, now.request),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(spacing: 14, children: [
          if (from != null) WishArt(from, size: 56),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
              Text(now.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.title.copyWith(fontSize: 16)),
              Text(
                [if (now.artist.isNotEmpty) now.artist, 'for "${now.name}"'].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Type.second,
              ),
            ]),
          ),
          if (loading) Text('${now.percent}%', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        ]),
        const SizedBox(height: 12),
        ExcludeSemantics(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(value: loading ? now.percent / 100 : null, minHeight: 6, color: liveColour),
          ),
        ),
        const SizedBox(height: 8),
        Text('$step · ${f.waiting > 1 ? '${f.waiting - 1} more to come' : 'the last one'}', style: Type.second),
        Align(alignment: Alignment.centerLeft, child: pause),
      ]),
    );
  }
}

class _WishCard extends ConsumerWidget {
  const _WishCard(this.w, {super.key, required this.owner, this.fetching, this.tracking = false});

  /// Shown among the tracked ones, with how that goes.
  final bool tracking;
  final Wish w;
  final bool owner;
  final Fetching? fetching;

  Future<void> _do(BuildContext context, WidgetRef ref, Future<void> Function() f, String done) async {
    try {
      await f();
      if (context.mounted) say(context, done);
    } on Exception catch (e) {
      if (context.mounted) say(context, '$e');
    }
    if (context.mounted) ref.invalidate(wishesProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final api = ref.watch(appProvider).api, mine = w.by == ref.watch(sessionProvider)?.user;
    final now = fetching?.now?.request == w.id ? fetching!.now : null;
    final answer = owner && (w.state == 'asked' || w.fresh > 0);
    // Older servers cannot show a request on a page of its own.
    void open([bool review = false]) => w.full
        ? openRequest(context, w.id, review: review)
        : w.playlist.isEmpty || !mine
            ? _songs(context)
            : openPlaylist(context, w.playlist);
    return Panel(
      onTap: open,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 10, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 14, children: [
          WishArt(w, size: 64),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 3, children: [
              Text(w.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: Type.title.copyWith(fontSize: 16)),
              if (owner)
                Row(spacing: 7, children: [
                  Face(w.by, size: 20),
                  Expanded(child: Text('${mine ? 'You' : w.by}, ${askedWhen(w.at, DateTime.now())}', style: Type.second)),
                ]),
              Text([w.source, plural(w.total, 'song'), if (!owner) askedWhen(w.at, DateTime.now())].join(' · '), style: Type.second),
              if (TrackedMark.has(w)) Padding(padding: const EdgeInsets.only(top: 4), child: TrackedMark(w)),
            ]),
          ),
          if (w.full && (canDelete(w, owner: owner) || isOver(w) || w.archived))
            SizedBox(
              width: 36,
              child: IconButton(
                onPressed: () => _menu(context, ref),
                tooltip: 'Options for ${w.name}',
                padding: EdgeInsets.zero,
                icon: const Icon(Icons.more_vert_rounded),
              ),
            ),
        ]),
        if (w.note.isNotEmpty) Text('"${w.note}"', maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, height: 1.4)),
        if (isDecided(w)) Stages(w, now: (now?.percent ?? 0) / 100),
        HowFar(w, owner: owner, still: fetching?.paused ?? false ? 'paused' : '', getting: now == null ? 0 : 1),
        if (tracking && isTracked(w)) ...[
          Text(howTracked(w, owner: owner, now: DateTime.now()), style: Type.second),
          if (w.trouble.isNotEmpty) Text(w.trouble, style: Type.second.copyWith(color: warnColour)),
          Buttons([
            Pill('Stop tracking', onTap: () => _do(context, ref, () => api.wishDo(w.id, 'follow', {'mode': ''}), '"${w.name}" is not tracked any more')),
          ]),
        ],
        if (answer)
          Buttons([
            if (w.full)
              Pill('Look and approve', on: true, onTap: () => open(true))
            else
              Pill('Approve', on: true, onTap: () => _do(context, ref, () => api.answerWish(w.id, yes: true), 'Approved "${w.name}"')),
            Pill(w.state == 'asked' ? 'Reject' : 'No thanks', onTap: () => _reject(context, ref)),
          ])
        else if (!owner && w.state == 'asked' && !w.full)
          Buttons([Pill('Cancel', onTap: () => _do(context, ref, () => api.cancelWish(w.id), 'Request cancelled'))]),
      ]),
    );
  }

  Future<void> _reject(BuildContext context, WidgetRef ref) async {
    final reason = await askWhy(context, w);
    if (reason == null || !context.mounted) return;
    await _do(context, ref, () => ref.read(appProvider).api.answerWish(w.id, yes: false, reason: reason),
        w.state == 'asked' ? 'Rejected "${w.name}"' : 'The new songs are left out');
  }

  Future<void> _menu(BuildContext context, WidgetRef ref) async {
    final cancel = isCancel([w], owner: owner);
    final what = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Text(w.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: Type.section.copyWith(fontSize: 18, height: 1.35)),
            ),
            if (w.archived)
              MenuItem(Icons.unarchive_outlined, 'Bring back', () => Navigator.pop(context, 'restore'))
            else if (isOver(w))
              MenuItem(Icons.archive_outlined, 'Archive', () => Navigator.pop(context, 'archive')),
            if (canDelete(w, owner: owner))
              MenuItem(Icons.delete_outline_rounded, cancel ? 'Cancel the request' : 'Delete', () => Navigator.pop(context, 'delete'),
                  note: 'Songs and playlists stay'),
          ]),
        ),
      ),
    );
    if (what == null || !context.mounted) return;
    final api = ref.read(appProvider).api;
    if (what == 'delete') {
      await deleteWishes(context, [w], owner: owner);
    } else if (what == 'restore') {
      await _do(context, ref, () => api.wishDo(w.id, 'restore'), 'Brought back');
    } else {
      final untrack = isTracked(w) ? await askUntrack(context, w) : false;
      if (untrack == null || !context.mounted) return;
      await _do(context, ref, () => api.wishDo(w.id, 'archive', {'untrack': untrack}), 'Archived');
    }
  }

  Future<void> _songs(BuildContext context) => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (context) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .7),
            child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: [
              Text(w.missing.isEmpty ? 'Everything is here' : 'Not here yet', style: Type.section),
              const SizedBox(height: 8),
              for (final m in w.missing)
                Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(m, style: const TextStyle(fontSize: 15, height: 1.35))),
            ]),
          ),
        ),
      );
}
