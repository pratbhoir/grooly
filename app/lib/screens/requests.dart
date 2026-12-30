import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../nav.dart';
import '../player/history.dart';
import '../widgets/common.dart';
import '../widgets/cover.dart';
import '../widgets/page.dart';
import '../widgets/playlists.dart';
import '../widgets/track_menu.dart';

/// Ask for music with a link or a list, and see what became of earlier requests.
/// The owner answers everyone's here too.
class RequestsScreen extends ConsumerStatefulWidget {
  const RequestsScreen({super.key, this.text = ''});

  /// Shared from another app.
  final String text;

  @override
  ConsumerState<RequestsScreen> createState() => _RequestsScreenState();
}

class _RequestsScreenState extends ConsumerState<RequestsScreen> {
  late final App _app = ref.read(appProvider);
  late final _text = TextEditingController(text: widget.text);
  final _name = TextEditingController();
  final _top = GlobalKey();
  Look? _look;

  /// The artist whose album is open, to go back to.
  Look? _before;
  var _busy = false, _playlist = true, _all = false;
  String? _error;
  late final Timer _again;

  @override
  void initState() {
    super.initState();
    // Files arrive while the page is open.
    _again = Timer.periodic(const Duration(seconds: 20), (_) => ref.invalidate(wishesProvider));
    if (widget.text.trim().isNotEmpty) unawaited(_find());
  }

  @override
  void didUpdateWidget(RequestsScreen old) {
    super.didUpdateWidget(old);
    if (old.text == widget.text || widget.text.trim().isEmpty) return;
    _text.text = widget.text;
    WidgetsBinding.instance.addPostFrameCallback((_) => _find());
  }

  @override
  void dispose() {
    _again.cancel();
    _text.dispose();
    _name.dispose();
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
      final w = await _app.api.wish(l, name: name.isEmpty ? 'My list' : name, playlist: _playlist);
      if (!mounted) return;
      ref.invalidate(wishesProvider);
      if (w.playlist.isNotEmpty) _app.lists.value++;
      setState(() {
        _look = _before = null;
        _text.clear();
      });
      say(
        context,
        switch (w.state) {
          'ready' => 'Your playlist is ready',
          'asked' => 'Asked. The owner will look at it',
          _ => 'Approved. Songs join when their files are here',
        },
        action: w.playlist.isEmpty ? null : 'Open',
        onAction: () {
          if (mounted) openPlaylist(context, w.playlist);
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
      child: ScrollingPage(title: 'Add music', slivers: [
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
        if (_look case final l?) ..._result(l),
        if (w != null && w.asked.isNotEmpty) ...[
          const SliverToBoxAdapter(child: SectionTitle('Waiting for you')),
          SliverList.list(children: [for (final x in w.asked) _WishCard(x, owner: true, key: ValueKey('a${x.id}'))]),
        ],
        if (w != null && w.mine.isNotEmpty) ...[
          const SliverToBoxAdapter(child: SectionTitle('Your requests')),
          SliverList.list(children: [for (final x in w.mine) _WishCard(x, key: ValueKey(x.id))]),
        ],
        if (w == null && !wishes.isLoading)
          SliverToBoxAdapter(
            child: Loaded(wishes, onRetry: () => ref.invalidate(wishesProvider), data: (_) => const SizedBox()),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
    ]));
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
    final here = l.songs.where((s) => s.here).length, open = l.songs.where((s) => !s.sure).length;
    final missing = l.songs.length - here;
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
                here == l.songs.length ? 'Everything is already here' : '$here of ${l.songs.length} already here',
                style: Type.section,
              ),
              const SizedBox(height: 10),
              ExcludeSemantics(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(value: here / l.songs.length, minHeight: 8),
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
              FilledButton(
                onPressed: _busy || missing == 0 && !_playlist ? null : () => _send(l),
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
        SliverList.builder(itemCount: shown.length, itemBuilder: (_, i) => _WantedRow(shown[i], onTap: () => _choose(shown[i]))),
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
                leading: Cover(image: t.image, albumId: t.albumId, title: t.album, size: 48),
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
  const _WantedRow(this.w, {required this.onTap});
  final Wanted w;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final hit = w.found.where((t) => t.id == w.song).firstOrNull;
    final (icon, state) = !w.sure
        ? (Icons.help_outline_rounded, 'Choose')
        : w.here
            ? (Icons.check_rounded, 'Here')
            : (Icons.schedule_rounded, 'Not here');
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: gutter, vertical: 7),
        child: Row(children: [
          if (hit != null)
            Cover(image: hit.image, albumId: hit.albumId, title: hit.album, size: 48)
          else
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(4), border: Border.all(color: Colors.white24)),
              child: const Icon(Icons.music_note_rounded, size: 20, color: Shade.soft),
            ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
              Text(w.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.title),
              Text(w.artist.isEmpty ? 'Artist not known' : w.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.second),
            ]),
          ),
          const SizedBox(width: 10),
          Icon(icon, size: 18, color: w.sure ? Shade.soft : Shade.text),
          const SizedBox(width: 6),
          Text(state, style: Type.second.copyWith(color: w.sure ? null : Shade.text)),
        ]),
      ),
    );
  }
}

class _WishCard extends ConsumerWidget {
  const _WishCard(this.w, {super.key, this.owner = false});
  final Wish w;

  /// Shown to the owner to be answered.
  final bool owner;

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
    final api = ref.watch(appProvider).api;
    final state = switch (w.state) {
      'asked' => owner ? '${plural(w.missing.length, 'song')} to add' : 'Waiting for the owner',
      'declined' => w.reason.isEmpty ? 'Not approved' : 'Not approved. "${w.reason}"',
      'ready' => 'Everything is in your library',
      _ => '${w.here} of ${w.total} ready. ${w.missing.length == 1 ? '1 song waits' : '${w.missing.length} songs wait'} for a file',
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(gutter, 0, gutter, 12),
      child: Material(
        color: Shade.bar,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: w.playlist.isEmpty || owner ? () => _songs(context) : () => openPlaylist(context, w.playlist),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 14, children: [
                PlaylistArt(w.covers, title: w.name, size: 60),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 3, children: [
                    Text(w.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: Type.title.copyWith(fontSize: 16)),
                    Text([if (owner) w.by, w.source, plural(w.total, 'song'), dayName(w.at, DateTime.now())].join(', '), style: Type.second),
                    Text(state, style: const TextStyle(fontSize: 14, height: 1.35)),
                  ]),
                ),
              ]),
              if (w.state == 'approved')
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(value: w.total == 0 ? 0 : w.here / w.total, minHeight: 4),
                ),
              if (owner)
                Row(spacing: 10, children: [
                  Pill('Approve', on: true, onTap: () => _do(context, ref, () => api.answerWish(w.id, yes: true), 'Approved "${w.name}"')),
                  Pill('Decline', onTap: () => _decline(context, ref)),
                ])
              else if (w.state == 'asked')
                Align(
                  alignment: Alignment.centerLeft,
                  child: Pill('Cancel', onTap: () => _do(context, ref, () => api.cancelWish(w.id), 'Request cancelled')),
                ),
            ]),
          ),
        ),
      ),
    );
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

  Future<void> _decline(BuildContext context, WidgetRef ref) async {
    final reason = await showDialog<String>(context: context, builder: (_) => _WhyDialog(w));
    if (reason == null || !context.mounted) return;
    await _do(context, ref, () => ref.read(appProvider).api.answerWish(w.id, yes: false, reason: reason), 'Declined "${w.name}"');
  }
}

class _WhyDialog extends StatefulWidget {
  const _WhyDialog(this.w);
  final Wish w;
  @override
  State<_WhyDialog> createState() => _WhyDialogState();
}

class _WhyDialogState extends State<_WhyDialog> {
  final _why = TextEditingController();
  @override
  void dispose() {
    _why.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text('Decline "${widget.w.name}"?', maxLines: 3, overflow: TextOverflow.ellipsis),
        content: TextField(
          controller: _why,
          inputFormatters: [LengthLimitingTextInputFormatter(300)],
          decoration: InputDecoration(labelText: 'Why, if you like', helperText: '${widget.w.by} sees this'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Back')),
          TextButton(onPressed: () => Navigator.pop(context, _why.text.trim()), child: const Text('Decline')),
        ],
      );
}
