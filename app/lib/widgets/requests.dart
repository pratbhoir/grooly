import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/models.dart';
import '../core/requests.dart';
import '../core/theme.dart';
import 'common.dart';
import 'cover.dart';
import 'playlists.dart';
import 'track_menu.dart';

const liveColour = Color(0xFF8FB4EA), liveText = Color(0xFFA9C7F3), warnColour = Color(0xFFF5C56B);

Color moodColour(Mood m) => switch (m) { Mood.live => liveText, Mood.warn => warnColour, Mood.plain => Shade.soft };

/// Letters so large that things beside each other should go below each other.
bool roomy(BuildContext context) => MediaQuery.textScalerOf(context).scale(1) > 1.4;

/// Asks the server again and again, but only while somebody can see the page.
mixin Refreshing<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  Timer? _next;

  /// How long to wait before the next time.
  Duration get pace;
  void refresh();

  @override
  void initState() {
    super.initState();
    _plan();
  }

  bool get _seen {
    final s = WidgetsBinding.instance.lifecycleState;
    return (s == null || s == AppLifecycleState.resumed) && TickerMode.getValuesNotifier(context).value.enabled;
  }

  void _plan([bool soon = false]) => _next = Timer(soon ? const Duration(seconds: 2) : pace, () {
        if (!mounted) return;
        final seen = _seen;
        if (seen) refresh();
        // A page that comes back into view should not be old for long.
        _plan(!seen);
      });

  @override
  void dispose() {
    _next?.cancel();
    super.dispose();
  }
}

/// How far a request is: here, being downloaded, and what needs somebody.
class Stages extends StatelessWidget {
  const Stages(this.w, {super.key, this.now = 0, this.height = 6});
  final Wish w;

  /// How much of the song in the making is done, from 0 to 1.
  final double now;
  final double height;

  @override
  Widget build(BuildContext context) {
    final all = w.total < 1 ? 1 : w.total;
    int part(num n) => (n * 1000).round();
    final parts = [
      (part(w.here), Shade.text),
      (part(now), liveColour),
      (part(w.look + w.fresh), warnColour),
      (part((all - w.here - now - w.look - w.fresh).clamp(0, all)), Colors.transparent),
    ];
    return Semantics(
      label: '${w.here} of ${w.total} ready',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(height / 2),
        child: SizedBox(
          height: height,
          child: ColoredBox(
            color: const Color(0x29FFFFFF),
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final (n, colour) in parts)
                if (n > 0) Expanded(flex: n, child: ColoredBox(color: colour)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// A person, as a circle with the first letter of their name.
class Face extends StatelessWidget {
  const Face(this.name, {super.key, this.size = 32});
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final hue = name.codeUnits.fold(9, (h, c) => (h * 31 + c) % 360).toDouble();
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(shape: BoxShape.circle, color: HSLColor.fromAHSL(1, hue, .78, .8).toColor()),
        child: Text(
          name.trim().isEmpty ? '' : name.trim().characters.first.toUpperCase(),
          textScaler: TextScaler.noScaling,
          style: TextStyle(fontSize: size * .44, height: 1, fontWeight: FontWeight.w700, color: const Color(0xFF10131A)),
        ),
      ),
    );
  }
}

/// The picture of the link, or the covers of the songs that are here.
class WishArt extends StatelessWidget {
  const WishArt(this.w, {super.key, required this.size, this.radius = 8});
  final Wish w;
  final double size, radius;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: w.picture.isNotEmpty && w.covers.length < 4
            ? LinkCover(w.picture, title: w.name, size: size)
            : PlaylistArt(w.covers, size: size, radius: radius),
      );
}

/// How far a request is, in words, with what needs somebody in yellow.
class HowFar extends StatelessWidget {
  const HowFar(this.w, {super.key, required this.owner, this.still = '', this.getting = 0});
  final Wish w;
  final bool owner;
  final String still;
  final int getting;

  @override
  Widget build(BuildContext context) {
    // A number stays with its word.
    final needs = whatNeeds(w, owner: owner).replaceAllMapped(RegExp(r'(\d+) '), (m) => '${m[1]}\u00a0');
    return Text.rich(
      TextSpan(children: [
        if (w.state == 'asked' && !owner) const TextSpan(text: 'Waiting for the owner · '),
        TextSpan(text: howFar(w, still: still, getting: getting)),
        if (needs.isNotEmpty) TextSpan(text: ' · $needs', style: const TextStyle(color: warnColour)),
      ]),
      style: const TextStyle(fontSize: 14, height: 20 / 14, color: Color(0xFFDDDDDD)),
    );
  }
}

/// Says that a playlist is tracked, or that somebody would like it to be.
class TrackedMark extends StatelessWidget {
  const TrackedMark(this.w, {super.key});
  final Wish w;

  static bool has(Wish w) => isTracked(w) || w.wanted;

  @override
  Widget build(BuildContext context) {
    final on = isTracked(w), colour = on && w.trouble.isEmpty ? Shade.text : warnColour;
    return Align(
      alignment: Alignment.centerLeft,
      child: DecoratedBox(
        decoration: BoxDecoration(color: colour.withValues(alpha: .13), borderRadius: BorderRadius.circular(12)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 10, 4),
          child: Row(mainAxisSize: MainAxisSize.min, spacing: 5, children: [
            Icon(Icons.track_changes_rounded, size: 14, color: colour),
            Flexible(
              child: Text(on ? 'Tracked' : 'Tracking asked for',
                  style: TextStyle(fontSize: 12.5, height: 16 / 12.5, fontWeight: FontWeight.w500, color: colour)),
            ),
          ]),
        ),
      ),
    );
  }
}

/// The owner says what happens to songs that are added to a playlist later. [value] is null before
/// there is an answer.
class TrackHow extends StatelessWidget {
  const TrackHow(this.value, {super.key, required this.onChanged});
  final String? value;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 4, children: [
        Wrap(spacing: 8, children: [
          for (final (mode, label) in trackModes)
            Pill(label, on: value == mode, onTap: value == mode || onChanged == null ? null : () => onChanged!(mode)),
        ]),
        if (value != null) Text(trackMeans(value!), style: Type.second),
      ]);
}

/// A sheet with a title, a few words and buttons. Gives the answer of the button, or nothing.
Future<T?> _question<T>(BuildContext context, String title, String text, List<(String, T)> answers) => showModalBottomSheet<T>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Semantics(header: true, child: Text(title, style: Type.section)),
            const SizedBox(height: 6),
            Text(text, style: Type.second.copyWith(fontSize: 15, height: 1.45)),
            const SizedBox(height: 18),
            for (final (i, (label, answer)) in answers.indexed)
              Padding(
                padding: EdgeInsets.only(top: i == 0 ? 0 : 10),
                child: FilledButton(style: i == 0 ? whiteButton : greyButton, onPressed: () => Navigator.pop(context, answer), child: Text(label, textAlign: TextAlign.center)),
              ),
          ]),
        ),
      ),
    );

/// Tracking is switched on later, and the playlist got songs in the meantime. Gives skip or take.
Future<String?> askMissed(BuildContext context, int songs, List<String> names, {required String mode, required bool owner}) {
  final it = songs == 1 ? 'it' : 'them', those = songs == 1 ? 'that one' : 'those';
  final some = [names.map((n) => '"$n"').join(', '), if (songs > names.length) 'and ${songs - names.length} more'].join(' ');
  return _question(
    context,
    '${plural(songs, 'song')} ${songs == 1 ? 'was' : 'were'} added meanwhile',
    '$some. ${mode == 'auto' ? 'Get $it too?' : owner ? 'Do you want to see $it too?' : 'Ask for $it too?'}',
    [('Only from now on', 'skip'), (mode == 'auto' ? 'Get $those too' : owner ? 'Show me $those too' : 'Ask for $those too', 'take')],
  );
}

/// A tracked request goes to the archive. Gives whether tracking stops too.
Future<bool?> askUntrack(BuildContext context, Wish w) => _question(
      context,
      'Stop tracking "${w.name}" too?',
      'Songs that are here stay either way. If you keep tracking it, the request comes back when new songs are added.',
      [('Archive and stop tracking', true), ('Archive, but keep tracking', false)],
    );

final dangerButton = whiteButton.copyWith(
  backgroundColor: const WidgetStatePropertyAll(Color(0xFFFFB4A8)),
  foregroundColor: const WidgetStatePropertyAll(Color(0xFF2A0C08)),
);

/// Asks before requests are deleted, deletes them, and offers Undo. Gives whether they are gone.
Future<bool> deleteWishes(BuildContext context, List<Wish> l, {required bool owner}) async {
  // The page may close before Undo is pressed.
  final all = ProviderScope.containerOf(context, listen: false), app = all.read(appProvider);
  final messages = ScaffoldMessenger.of(context);
  final cancel = isCancel(l, owner: owner), one = l.length == 1;
  final what = whatDeleting(l, me: app.session.value?.user ?? '', owner: owner);
  final yes = await showModalBottomSheet<bool>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Semantics(
            header: true,
            child: Text(cancel ? 'Cancel "${l.single.name}"?' : one ? 'Delete "${l.single.name}"?' : 'Delete ${plural(l.length, 'request')}?', style: Type.section),
          ),
          const SizedBox(height: 14),
          for (final w in what)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 14, children: [
                Icon(w.stays ? Icons.check_rounded : Icons.close_rounded, size: 21, color: w.stays ? Shade.text : Shade.soft),
                Expanded(child: Text(w.text, style: const TextStyle(fontSize: 15, height: 1.4))),
              ]),
            ),
          const SizedBox(height: 10),
          BigButtons([
            FilledButton(style: greyButton, onPressed: () => Navigator.pop(context, false), child: const Text('Keep')),
            FilledButton(
              style: dangerButton,
              onPressed: () => Navigator.pop(context, true),
              child: Text(cancel ? 'Cancel the request' : l.any((w) => w.state == 'approved') ? 'Stop and delete' : 'Delete', textAlign: TextAlign.center),
            ),
          ]),
        ]),
      ),
    ),
  );
  if (yes != true) return false;
  void again() => all
    ..invalidate(wishesProvider)
    ..invalidate(fetchingProvider);
  void tell(String text, [SnackBarAction? action]) => messages
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), duration: Duration(seconds: action == null ? 3 : 8), persist: false, action: action));
  final ids = [for (final w in l) w.id];
  try {
    final undo = await app.api.deleteWishes(ids);
    tell(
      cancel ? 'Request cancelled' : one ? '"${l.single.name}" was deleted' : '${plural(l.length, 'request')} deleted',
      !undo
          ? null
          : SnackBarAction(
              label: 'Undo',
              onPressed: () async {
                try {
                  await app.api.undeleteWishes(ids);
                  tell('Brought back');
                } on Exception catch (e) {
                  tell('$e');
                }
                again();
              },
            ),
    );
    again();
    return true;
  } on Exception catch (e) {
    tell('$e');
    again();
    return false;
  }
}

/// How many requests wait for the owner.
class WaitingCount extends StatelessWidget {
  const WaitingCount(this.n, {super.key});
  final int n;
  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minWidth: 20),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(color: const Color(0xFFFFD166), borderRadius: BorderRadius.circular(12)),
        child: Text(
          n > 99 ? '99+' : '$n',
          semanticsLabel: '$n waiting for you',
          textAlign: TextAlign.center,
          textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.4),
          style: const TextStyle(fontSize: 12, height: 16 / 12, fontWeight: FontWeight.w700, color: Color(0xFF141414)),
        ),
      );
}

/// A dark box with rounded corners.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.onTap, this.padding = const EdgeInsets.all(14)});
  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(gutter, 0, gutter, 12),
        child: Material(
          color: Shade.bar,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: InkWell(onTap: onTap, child: Padding(padding: padding, child: child)),
        ),
      );
}

/// Buttons that go to the next line when there is no room.
class Buttons extends StatelessWidget {
  const Buttons(this.children, {super.key});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Wrap(spacing: 10, children: children);
}

/// Buttons side by side, or below each other with large letters. The last one is the widest.
class BigButtons extends StatelessWidget {
  const BigButtons(this.children, {super.key, this.even = false});
  final List<Widget> children;
  final bool even;

  @override
  Widget build(BuildContext context) => roomy(context)
      ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 10, children: children.reversed.toList())
      : Row(spacing: 10, children: [
          for (final (i, c) in children.indexed) Expanded(flex: !even && children.length > 1 && i == children.length - 1 ? 2 : 1, child: c),
        ]);
}

final greyButton = FilledButton.styleFrom(backgroundColor: const Color(0xFF2F2F2F), foregroundColor: Shade.text, padding: const EdgeInsets.symmetric(horizontal: 12));
final whiteButton = FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 12));

/// Asks before something that cannot simply be taken back.
Future<bool> sure(BuildContext context, {required String title, required String text, required String button}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Back')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: Text(button)),
        ],
      ),
    ) ??
    false;

/// Asks why a request is rejected. Gives nothing when the owner goes back.
Future<String?> askWhy(BuildContext context, Wish w) => showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _Why(w),
    );

class _Why extends StatefulWidget {
  const _Why(this.w);
  final Wish w;
  @override
  State<_Why> createState() => _WhyState();
}

class _WhyState extends State<_Why> {
  static const _reasons = ['Too many songs', 'We have it already', 'Not for this library', 'Too long'];
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.w, later = w.state != 'asked';
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Semantics(
              header: true,
              child: Text(later ? 'Leave out the new songs of "${w.name}"?' : 'Reject "${w.name}"?', style: Type.section),
            ),
            const SizedBox(height: 6),
            Text(
              later
                  ? 'The songs that are here stay. Grooly does not ask about these again.'
                  : '${w.by} sees your reason and can change the list and ask again.',
              style: Type.second,
            ),
            const SizedBox(height: 14),
            if (!later)
              Wrap(spacing: 8, children: [
                for (final r in _reasons)
                  Pill(r, on: _text.text == r, onTap: () => setState(() => _text.text = _text.text == r ? '' : r)),
              ]),
            const SizedBox(height: 10),
            TextField(
              controller: _text,
              minLines: 1,
              maxLines: 4,
              onChanged: (_) => setState(() {}),
              inputFormatters: [LengthLimitingTextInputFormatter(300)],
              decoration: const InputDecoration(labelText: 'Your message, if you like'),
            ),
            const SizedBox(height: 16),
            BigButtons([
              FilledButton(style: greyButton, onPressed: () => Navigator.pop(context), child: const Text('Back')),
              FilledButton(
                style: whiteButton,
                onPressed: () => Navigator.pop(context, _text.text.trim()),
                child: Text(later ? 'Leave them out' : 'Reject'),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}

/// Lets the owner choose which recording a song should be. Gives its video.
Future<String?> chooseRecording(BuildContext context, Piece p) => showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _Recordings(p),
    );

class _Recordings extends ConsumerStatefulWidget {
  const _Recordings(this.p);
  final Piece p;
  @override
  ConsumerState<_Recordings> createState() => _RecordingsState();
}

class _RecordingsState extends ConsumerState<_Recordings> {
  final _words = TextEditingController();
  List<Offer>? _offers;
  String? _error;
  var _last = 0;

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final n = ++_last;
    setState(() {
      _offers = null;
      _error = null;
    });
    try {
      final r = await ref.read(appProvider).api.offers(widget.p.id, _words.text.trim());
      if (!mounted || n != _last) return;
      setState(() {
        _offers = r.offers;
        if (_words.text.trim().isEmpty) _words.text = r.words;
      });
    } on Exception catch (e) {
      if (mounted && n == _last) setState(() => _error = '$e');
    }
  }

  Future<void> _listen(Offer o) async {
    if (!await ref.read(appProvider).shared.visit(o.address) && mounted) {
      setState(() => _error = 'No app on this phone can open YouTube Music links');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.p;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .8),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.only(bottom: 16), children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Semantics(header: true, child: Text('Which recording is "${p.title}"?', style: Type.section)),
                const SizedBox(height: 4),
                Text([if (p.artist.isNotEmpty) p.artist, if (p.seconds > 0) clock(Duration(seconds: p.seconds))].join(' · '), style: Type.second),
                const SizedBox(height: 14),
                TextField(
                  controller: _words,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _search(),
                  inputFormatters: [LengthLimitingTextInputFormatter(200)],
                  decoration: InputDecoration(
                    hintText: 'Artist and title',
                    suffixIcon: IconButton(onPressed: _search, tooltip: 'Search', icon: const Icon(Icons.search_rounded)),
                  ),
                ),
                const SizedBox(height: 8),
              ]),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                child: Semantics(liveRegion: true, child: Text(_error!, style: const TextStyle(color: warnColour, height: 1.4))),
              ),
            if (_offers == null && _error == null) const Busy(),
            if (_offers?.isEmpty ?? false)
              const Padding(padding: EdgeInsets.fromLTRB(20, 16, 20, 16), child: Text('Nothing found. Try other words.', style: Type.second)),
            for (final o in _offers ?? const <Offer>[])
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 16, 4),
                child: Row(children: [
                  IconButton(
                    onPressed: () => _listen(o),
                    tooltip: 'Listen to ${o.title} by ${o.artist} on YouTube Music',
                    icon: const Icon(Icons.play_circle_outline_rounded, size: 28),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 1, children: [
                      Text(o.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: Type.title),
                      Text(
                        [o.artist, o.album, if (o.seconds > 0) clock(Duration(seconds: o.seconds))].where((e) => e.isNotEmpty).join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Type.second,
                      ),
                      if (o.sure) const Text('Name and length fit', style: TextStyle(fontSize: 13, height: 1.4, color: Color(0xFF9FD8A8))),
                    ]),
                  ),
                  const SizedBox(width: 10),
                  Semantics(label: 'Use ${o.title} by ${o.artist}', excludeSemantics: true, button: true, onTap: () => Navigator.pop(context, o.video), child: Pill('Use', on: o.sure, onTap: () => Navigator.pop(context, o.video))),
                ]),
              ),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: Text('To use a file of your own, open this request on the web page of your server.', style: Type.second),
            ),
          ]),
        ),
      ),
    );
  }
}

/// What can be done with one song of a request.
typedef PieceAction = ({IconData icon, String label, VoidCallback run});

Future<void> showPiece(BuildContext context, Piece p, String state, Mood mood, List<PieceAction> actions, {String why = ''}) =>
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 10, children: [
                MenuHead(art: PieceArt(p, size: 54), title: p.title, subtitle: p.artist.isEmpty ? 'Artist not known' : p.artist),
                Text(why.isEmpty ? state : '$state. $why', style: TextStyle(fontSize: 14, height: 1.4, color: mood == Mood.plain ? const Color(0xFFDDDDDD) : moodColour(mood))),
              ]),
            ),
            for (final a in actions)
              MenuItem(a.icon, a.label, () {
                Navigator.pop(context);
                a.run();
              }),
          ]),
        ),
      ),
    );

/// The cover of a song that is here, or an empty place for one that is not.
class PieceArt extends StatelessWidget {
  const PieceArt(this.p, {super.key, this.size = 48});
  final Piece p;
  final double size;

  @override
  Widget build(BuildContext context) => p.song == null
      ? Container(
          width: size,
          height: size,
          decoration: BoxDecoration(color: Shade.raised, borderRadius: BorderRadius.circular(4)),
          child: Icon(Icons.graphic_eq_rounded, size: size * .42, color: const Color(0xFF8F8F8F)),
        )
      : Cover(image: p.song!.image, albumId: p.song!.albumId, size: size);
}
