import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/letters.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../widgets/common.dart';
import '../widgets/controls.dart';
import '../widgets/cover.dart';
import '../widgets/lyrics_size.dart';

class LyricsScreen extends ConsumerWidget {
  const LyricsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entry = ref.watch(nowProvider.select((n) => n.entry));
    if (entry == null) return const Scaffold();
    final track = entry.track;
    final lyrics = ref.watch(lyricsProvider(track.id));
    void again() {
      ref.read(appProvider).askLyricsAgain(track.id);
      ref.invalidate(lyricsProvider(track.id));
    }

    final words = lyrics.value?.lyrics;
    final letters = ref.watch(settingsProvider.select((s) => s.letters));
    final size = ref.watch(settingsProvider.select((s) => s.lyricSize)).toDouble();

    return Scaffold(
      body: TintedPage(
        albumId: track.albumId,
        image: track.image,
        end: const Color(0xFF120D12),
        reach: 1,
        child: SafeArea(
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 6, 12, 0),
              child: Row(children: [
                Cover(image: track.image, albumId: track.albumId, title: track.album, size: 44),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 16, height: 20 / 16, fontWeight: FontWeight.w600)),
                    Text(track.artistLine,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Type.second.copyWith(color: const Color(0xFFD9D0D4))),
                  ]),
                ),
                if (words != null && hasLetters(words)) _LettersButton(letters),
                if (words != null)
                  IconButton(
                    onPressed: () => showLyricsSize(context),
                    tooltip: 'Lyrics size',
                    icon: const Icon(Icons.format_size_rounded, size: 24),
                  ),
                IconButton(
                  onPressed: () => context.pop(),
                  tooltip: 'Close lyrics',
                  icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
                ),
              ]),
            ),
            Expanded(
              child: Loaded<LyricsFind>(
                lyrics,
                onRetry: () => ref.invalidate(lyricsProvider(track.id)),
                loading: const _Looking('Looking for lyrics'),
                data: (found) => lyrics.isLoading && found.lyrics == null
                    ? const _Looking('Looking online. This can take a little while')
                    : found.lyrics == null
                        ? _None(found, checking: lyrics.isLoading, onAgain: again)
                        : _Body(letters ? inLetters(found.lyrics!) : found.lyrics!,
                            entryId: entry.id, size: size, online: found.online, checking: lyrics.isLoading, onAgain: again),
              ),
            ),
            const Padding(padding: EdgeInsets.fromLTRB(24, 4, 24, 0), child: SeekBar()),
            const Padding(padding: EdgeInsets.fromLTRB(12, 0, 12, 14), child: Transport(size: 64)),
          ]),
        ),
      ),
    );
  }
}

final _letter = RegExp(r'\p{L}', unicode: true);
final _rightToLeft = RegExp('[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFF]');

/// Urdu, Arabic and Hebrew lines start at the right, as their first letter says.
TextDirection _direction(String line) =>
    _rightToLeft.hasMatch(_letter.firstMatch(line)?[0] ?? '') ? TextDirection.rtl : TextDirection.ltr;

/// Switches between the song's own script and English letters.
class _LettersButton extends ConsumerWidget {
  const _LettersButton(this.on);
  final bool on;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Padding(
        padding: const EdgeInsets.only(left: 8),
        child: Tooltip(
          message: on ? 'Show the original letters' : 'Show in English letters',
          excludeFromSemantics: true,
          child: Semantics(
            label: 'English letters',
            excludeSemantics: true,
            button: true,
            selected: on,
            onTap: () => _switch(ref),
            child: Pill('Abc', on: on, onTap: () => _switch(ref)),
          ),
        ),
      );

  void _switch(WidgetRef ref) => ref.read(appProvider).settings.change((s) => s.copyWith(letters: !on));
}

class _Looking extends StatelessWidget {
  const _Looking(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Center(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Busy(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 36),
              child: Text(text, textAlign: TextAlign.center, style: Type.second),
            ),
          ]),
        ),
      );
}

/// Says why there are no lyrics.
class _None extends StatelessWidget {
  const _None(this.found, {required this.checking, required this.onAgain});
  final bool checking;
  final LyricsFind found;
  final VoidCallback onAgain;

  @override
  Widget build(BuildContext context) => Center(
        child: SingleChildScrollView(
          child: Message(
            icon: Icons.lyrics_outlined,
            title: found.music ? 'This song has no words' : 'No lyrics for this song',
            text: found.music
                ? 'It is music alone.'
                : found.stranger
                ? 'Lyrics come from your server, and it doesn\'t have this song.'
                : found.online
                    ? 'Your server also looked online and found none.'
                    : 'Your music files have none for it. The owner can turn on online lyrics on the server page.',
            action: checking ? 'Checking…' : 'Check again',
            onAction: checking ? () {} : onAgain,
          ),
        ),
      );
}

class _Body extends StatelessWidget {
  const _Body(this.lyrics,
      {required this.entryId, required this.size, required this.online, required this.checking, required this.onAgain});
  final double size;
  final bool online, checking;
  final VoidCallback onAgain;
  final Lyrics lyrics;
  final int entryId;

  @override
  Widget build(BuildContext context) {
    final l = lyrics;
    if (!l.synced) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 40),
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 18),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('These words have no times, so they don\'t move with the song.', style: Type.second),
              if (online)
                TextButton(
                  onPressed: checking ? null : onAgain,
                  child: Text(checking ? 'Checking…' : 'Check again'),
                ),
            ]),
          ),
          for (final line in l.lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(line.text,
                  textDirection: _direction(line.text),
                  style: TextStyle(fontSize: size * 20 / 27, height: 1.4, fontWeight: FontWeight.w500)),
            ),
        ],
      );
    }
    // Words typed by a person can have another number of lines, which needs a fresh list.
    return SyncedLyrics(l, size: size, key: ValueKey((entryId, l.lines.length)));
  }
}

/// Follows the song. Scrolling by hand stops the following until the listener asks
/// for it again, so the page never pulls away from someone reading ahead.
class SyncedLyrics extends ConsumerStatefulWidget {
  const SyncedLyrics(this.lyrics, {super.key, this.size = 27});
  final double size;
  final Lyrics lyrics;
  @override
  ConsumerState<SyncedLyrics> createState() => _SyncedLyricsState();
}

class _SyncedLyricsState extends ConsumerState<SyncedLyrics> {
  late final _keys = List.generate(widget.lyrics.lines.length, (_) => GlobalKey());
  final _scroll = ScrollController();
  StreamSubscription<Duration>? _sub;
  final _at = ValueNotifier(Duration.zero);
  var _line = -2;
  var _follow = true;

  @override
  void initState() {
    super.initState();
    final player = ref.read(appProvider).player;
    // Words need finer steps than the seek bar.
    _sub = player.positions(step: const Duration(milliseconds: 50)).listen(_tick);
    WidgetsBinding.instance.addPostFrameCallback((_) => _tick(player.position, jump: true));
  }

  @override
  void dispose() {
    _sub?.cancel();
    _scroll.dispose();
    _at.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(SyncedLyrics old) {
    super.didUpdateWidget(old);
    // The new words may be sung at other times.
    if (!identical(old.lyrics, widget.lyrics)) _line = widget.lyrics.lineAt(_at.value);
    // Other letters and sizes wrap differently, so the current line has to be found again.
    if (_follow && (!identical(old.lyrics, widget.lyrics) || old.size != widget.size)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _show(jump: true));
    }
  }

  void _tick(Duration p, {bool jump = false}) {
    if (!mounted) return;
    _at.value = p;
    final i = widget.lyrics.lineAt(p);
    if (i == _line) return;
    setState(() => _line = i);
    if (_follow) WidgetsBinding.instance.addPostFrameCallback((_) => _show(jump: jump));
  }

  void _show({bool jump = false}) {
    if (!mounted || !_scroll.hasClients) return;
    final c = _line < 0 ? null : _keys[_line].currentContext;
    if (c == null) {
      if (_line < 0) _scroll.jumpTo(0);
      return;
    }
    // A third of the way down, so the lines to come have the most room.
    Scrollable.ensureVisible(
      c,
      alignment: .3,
      duration: jump || MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final lines = widget.lyrics.lines;
    final player = ref.watch(appProvider).player;
    return Stack(children: [
      ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (r) => const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x00000000), Color(0xFF000000), Color(0xFF000000), Color(0x00000000)],
          stops: [0, .07, .86, 1],
        ).createShader(r),
        child: NotificationListener<UserScrollNotification>(
          onNotification: (_) {
            if (_follow) setState(() => _follow = false);
            return false;
          },
          child: LayoutBuilder(
            builder: (context, c) => SingleChildScrollView(
              controller: _scroll,
              padding: EdgeInsets.fromLTRB(24, 32, 24, c.maxHeight * .6),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final (i, line) in lines.indexed)
                  Semantics(
                    key: _keys[i],
                    selected: i == _line,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () {
                        player.seek(line.at);
                        setState(() => _follow = true);
                      },
                      child: Container(
                        width: double.infinity,
                        constraints: const BoxConstraints(minHeight: 44),
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: _Line(line, size: widget.size, state: i.compareTo(_line), at: _at),
                      ),
                    ),
                  ),
              ]),
            ),
          ),
        ),
      ),
      if (!_follow)
        Positioned(
          bottom: 12,
          left: 0,
          right: 0,
          child: Center(
            child: FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size(44, 44)),
              onPressed: () {
                setState(() => _follow = true);
                _show();
              },
              icon: const Icon(Icons.my_location_rounded, size: 19),
              label: const Text('Current line'),
            ),
          ),
        ),
    ]);
  }
}

class _Line extends StatelessWidget {
  const _Line(this.line, {required this.size, required this.state, required this.at});
  final double size;
  final LyricLine line;

  /// Negative for sung lines, zero for the current one, positive for later ones.
  final int state;
  final ValueNotifier<Duration> at;

  /// Applied to the whole line. See-through ink would show bright marks where the
  /// letters of Punjabi, Hindi and other joined scripts overlap.
  static const _dim = .62;

  @override
  Widget build(BuildContext context) {
    final now = state == 0;
    // Both sizes share one style and only scale, so lines never re-wrap while singing.
    final style = TextStyle(fontSize: size, height: 35 / 27, fontWeight: FontWeight.w700, letterSpacing: -.2);
    if (line.text.trim().isEmpty) {
      return Opacity(opacity: now ? 1 : _dim, child: Text('♪', style: style, semanticsLabel: 'Music'));
    }
    final direction = _direction(line.text), right = direction == TextDirection.rtl;
    final Widget text = now && line.words.length > 1
        ? ValueListenableBuilder(
            valueListenable: at,
            builder: (_, p, _) => Text.rich(
              TextSpan(children: [
                for (final w in line.words)
                  TextSpan(text: w.text, style: TextStyle(color: w.at <= p ? Shade.text : const Color(0xFFBDB6BA))),
              ]),
              style: style,
              textDirection: direction,
            ),
          )
        : Text(line.text, style: style, textDirection: direction);
    return AnimatedScale(
      scale: now ? 1.06 : 1,
      alignment: right ? Alignment.centerRight : Alignment.centerLeft,
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      // Room for the current line to grow without passing the margin.
      child: Padding(
        padding: EdgeInsets.only(left: right ? 22 : 0, right: right ? 0 : 22),
        child: AnimatedOpacity(opacity: now ? 1 : _dim, duration: const Duration(milliseconds: 220), child: text),
      ),
    );
  }
}
