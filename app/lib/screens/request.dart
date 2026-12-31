import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app.dart';
import '../core/models.dart';
import '../core/requests.dart';
import '../core/theme.dart';
import '../nav.dart';
import '../player/player.dart';
import '../widgets/common.dart';
import '../widgets/page.dart';
import '../widgets/requests.dart';
import '../widgets/rows.dart';
import '../widgets/track_menu.dart';

/// Which songs of a request are shown.
enum _Show {
  all('All'),
  ready('Ready'),
  coming('Coming'),
  needs('Needs you'),
  later('Added later'),
  left('Left out');

  const _Show(this.label);
  final String label;

  bool has(Piece p, bool owner) => switch (this) {
        all => true,
        ready => p.has,
        coming => p.coming || !owner && p.state == 'file',
        needs => p.state == 'look' || p.state == 'file' || p.reported,
        later => p.state == 'asked',
        left => p.state == 'left',
      };
}

/// One request: every song with how far it is, and what happened. The owner decides here, and the
/// person who asked follows it.
class RequestScreen extends ConsumerStatefulWidget {
  const RequestScreen(this.id, {super.key, this.review = false});
  final String id;

  /// Opens with the songs that wait for the owner's answer.
  final bool review;

  @override
  ConsumerState<RequestScreen> createState() => _RequestScreenState();
}

class _RequestScreenState extends ConsumerState<RequestScreen> with Refreshing {
  late final App _app = ref.read(appProvider);

  /// Choosing songs: the owner those to approve, the person who asked those to ask for.
  late var _choosing = widget.review;
  final _off = <String>{};
  var _show = _Show.all;

  /// The owner's answer to somebody who would like the playlist tracked.
  var _track = 'ask';
  var _busy = false, _checking = false, _allEvents = false;

  WishPage? get _page => ref.read(wishProvider(widget.id)).value?.page;

  @override
  Duration get pace {
    final p = _page, w = p?.wish;
    final live = p != null && w!.state == 'approved' && p.still.isEmpty && !w.held && p.songs.any((s) => s.coming);
    return live ? const Duration(milliseconds: 1500) : const Duration(seconds: 8);
  }

  @override
  void refresh() {
    // A slow answer is waited for. Asking again would throw it away.
    if (!ref.read(wishProvider(widget.id)).isLoading) ref.invalidate(wishProvider(widget.id));
  }

  /// Does something on the server and says how it went. Gives whether it worked.
  Future<bool> _do(Future<void> Function(Api) f, [String? done]) async {
    if (_busy) return false;
    setState(() => _busy = true);
    var worked = false;
    try {
      await f(_app.api);
      worked = true;
      if (mounted && done != null) say(context, done);
    } on Exception catch (e) {
      if (mounted) say(context, '$e');
    }
    if (!mounted) return worked;
    setState(() => _busy = false);
    ref
      ..invalidate(wishProvider(widget.id))
      ..invalidate(wishesProvider)
      ..invalidate(fetchingProvider);
    return worked;
  }

  Future<bool> _to(String what, [String? done, Map<String, Object?> body = const {}]) => _do((api) => api.wishDo(widget.id, what, body), done);

  void _choose(bool on) => setState(() {
        _choosing = on;
        _off.clear();
      });

  Future<void> _reject(Wish w) async {
    final reason = await askWhy(context, w);
    if (reason == null || !mounted) return;
    if (await _to('decline', w.state == 'asked' ? 'Rejected' : 'The new songs are left out', {'reason': reason}) && mounted) _choose(false);
  }

  Future<void> _delete(Wish w, {required bool owner}) async {
    if (_busy) return;
    if (await deleteWishes(context, [w], owner: owner) && mounted) await Navigator.maybePop(context);
  }

  Future<void> _stop() async {
    if (await sure(context, title: 'Stop the rest?', text: 'Songs that are not here yet are left out. You can still get each one later.', button: 'Stop the rest')) {
      await _to('stop', 'The rest is left out');
    }
  }

  Future<void> _archive(Wish w) async {
    if (!isTracked(w)) {
      await _to('archive', 'Archived');
      return;
    }
    final untrack = await askUntrack(context, w);
    if (untrack == null || !mounted) return;
    await _to('archive', untrack ? 'Archived, and not tracked any more' : 'Archived. The playlist is still tracked', {'untrack': untrack});
  }

  /// Switches tracking. The playlist may have got songs while nobody looked, and it is for the person to
  /// say if they want those.
  Future<void> _follow(WishPage page, String mode, {required bool owner}) async {
    final w = page.wish;
    if (_checking || _busy) return;
    if (mode.isEmpty) {
      await _to('follow', 'Not tracked any more', {'mode': ''});
      return;
    }
    if (w.follow.isNotEmpty || !isDecided(w)) {
      await _to('follow', null, {'mode': mode});
      return;
    }
    setState(() => _checking = true);
    ({int songs, List<String> names})? added;
    var known = false;
    try {
      added = await _app.api.addedTo(w.id);
      known = true;
    } on Exception catch (e) {
      if (mounted) say(context, '$e');
    }
    if (!mounted) return;
    setState(() => _checking = false);
    if (!known) return;
    final missed = added == null || added.songs == 0 ? '' : await askMissed(context, added.songs, added.names, mode: mode, owner: owner);
    if (missed == null || !mounted) return;
    await _to('follow', 'This playlist is tracked now', {'mode': mode, if (missed.isNotEmpty) 'missed': missed});
  }

  Future<void> _check() async {
    setState(() => _checking = true);
    try {
      final n = await _app.api.checkWish(widget.id);
      if (mounted) say(context, n == 0 ? 'No new songs' : '${plural(n, 'new song')} found');
    } on Exception catch (e) {
      if (mounted) say(context, '$e');
    }
    if (!mounted) return;
    setState(() => _checking = false);
    ref.invalidate(wishProvider(widget.id));
  }

  PlaySource _source(Wish w) => PlaySource('request:${w.id}', 'Request', w.name);

  void _play(WishPage page, [Track? t]) {
    final now = _app.player.now.value;
    if (t != null && now.track?.id == t.id) {
      _app.player.playing.value ? _app.player.pause() : _app.player.play();
      return;
    }
    final ready = [for (final p in page.songs) ?p.song];
    if (ready.isNotEmpty) playFrom(ref, ready, t ?? ready.first, _source(page.wish));
  }

  @override
  Widget build(BuildContext context) {
    final value = ref.watch(wishProvider(widget.id));
    final got = value.value;
    final w = got?.page.wish;
    final cover = w?.covers.firstOrNull ?? '';
    // Songs are chosen while the request waits for the owner, or after somebody asked to.
    final answer = got != null && got.owner && (w!.state == 'asked' || _choosing && w.fresh > 0);
    final fewer = got != null && !got.owner && _choosing && !isDecided(w!);
    return PopScope(
      canPop: !(fewer || answer && w.state != 'asked'),
      onPopInvokedWithResult: (gone, _) {
        if (!gone) _choose(false);
      },
      child: ScrollingPage(
        title: w?.name ?? 'Request',
        tint: cover.isEmpty ? null : (cover, cover),
        showTitleAfter: 90,
        // While songs are chosen there is no row of buttons.
        actions: [
          if (answer)
            IconButton(onPressed: () => _delete(got.page.wish, owner: true), tooltip: 'Delete this request', icon: const Icon(Icons.delete_outline_rounded)),
        ],
        bottom: answer ? _answerBar(got.page, got.fetching) : fewer ? _askBar(got.page) : null,
        slivers: got == null
            ? [
                SliverToBoxAdapter(
                  child: value.error is ServerSaid && (value.error! as ServerSaid).status == 404
                      ? const Message(
                          icon: Icons.inbox_rounded,
                          title: 'This request is not here',
                          text: 'It may have been deleted. An older Grooly server cannot show single requests either.',
                        )
                      : Loaded(value, onRetry: () => ref.invalidate(wishProvider(widget.id)), data: (_) => const SizedBox()),
                ),
              ]
            : answer || fewer
                ? _picking(got.page, got.fetching, owner: got.owner)
                : _following(got.page, got.owner, got.fetching),
      ),
    );
  }

  // --- The top of the page --------------------------------------------------

  Widget _head(WishPage page, {bool small = false}) {
    final w = page.wish, mine = w.by == ref.watch(sessionProvider)?.user;
    final about = Text.rich(
      TextSpan(children: [
        TextSpan(text: mine ? 'You' : w.by, style: const TextStyle(color: Shade.text, fontWeight: FontWeight.w500)),
        TextSpan(text: ' asked ${askedWhen(w.at, DateTime.now())}'),
        TextSpan(text: ' · ${w.source}'),
      ]),
      style: Type.second.copyWith(color: const Color(0xFFC4C4C4)),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(gutter, 8, gutter, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(spacing: 16, children: [
          WishArt(w, size: small || roomy(context) ? 72 : 104),
          Expanded(
            child: Semantics(
              header: true,
              child: Text(w.name, maxLines: 4, overflow: TextOverflow.ellipsis, style: Type.page.copyWith(fontSize: 24, height: 30 / 24)),
            ),
          ),
        ]),
        const SizedBox(height: 14),
        Row(spacing: 10, children: [Face(w.by), Expanded(child: about)]),
        if (w.note.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text('"${w.note}"', style: const TextStyle(fontSize: 16, height: 1.45)),
          ),
      ]),
    );
  }

  // --- Choosing songs ---------------------------------------------------------

  /// The songs that can be chosen now.
  List<Piece> _open(WishPage page) =>
      [for (final p in page.songs) if (page.wish.state == 'asked' || page.wish.state == 'declined' ? !p.has : p.state == 'asked') p];

  List<Widget> _picking(WishPage page, Fetching? fetching, {required bool owner}) {
    final w = page.wish, first = w.state == 'asked' || w.state == 'declined';
    final open = _open(page), on = open.where((p) => !_off.contains(p.id)).length;
    final shown = first && owner ? page.songs : open;
    return [
      SliverToBoxAdapter(child: _head(page, small: true)),
      // Above the songs, so that nobody approves a long list without having seen it.
      if (owner && w.state == 'asked' && w.wanted && w.tracks)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: 18),
            child: Panel(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 6, children: [
                Text('${w.by} also wants this playlist tracked', style: Type.title.copyWith(fontSize: 16)),
                const Text('Grooly then looks for songs that are added to it later.', style: Type.second),
                TrackHow(_track, onChanged: _busy ? null : (m) => setState(() => _track = m)),
              ]),
            ),
          ),
        ),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(gutter, 18, 4, 4),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(children: [
              Expanded(
                child: Text(
                  open.isEmpty ? 'Everything is already here' : '$on of ${plural(open.length, first && !owner ? 'song' : 'new song')} chosen',
                  style: const TextStyle(fontSize: 16, height: 1.4, fontWeight: FontWeight.w700),
                ),
              ),
              if (open.length > 1)
                TextButton(
                  onPressed: () => setState(() => on > 0 ? _off.addAll([for (final p in open) p.id]) : _off.clear()),
                  child: Text(on > 0 ? 'Choose none' : 'Choose all'),
                ),
            ]),
          ),
        ),
      ),
      SliverList.builder(
        itemCount: shown.length,
        itemBuilder: (_, i) {
          final p = shown[i], can = !first || !p.has;
          return _PickRow(
            p,
            key: ValueKey(p.id),
            on: can ? !_off.contains(p.id) : null,
            onTap: () => setState(() => _off.remove(p.id) ? null : _off.add(p.id)),
          );
        },
      ),
      if (owner && open.isNotEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(gutter, 12, gutter, 0),
            child: Text(
              [
                // There is no room for this beside the buttons.
                if (roomy(context)) '${_goes(page, fetching)}.',
                w.by == ref.watch(sessionProvider)?.user ? 'You can still get songs you leave out later.' : '${w.by} sees songs you leave out as "Not added".',
              ].join(' '),
              style: Type.second,
            ),
          ),
        ),
    ];
  }

  String _goes(WishPage page, Fetching? f) {
    final format = switch (f?.format) { 'mp3' => ' as MP3', 'm4a' => ' as M4A', 'opus' => ' as Opus', _ => '' };
    return f?.on ?? false ? 'Downloads to ${page.folder}$format' : 'Downloads are off, so each song waits for a file from you';
  }

  Widget _bar(List<Widget> children) => ColoredBox(
        color: const Color(0xFF1A1A1A),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(gutter, 12, gutter, 14),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 10, children: children),
        ),
      );

  Widget _answerBar(WishPage page, Fetching? f) {
    final w = page.wish, open = _open(page), on = open.where((p) => !_off.contains(p.id)).length;
    return _bar([
      if (on > 0 && !roomy(context))
        Text(
          _goes(page, f),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: Type.second,
        ),
      BigButtons([
        FilledButton(style: greyButton, onPressed: _busy ? null : () => _reject(w), child: Text(w.state == 'asked' ? 'Reject' : 'No thanks')),
        FilledButton(
          style: whiteButton,
          onPressed: _busy
              ? null
              : () async {
                  final leave = [for (final p in open) if (_off.contains(p.id)) p.id];
                  final asks = w.state == 'asked' && w.wanted && w.tracks;
                  if (await _to('approve', 'Approved', {'leave': leave, if (asks) 'track': _track}) && mounted) _choose(false);
                },
          child: Text(on > 0 ? 'Approve ${plural(on, 'song')}' : 'Approve without new songs', textAlign: TextAlign.center),
        ),
      ]),
    ]);
  }

  Widget _askBar(WishPage page) {
    final open = _open(page), on = open.where((p) => !_off.contains(p.id)).length;
    return _bar([
      BigButtons([
        FilledButton(style: greyButton, onPressed: () => _choose(false), child: const Text('Back')),
        FilledButton(
          style: whiteButton,
          onPressed: _busy || on == 0
              ? null
              : () async {
                  final leave = [for (final p in open) if (_off.contains(p.id)) p.id];
                  if (await _to('again', 'Asked again. The owner will look at it', {'leave': leave}) && mounted) _choose(false);
                },
          child: Text('Ask for ${plural(on, 'song')}', textAlign: TextAlign.center),
        ),
      ]),
    ]);
  }

  // --- Following it -------------------------------------------------------------

  List<Widget> _following(WishPage page, bool owner, Fetching? f) {
    final w = page.wish, decided = isDecided(w);
    final now = page.songs.where((p) => p.state == 'getting').firstOrNull;
    final ready = page.songs.where((p) => p.song != null).length;
    final counts = {
      for (final s in _Show.values)
        if ((owner || s != _Show.needs) && (decided || s == _Show.all || s == _Show.ready)) s: page.songs.where((p) => s.has(p, owner)).length,
    }..removeWhere((s, n) => n == 0 && s != _Show.all);
    // The last song of a kind may have moved on while it was shown.
    final show = counts.containsKey(_show) ? _show : _Show.all;
    final list = [for (final p in page.songs) if (show.has(p, owner)) p];
    final mine = w.by == ref.watch(sessionProvider)?.user;
    final current = ref.watch(nowProvider.select((n) => n.track?.id));
    final playing = ref.watch(playingProvider);
    final events = page.events.reversed.toList();
    final some = _allEvents ? events : events.take(4).toList();
    final example = page.songs.where((p) => p.path.isNotEmpty).firstOrNull?.path.split(RegExp(r'[\\/]')).last ?? '';

    final wait = w.held && w.state == 'approved'
        ? (owner ? 'You paused this request.' : 'The owner paused this request.')
        : w.waiting == 0
            ? ''
            : page.still == 'paused'
                ? 'All downloads are paused.'
                : page.still == 'blocked'
                    ? (owner && (f?.problem ?? '').isNotEmpty ? f!.problem : 'Downloads are waiting. They go on by themselves.')
                    : '';
    final more = <Widget>[
      if (owner && w.state == 'approved' && w.waiting > 0)
        Pill(w.held ? 'Continue' : 'Pause', icon: w.held ? Icons.play_arrow_rounded : Icons.pause_rounded, onTap: () => _to(w.held ? 'continue' : 'pause')),
      if (owner && w.state == 'approved' && w.waiting + w.look + w.files > 0) Pill('Stop the rest', icon: Icons.stop_rounded, onTap: _stop),
      if (owner && w.state == 'declined') Pill('Reopen', icon: Icons.undo_rounded, on: true, onTap: () => _to('reopen')),
      if (!owner && w.state == 'declined') Pill('Choose fewer and ask again', on: true, onTap: () => _choose(true)),
      if (!owner && w.state == 'asked' && page.songs.where((p) => !p.has).length > 1)
        Pill('Change songs', icon: Icons.checklist_rounded, onTap: () => _choose(true)),
      if (w.archived)
        Pill('Bring back', icon: Icons.unarchive_outlined, onTap: () => _to('restore', 'Brought back'))
      else if (isOver(w))
        Pill('Archive', icon: Icons.archive_outlined, onTap: () => _archive(w)),
      if (canDelete(w, owner: owner))
        Pill(isCancel([w], owner: owner) ? 'Cancel' : 'Delete', icon: Icons.delete_outline_rounded, onTap: () => _delete(w, owner: owner)),
    ];

    return [
      SliverToBoxAdapter(child: _head(page)),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(gutter, 18, gutter, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [
            if (decided) Stages(w, height: 8, now: (now?.percent ?? 0) / 100),
            HowFar(w, owner: owner, still: page.still, getting: now == null ? 0 : 1),
            if (TrackedMark.has(w)) TrackedMark(w),
            if (wait.isNotEmpty) Text(wait, style: Type.second),
          ]),
        ),
      ),
      if (ready > 0)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(gutter, 16, gutter, 0),
            child: BigButtons(even: true, [
              FilledButton.icon(
                style: whiteButton,
                onPressed: () => _play(page),
                icon: const Icon(Icons.play_arrow_rounded),
                label: Text('Play ${plural(ready, 'song')}'),
              ),
              if (mine && w.playlist.isNotEmpty)
                FilledButton(style: greyButton, onPressed: () => openPlaylist(context, w.playlist), child: const Text('Open playlist')),
            ]),
          ),
        ),
      if (more.isNotEmpty) SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.only(top: 10), child: PillStrip(more))),
      if (owner && w.wanted && decided)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Panel(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 6, children: [
                Text('${w.by} would like this playlist tracked', style: Type.title.copyWith(fontSize: 16)),
                const Text('You switched it off before. What should happen to songs that are added to it later?', style: Type.second),
                TrackHow(null, onChanged: _busy || _checking ? null : (m) => _follow(page, m, owner: true)),
                if (_checking) const Text('Reading the playlist', style: Type.second),
              ]),
            ),
          ),
        ),
      if (w.fresh > 0)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Panel(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
                Text('${plural(w.fresh, 'song')} ${w.fresh == 1 ? 'was' : 'were'} added to the playlist', style: Type.title.copyWith(fontSize: 16)),
                Text(owner ? 'Get ${w.fresh == 1 ? 'it' : 'them'} too?' : 'The owner will look at them.', style: Type.second),
                if (owner)
                  Buttons([
                    Pill('Look and approve', on: true, onTap: () => _choose(true)),
                    Pill('No thanks', onTap: () => _reject(w)),
                  ]),
              ]),
            ),
          ),
        ),
      if (counts.length > 1)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: 16),
            child: PillStrip([
              for (final MapEntry(key: s, value: n) in counts.entries) Pill('${s.label} $n', on: s == show, onTap: () => setState(() => _show = s)),
            ]),
          ),
        ),
      const SliverToBoxAdapter(child: SizedBox(height: 8)),
      SliverList.builder(
        itemCount: list.length,
        itemBuilder: (_, i) {
          final p = list[i], how = howIs(p, page, owner: owner), actions = _actions(p, page, owner, f);
          final here = p.song != null && p.song!.id == current;
          final open = actions.isEmpty ? null : () => showPiece(context, p, how.words, how.mood, actions, why: owner ? p.why : '');
          return _PieceRow(
            p,
            key: ValueKey(p.id),
            how: how,
            why: owner ? p.why : '',
            current: here,
            playing: here && playing,
            onTap: p.song == null ? open : () => _play(page, p.song),
            onMore: open,
          );
        },
      ),
      if (page.canFollow && w.state != 'declined' && !(owner && w.wanted && decided)) SliverToBoxAdapter(child: _keepUp(page, owner)),
      if (owner && decided && page.folder.isNotEmpty && (example.isNotEmpty || w.waiting > 0)) ...[
        const SliverToBoxAdapter(child: SectionTitle('Where the files are', top: 24)),
        SliverToBoxAdapter(
          child: Panel(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 3, children: [
              const Text('New songs go to', style: Type.second),
              Text(page.folder, style: Type.title),
              if (example.isNotEmpty) ...[
                const SizedBox(height: 8),
                const Text('For example', style: Type.second),
                Text(example, style: Type.title),
              ],
            ]),
          ),
        ),
      ],
      const SliverToBoxAdapter(child: SectionTitle('What happened', top: 24)),
      SliverToBoxAdapter(
        child: Panel(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final (i, e) in some.indexed) _Event(e, me: ref.watch(sessionProvider)?.user ?? '', by: w.by, last: i == some.length - 1),
            if (some.length < events.length)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(onPressed: () => setState(() => _allEvents = true), child: Text('Show all ${events.length}')),
              ),
          ]),
        ),
      ),
    ];
  }

  List<PieceAction> _actions(Piece p, WishPage page, bool owner, Fetching? f) {
    final decided = isDecided(page.wish), t = p.song;
    Future<void> wrong(bool on, String done) => _do((api) => api.reportPiece(p.id, on), done);
    Future<void> pick() async {
      final video = await chooseRecording(context, p);
      if (video == null || !mounted) return;
      await _do((api) => api.fetchPiece(p.id, video: video),
          p.has ? 'Chosen. It takes the place of the other one when it is here' : 'Chosen. It downloads soon');
    }

    return [
      if (t != null) (icon: Icons.play_arrow_rounded, label: 'Play', run: () => _play(page, t)),
      if (decided && owner) ...[
        if (p.state == 'got' && p.reported) (icon: Icons.check_rounded, label: 'It is the right song', run: () => wrong(false, 'It stays')),
        if (p.state == 'got' && (f?.on ?? false)) (icon: Icons.swap_horiz_rounded, label: 'Choose another recording', run: pick),
        if ((p.state == 'look' || p.state == 'file') && (f?.on ?? false)) (icon: Icons.manage_search_rounded, label: 'Choose a recording', run: pick),
        if (p.state == 'look')
          (icon: Icons.refresh_rounded, label: 'Try again', run: () => _do((api) => api.fetchPiece(p.id), 'Trying again')),
        if (const ['look', 'file', 'waiting', 'getting'].contains(p.state))
          (
            icon: p.swap ? Icons.check_rounded : Icons.block_rounded,
            label: p.swap ? 'Keep the song that is here' : 'Leave out',
            run: () => _do((api) => api.leavePiece(p.id), p.swap ? 'The song stays as it is' : 'Left out')
          ),
        if (p.state == 'left')
          (icon: Icons.add_rounded, label: 'Get it after all', run: () => _do((api) => api.fetchPiece(p.id), 'It is wanted again')),
      ],
      if (decided && !owner && p.state == 'got')
        p.reported
            ? (icon: Icons.check_rounded, label: 'It is the right song', run: () => wrong(false, 'Taken back'))
            : (icon: Icons.flag_outlined, label: 'This is the wrong song', run: () => wrong(true, 'The owner was told')),
      if (t != null) (icon: Icons.more_horiz_rounded, label: 'More for this song', run: () => showTrackMenu(context, t)),
    ];
  }

  Widget _keepUp(WishPage page, bool owner) {
    final w = page.wish, decided = isDecided(w);
    Widget ask(String words, String button, VoidCallback run) => Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
          Text(words, style: Type.second),
          Pill(button, onTap: _busy ? null : run),
        ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SectionTitle('Track this playlist', top: 24),
      Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [
          if (owner)
            TrackHow(w.follow, onChanged: _busy || _checking ? null : (m) => _follow(page, m, owner: true))
          else if (decided && w.wanted)
            ask('You asked for tracking. The owner has not answered yet.', 'Take it back', () => _to('follow', 'Taken back', {'mode': ''}))
          else if (decided && w.stopped)
            ask('The owner chose not to track this playlist. Songs added to it later are not noticed.', 'Ask the owner to track it',
                () => _to('follow', 'The owner was asked', {'mode': 'ask'}))
          else
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Get songs added later', style: TextStyle(fontSize: 16)),
              subtitle: Text(
                w.follow.isEmpty
                    ? 'Songs added to the playlist later are not noticed'
                    : !decided
                        ? 'The owner decides about this together with the songs'
                        : w.follow == 'auto'
                            ? 'New songs come by themselves'
                            : 'The owner is asked about new songs',
                style: Type.second,
              ),
              value: w.follow.isNotEmpty,
              onChanged: _busy || _checking ? null : (on) => _follow(page, on ? 'ask' : '', owner: false),
            ),
          if (_checking && w.follow.isEmpty) const Text('Reading the playlist', style: Type.second),
          if (isTracked(w)) ...[
            Text(
              '${w.follow == 'auto' ? 'Up to ${page.weekly} new songs a week. More than that ${owner ? 'waits for you' : 'waits for the owner'}. ' : ''}'
              'Grooly looks ${everyHours(page.hours)}. '
              '${w.checked == null ? 'The first look comes soon.' : 'Last time ${askedWhen(w.checked!, DateTime.now())}.'} '
              'Songs taken off the playlist stay here.',
              style: Type.second,
            ),
            if (w.trouble.isNotEmpty) Text(w.trouble, style: Type.second.copyWith(color: warnColour)),
            if (w.long)
              Text(
                'Spotify shows only the first 100 songs of a playlist. Songs added after those are not seen.',
                style: Type.second.copyWith(color: warnColour),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: Pill(_checking ? 'Looking' : 'Check now', icon: Icons.refresh_rounded, progress: _checking ? 0 : null, onTap: _checking ? null : _check),
            ),
          ],
        ]),
      ),
    ]);
  }
}

/// A song that can be taken into a request or left out. [on] is null when it is already here.
class _PickRow extends StatelessWidget {
  const _PickRow(this.p, {super.key, required this.on, required this.onTap});
  final Piece p;
  final bool? on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: Semantics(
          checked: on,
          child: InkWell(
            onTap: on == null ? null : onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 60),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: gutter, vertical: 6),
                child: Row(children: [
                  if (on == null)
                    const Icon(Icons.check_rounded, color: Shade.soft)
                  else
                    Icon(on! ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded, color: on! ? Shade.text : Shade.soft),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Opacity(
                      opacity: on ?? true ? 1 : .6,
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 1, children: [
                        Text(p.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.title),
                        Text(p.artist.isEmpty ? 'Artist not known' : p.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.second),
                      ]),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(on == null ? 'Already here' : p.seconds > 0 ? clock(Duration(seconds: p.seconds)) : '', style: Type.second),
                ]),
              ),
            ),
          ),
        ),
      );
}

/// A song of a request with how far it is.
class _PieceRow extends StatelessWidget {
  const _PieceRow(this.p, {super.key, required this.how, required this.why, required this.current, required this.playing, this.onTap, this.onMore});
  final Piece p;
  final ({String words, String brief, Mood mood}) how;
  final String why;
  final bool current, playing;
  final VoidCallback? onTap, onMore;

  @override
  Widget build(BuildContext context) {
    // With large letters the state goes below the names, which need the room.
    final beside = how.brief.isNotEmpty && !p.swap && !roomy(context);
    final below = [
      if (!beside) '${how.words}${p.swap ? ', to replace this one' : ''}',
      if (why.isNotEmpty) why,
    ].join('. ');
    return Material(
      color: current ? const Color(0x1AFFFFFF) : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onMore,
        child: Padding(
          padding: EdgeInsets.fromLTRB(gutter, 6, onMore == null ? gutter : 4, 6),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Row(children: [
              Stack(alignment: Alignment.center, children: [
                PieceArt(p),
                if (current) ...[
                  Positioned.fill(
                    child: DecoratedBox(decoration: BoxDecoration(color: Colors.black45, borderRadius: BorderRadius.circular(4))),
                  ),
                  PlayingBars(moving: playing),
                ],
              ]),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 1, children: [
                  Text(p.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.title),
                  Text(p.artist.isEmpty ? 'Artist not known' : p.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.second),
                  if (below.isNotEmpty)
                    Text(below, maxLines: 3, overflow: TextOverflow.ellipsis, style: Type.second.copyWith(fontSize: 13, color: moodColour(how.mood))),
                  if (p.state == 'getting')
                    Padding(
                      padding: const EdgeInsets.only(top: 5),
                      child: ExcludeSemantics(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: LinearProgressIndicator(value: p.percent == 0 ? null : p.percent / 100, minHeight: 4, color: liveColour),
                        ),
                      ),
                    ),
                ]),
              ),
              if (beside) ...[
                const SizedBox(width: 12),
                Text(how.brief, semanticsLabel: how.words, style: Type.second.copyWith(color: moodColour(how.mood))),
              ],
              if (onMore != null)
                IconButton(onPressed: onMore, tooltip: 'Options for ${p.title}', icon: const Icon(Icons.more_vert_rounded, size: 21)),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Event extends StatelessWidget {
  const _Event(this.e, {required this.me, required this.by, required this.last});
  final Told e;
  final String me, by;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final when = askedWhen(e.at, DateTime.now());
    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 14, children: [
        SizedBox(
          width: 10,
          child: Column(children: [
            const SizedBox(height: 6),
            const DecoratedBox(decoration: BoxDecoration(color: Color(0xFFC4C4C4), shape: BoxShape.circle), child: SizedBox.square(dimension: 8)),
            if (!last) const Expanded(child: Padding(padding: EdgeInsets.only(top: 4), child: VerticalDivider(width: 1, color: Color(0xFF444444)))),
          ]),
        ),
        Expanded(
          child: Padding(
            padding: EdgeInsets.only(bottom: last ? 0 : 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 1, children: [
              Text(whatHappened(e, me: me, by: by), style: const TextStyle(fontSize: 15, height: 1.35)),
              Text('${when[0].toUpperCase()}${when.substring(1)}', style: Type.second.copyWith(fontSize: 13)),
            ]),
          ),
        ),
      ]),
    );
  }
}
