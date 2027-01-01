import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../player/player.dart';

const gutter = 16.0;

void say(BuildContext context, String text, {String? action, VoidCallback? onAction, int seconds = 3}) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(text),
        duration: Duration(seconds: seconds),
        persist: false,
        action: action == null ? null : SnackBarAction(label: action, onPressed: onAction!),
      ),
    );
}

/// The rounded filter and action chips. The touch area is 44 high, the shape 36.
class Pill extends StatelessWidget {
  const Pill(this.label, {super.key, this.icon, this.on = false, this.round = false, this.onTap, this.progress});
  final String label;
  final IconData? icon;
  final bool on, round;
  final VoidCallback? onTap;

  /// Draws a small ring in place of the icon while something is under way.
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final fg = on ? Shade.onWhite : Shade.text;
    final radius = BorderRadius.circular(round ? 22 : 12);
    return Semantics(
      button: true,
      selected: on,
      child: InkResponse(
        onTap: onTap,
        containedInkWell: true,
        highlightShape: BoxShape.rectangle,
        borderRadius: radius,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              constraints: const BoxConstraints(minHeight: 36),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(color: on ? Shade.text : Shade.chip, borderRadius: radius),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (progress != null) ...[
                    SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(
                        value: progress == 0 ? null : progress,
                        strokeWidth: 2,
                        color: fg,
                        backgroundColor: fg.withValues(alpha: .25),
                      ),
                    ),
                    const SizedBox(width: 9),
                  ] else if (icon != null) ...[
                    Icon(icon, size: 20, color: fg),
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: fg),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A row of chips that scrolls to the screen edges.
class PillStrip extends StatelessWidget {
  const PillStrip(this.children, {super.key, this.padding = gutter});
  final List<Widget> children;
  final double padding;
  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    heightFactor: 1,
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.symmetric(horizontal: padding),
      child: Row(spacing: 8, children: children),
    ),
  );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.action, this.onAction, this.onMore, this.top = 20});
  final String text;
  final String? action;
  final VoidCallback? onAction, onMore;
  final double top;

  @override
  Widget build(BuildContext context) {
    // With large text the button goes under the heading, so the heading keeps its width.
    final stacked = action != null && MediaQuery.textScalerOf(context).scale(1) > 1.4;
    final heading = Semantics(header: true, child: Text(text, style: Type.section));
    final row = Row(
      children: [
        if (stacked) const Spacer() else Expanded(child: heading),
        if (action != null)
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: OutlinedButton(
              onPressed: onAction,
              style: OutlinedButton.styleFrom(
                foregroundColor: Shade.text,
                side: const BorderSide(color: Color(0xFF4A4A4A)),
                shape: const StadiumBorder(),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                minimumSize: const Size(44, 32),
                tapTargetSize: MaterialTapTargetSize.padded,
                textStyle: const TextStyle(fontFamily: 'Roboto', fontSize: 14, fontWeight: FontWeight.w500),
              ),
              child: Text(action!),
            ),
          ),
        if (onMore != null)
          IconButton(onPressed: onMore, tooltip: 'See all: $text', icon: const Icon(Icons.chevron_right_rounded)),
      ],
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, top, 4, 4),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: stacked ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading, row]) : row,
      ),
    );
  }
}

/// Shows how a list is sorted, and changes it.
class SortButton extends StatelessWidget {
  const SortButton(this.options, this.value, this.onChanged, {super.key});
  final Map<String, String> options;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(left: 6),
        child: PopupMenuButton<String>(
          initialValue: value,
          onSelected: onChanged,
          tooltip: 'Sort',
          color: Shade.raised,
          itemBuilder: (_) => [
            for (final e in options.entries) PopupMenuItem(value: e.key, child: Text(e.value)),
          ],
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
                Text(options[value]!,
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: Color(0xFFC4C4C4))),
                const Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: Color(0xFFC4C4C4)),
              ]),
            ),
          ),
        ),
      );
}

/// Always means "on this phone".
class SavedTick extends StatelessWidget {
  const SavedTick({super.key});
  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.only(right: 6),
    child: Icon(Icons.download_done_rounded, size: 16, color: Shade.soft, semanticLabel: 'On this phone'),
  );
}

/// Next to a song that is here by itself, not because somebody downloaded it.
class KeptMark extends StatelessWidget {
  const KeptMark({super.key});
  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.only(right: 6),
    child: Icon(Icons.autorenew_rounded, size: 16, color: Shade.soft, semanticLabel: 'Kept automatically'),
  );
}

/// Shows [data], or a calm loading, empty or error state.
class Loaded<T> extends StatelessWidget {
  const Loaded(this.value, {super.key, required this.data, required this.onRetry, this.loading});
  final AsyncValue<T> value;
  final Widget Function(T) data;
  final VoidCallback onRetry;
  final Widget? loading;

  @override
  Widget build(BuildContext context) => switch (value) {
    // Content already on screen stays there while it refreshes or fails to.
    // An empty answer is still an answer, so this asks whether there is one, not what it is.
    AsyncValue(hasValue: true, :final value) => data(value as T),
    AsyncValue(:final error?) => Message(
      icon: error is Unreachable ? Icons.cloud_off_rounded : Icons.error_outline_rounded,
      title: error is Unreachable ? 'Can\'t reach your server' : 'That didn\'t work',
      text: error is Unreachable
          ? 'Check that it is running and that this phone is on the same network. Music on this phone still plays.'
          : '$error',
      action: 'Try again',
      onAction: onRetry,
    ),
    _ => loading ?? const Busy(),
  };
}

class Busy extends StatelessWidget {
  const Busy({super.key});
  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.all(48),
    child: Center(child: CircularProgressIndicator(strokeWidth: 2.5)),
  );
}

class Message extends StatelessWidget {
  const Message({super.key, required this.icon, required this.title, required this.text, this.action, this.onAction});
  final IconData icon;
  final String title, text;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 48),
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 44, color: Shade.soft),
          const SizedBox(height: 16),
          Text(title, textAlign: TextAlign.center, style: Type.section),
          const SizedBox(height: 8),
          Text(text, textAlign: TextAlign.center, style: Type.second.copyWith(fontSize: 15, height: 1.45)),
          if (action != null) ...[const SizedBox(height: 22), FilledButton(onPressed: onAction, child: Text(action!))],
        ],
      ),
    ),
  );
}

/// White round play button.
class PlayButton extends StatelessWidget {
  const PlayButton({super.key, required this.onPressed, this.size = 56, this.playing = false, this.busy = false});
  final VoidCallback? onPressed;
  final double size;
  final bool playing, busy;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    enabled: onPressed != null,
    label: playing ? 'Pause' : 'Play',
    excludeSemantics: true,
    onTap: onPressed,
    child: Material(
      color: onPressed == null ? Colors.white30 : Shade.text,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        splashColor: Colors.black12,
        highlightColor: Colors.black12,
        onTap: onPressed,
        child: SizedBox.square(
          dimension: size,
          child: busy
              ? Padding(
                  padding: EdgeInsets.all(size * .3),
                  child: const CircularProgressIndicator(strokeWidth: 3, color: Shade.onWhite),
                )
              : AnimatedSwitcher(
                  duration: const Duration(milliseconds: 140),
                  transitionBuilder: fading,
                  child: Icon(
                    playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    key: ValueKey(playing),
                    size: size * .56,
                    color: Shade.onWhite,
                  ),
                ),
        ),
      ),
    ),
  );
}

/// Fades one thing into another. The usual fade names each copy after its key, and two copies
/// with one name break the page when something changes and changes back before the fade ends.
Widget fading(Widget child, Animation<double> a) => FadeTransition(opacity: a, child: child);

/// Buttons at the left, then shuffle and play, as on album pages.
class ActionBar extends ConsumerWidget {
  const ActionBar({super.key, required this.tracks, required this.source, this.leading = const [], this.onPlay});
  final List<Track> tracks;
  final PlaySource source;
  final List<Widget> leading;

  /// Starts something other than just [tracks].
  final void Function({bool shuffle})? onPlay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.watch(appProvider).player;
    final here =
        source.code.isNotEmpty && ref.watch(nowProvider.select((n) => n.source.code == source.code && n.track != null));
    final playing = here && ref.watch(playingProvider);
    final list = playable(ref, tracks);
    final start = onPlay ??
        (list.isEmpty ? null : ({bool shuffle = false}) => player.playAll(list, source, shuffle: shuffle));
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, gutter, 8),
      child: Row(
        children: [
          ...leading,
          const Spacer(),
          IconButton(
            onPressed: start == null ? null : () => start(shuffle: true),
            tooltip: 'Shuffle',
            icon: const Icon(Icons.shuffle_rounded, size: 26),
          ),
          const SizedBox(width: 8),
          PlayButton(
            playing: playing,
            onPressed: here
                ? () => playing ? player.pause() : player.play()
                : start,
          ),
        ],
      ),
    );
  }
}

/// With the server away, only songs on the phone can play.
List<Track> playable(WidgetRef ref, List<Track> tracks) {
  if (ref.watch(reachableProvider)) return tracks;
  ref.watch(downloadsProvider);
  ref.watch(aheadProvider);
  ref.watch(shelfProvider);
  return [
    for (final t in tracks)
      if (ref.read(appProvider).here(t)) t,
  ];
}

/// Plays [tracks] from [t], leaving out songs that cannot play right now.
void playFrom(WidgetRef ref, List<Track> tracks, Track t, PlaySource source) {
  final app = ref.read(appProvider);
  final list = app.reachable.value
      ? tracks
      : [
          for (final e in tracks)
            if (app.here(e)) e,
        ];
  final i = list.indexWhere((e) => identical(e, t));
  app.player.playAll(list, source, start: i < 0 ? 0 : i);
}
