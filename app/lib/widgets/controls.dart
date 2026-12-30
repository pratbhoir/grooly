import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../player/player.dart';
import 'common.dart';

/// The seek bar with its two times. The song moves only when the finger lifts.
class SeekBar extends ConsumerStatefulWidget {
  const SeekBar({super.key, this.middle});

  /// Shown between the two times.
  final Widget? middle;
  @override
  ConsumerState<SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends ConsumerState<SeekBar> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final player = ref.watch(appProvider).player;
    final entry = ref.watch(nowProvider.select((n) => n.entry));
    ref.listen(nowProvider.select((n) => n.entry?.id), (_, _) => setState(() => _drag = null));
    final position = ref.watch(positionProvider).value ?? Duration.zero;
    // The file knows its length better than the tag does.
    final total = (player.duration ?? entry?.track.duration ?? Duration.zero).inMilliseconds.toDouble();
    final at = (_drag ?? position.inMilliseconds.toDouble()).clamp(0.0, total <= 0 ? 0.0 : total);
    const times = TextStyle(
      fontSize: 13,
      height: 16 / 13,
      color: Color(0xFFD0D0D0),
      fontFeatures: [FontFeature.tabularFigures()],
    );
    return Column(mainAxisSize: MainAxisSize.min, children: [
      SliderTheme(
        data: SliderThemeData(
          trackHeight: 4,
          activeTrackColor: Shade.text,
          inactiveTrackColor: const Color(0x38FFFFFF),
          thumbColor: Shade.text,
          overlayColor: Colors.white12,
          thumbShape: RoundSliderThumbShape(enabledThumbRadius: _drag == null ? 6 : 8, elevation: 0, pressedElevation: 0),
          overlayShape: const RoundSliderOverlayShape(overlayRadius: 20),
          trackShape: const _FullWidthTrack(),
          padding: EdgeInsets.zero,
        ),
        child: SizedBox(
          height: 32,
          child: Slider(
            max: total <= 0 ? 1 : total,
            value: at,
            semanticFormatterCallback: (v) => clock(Duration(milliseconds: v.round())),
            onChangeStart: total <= 0 ? null : (v) => setState(() => _drag = v),
            onChanged: total <= 0 ? null : (v) => setState(() => _drag = v),
            onChangeEnd: (v) async {
              await player.seek(Duration(milliseconds: v.round()));
              if (mounted) setState(() => _drag = null);
            },
          ),
        ),
      ),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(clock(Duration(milliseconds: at.round())), style: times),
        Expanded(child: Center(heightFactor: 1, child: widget.middle)),
        Text(clock(Duration(milliseconds: total.round())), style: times),
      ]),
    ]);
  }
}

class _FullWidthTrack extends RoundedRectSliderTrackShape {
  const _FullWidthTrack();
  @override
  Rect getPreferredRect({
    required RenderBox parentBox,
    Offset offset = Offset.zero,
    required SliderThemeData sliderTheme,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) {
    final h = sliderTheme.trackHeight ?? 4;
    return Rect.fromLTWH(offset.dx, offset.dy + (parentBox.size.height - h) / 2, parentBox.size.width, h);
  }
}

class Transport extends ConsumerWidget {
  const Transport({super.key, this.size = 70});
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.watch(appProvider).player;
    final n = ref.watch(nowProvider);
    final playing = ref.watch(playingProvider);
    final busy = ref.watch(busyProvider);
    final last = n.upNext.isEmpty && n.repeat != Repeat.all;

    return Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
      _Toggle(
        on: n.shuffled,
        tip: n.shuffled ? 'Shuffle is on' : 'Shuffle is off',
        icon: Icons.shuffle_rounded,
        onPressed: player.toggleShuffle,
      ),
      IconButton(
        onPressed: player.skipToPrevious,
        tooltip: 'Previous song',
        constraints: const BoxConstraints(minWidth: 56, minHeight: 56),
        icon: const Icon(Icons.skip_previous_rounded, size: 42),
      ),
      PlayButton(size: size, playing: playing, busy: busy, onPressed: playing ? player.pause : player.play),
      IconButton(
        onPressed: last ? null : player.skipToNext,
        tooltip: 'Next song',
        constraints: const BoxConstraints(minWidth: 56, minHeight: 56),
        icon: const Icon(Icons.skip_next_rounded, size: 42),
      ),
      _Toggle(
        on: n.repeat != Repeat.off,
        tip: switch (n.repeat) {
          Repeat.off => 'Repeat is off',
          Repeat.all => 'Repeating the queue',
          Repeat.one => 'Repeating this song',
        },
        icon: n.repeat == Repeat.one ? Icons.repeat_one_rounded : Icons.repeat_rounded,
        onPressed: player.cycleRepeat,
      ),
    ]);
  }
}

/// Brighter with a dot below when on, so the state does not rest on colour alone.
class _Toggle extends StatelessWidget {
  const _Toggle({required this.on, required this.tip, required this.icon, required this.onPressed});
  final bool on;
  final String tip;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
        toggled: on,
        child: Stack(alignment: Alignment.center, children: [
          IconButton(
            onPressed: onPressed,
            tooltip: tip,
            icon: Icon(icon, size: 26, color: on ? Shade.text : const Color(0xB3FFFFFF)),
          ),
          if (on)
            const Positioned(
              bottom: 5,
              child: SizedBox.square(
                dimension: 4,
                child: DecoratedBox(decoration: BoxDecoration(color: Shade.text, shape: BoxShape.circle)),
              ),
            ),
        ]),
      );
}

Future<void> showSleepTimer(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => const _SleepSheet(),
    );

/// Rebuilds [builder] as the sleep timer runs. Its text is null while there is no timer.
class SleepClock extends ConsumerStatefulWidget {
  const SleepClock({super.key, required this.builder});
  final Widget Function(BuildContext, String?) builder;
  @override
  ConsumerState<SleepClock> createState() => _SleepClockState();
}

class _SleepClockState extends ConsumerState<SleepClock> {
  late final Timer _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 5), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = ref.watch(appProvider).player;
    return ListenableBuilder(
      listenable: Listenable.merge([p.sleepAt, p.atEndOfSong]),
      builder: (context, _) {
        final at = p.sleepAt.value;
        final left = at == null ? 0 : (at.difference(DateTime.now()).inSeconds / 60).ceil().clamp(1, 999);
        return widget.builder(context, at != null ? 'Stops in $left min' : p.atEndOfSong.value ? 'Stops after this song' : null);
      },
    );
  }
}

class _SleepSheet extends ConsumerWidget {
  const _SleepSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.watch(appProvider).player;
    // Rebuilt every few seconds, so "left" stays right.
    ref.watch(positionProvider.select((v) => v.value?.inSeconds ?? 0));
    Widget option(String text, VoidCallback f, {bool on = false, String? note}) => Semantics(
          selected: on,
          child: ListTile(
            minTileHeight: 54,
            title: Text(text, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
            trailing: on ? const Icon(Icons.check_rounded) : note == null ? null : Text(note, style: Type.second),
            contentPadding: const EdgeInsets.symmetric(horizontal: 24),
            onTap: () {
              f();
              Navigator.pop(context);
            },
          ),
        );
    return SafeArea(
      child: SingleChildScrollView(
        child: SleepClock(builder: (context, text) {
          final length = player.duration ?? player.now.value.track?.duration;
          final left = length == null ? null : length - player.position;
          return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 10),
              child: Row(spacing: 16, children: [
                const Icon(Icons.bedtime_outlined, size: 26),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(text ?? 'Sleep timer', style: Type.section),
                    Text(
                      player.atEndOfSong.value ? 'The next song waits for you' : 'The music fades out, then stops',
                      style: Type.second,
                    ),
                  ]),
                ),
              ]),
            ),
            for (final m in const [15, 30, 45, 60])
              option(
                m == 60 ? '1 hour' : '$m minutes',
                () => player.sleepAfter(Duration(minutes: m)),
                on: player.sleepAt.value != null && player.sleepLength?.inMinutes == m,
              ),
            if (player.now.value.track != null)
              option(
                'When this song ends',
                player.sleepAtEnd,
                on: player.atEndOfSong.value,
                note: left == null || left.isNegative ? null : '${clock(left)} left',
              ),
            if (text != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 8),
                child: Row(spacing: 10, children: [
                  Expanded(
                    child: FilledButton(
                      onPressed: () {
                        player.cancelSleep();
                        Navigator.pop(context);
                      },
                      style: FilledButton.styleFrom(backgroundColor: Shade.raised, foregroundColor: Shade.text),
                      child: const Text('Turn off'),
                    ),
                  ),
                  if (player.sleepAt.value != null)
                    Expanded(
                      child: FilledButton(
                        onPressed: () => player.sleepLonger(const Duration(minutes: 5)),
                        child: const Text('5 more min'),
                      ),
                    ),
                ]),
              ),
            const SizedBox(height: 8),
          ]);
        }),
      ),
    );
  }
}
