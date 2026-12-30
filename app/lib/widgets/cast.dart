import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../cast/cast.dart';
import '../cast/finder.dart';
import '../core/app.dart';
import '../core/theme.dart';

/// Filled while a speaker plays, and pulsing while one is being called.
class CastButton extends ConsumerWidget {
  const CastButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cast = ref.watch(castProvider);
    return IconButton(
      onPressed: () => showSpeakers(context),
      tooltip: switch (cast.step) {
        CastStep.off => 'Play on a speaker',
        CastStep.connecting => 'Connecting to ${cast.speaker!.name}',
        CastStep.on => 'Playing on ${cast.speaker!.name}',
      },
      icon: switch (cast.step) {
        CastStep.off => const Icon(Icons.cast_rounded, size: 24),
        CastStep.connecting => const _Pulse(child: Icon(Icons.cast_rounded, size: 24)),
        CastStep.on => const Icon(Icons.cast_connected_rounded, size: 24),
      },
    );
  }
}

class _Pulse extends StatefulWidget {
  const _Pulse({required this.child});
  final Widget child;
  @override
  State<_Pulse> createState() => _PulseState();
}

class _PulseState extends State<_Pulse> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 700), lowerBound: .35)
    ..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(opacity: _c, child: widget.child);
}

Future<void> showSpeakers(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => const _SpeakerSheet(),
    );

class _SpeakerSheet extends ConsumerStatefulWidget {
  const _SpeakerSheet();
  @override
  ConsumerState<_SpeakerSheet> createState() => _SpeakerSheetState();
}

class _SpeakerSheetState extends ConsumerState<_SpeakerSheet> {
  StreamSubscription<List<Speaker>>? _sub;
  Timer? _patience;
  var _all = const <Speaker>[];
  var _long = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _search();
  }

  void _search() {
    _sub?.cancel();
    _patience?.cancel();
    _long = false;
    _sub = findSpeakers().listen(
      (all) => setState(() => _all = all),
      onError: (Object e) => setState(() {
        _long = true;
        _problem = e is PlatformException ? 'Android could not search the network. Try again' : 'Searching failed';
      }),
    );
    _patience = Timer(const Duration(seconds: 7), () => setState(() => _long = true));
  }

  @override
  void dispose() {
    _sub?.cancel();
    _patience?.cancel();
    super.dispose();
  }

  Future<void> _choose(Speaker s) async {
    setState(() => _problem = null);
    final player = ref.read(appProvider).player;
    final why = await player.castTo(s);
    if (!mounted) return;
    if (why != null) {
      setState(() => _problem = why);
    } else if (player.cast.value.on) {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cast = ref.watch(castProvider);
    final player = ref.watch(appProvider).player;
    final others = [for (final s in _all) if (!cast.on || s.id != cast.speaker!.id) s];
    const edge = EdgeInsets.symmetric(horizontal: 20);
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
            child: Row(children: [
              const Expanded(child: Text('Play on', style: Type.section)),
              if (_long)
                TextButton(
                  onPressed: () => setState(() {
                    _problem = null;
                    _search();
                  }),
                  child: const Text('Search again'),
                )
              else
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, semanticsLabel: 'Looking for speakers'),
                  ),
                ),
            ]),
          ),
          if (_problem != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Row(spacing: 10, children: [
                const Icon(Icons.info_outline_rounded, size: 20),
                Expanded(child: Text(_problem!, style: const TextStyle(fontSize: 14))),
              ]),
            ),
          if (cast.on) _Now(cast),
          ListTile(
            contentPadding: edge,
            leading: const Icon(Icons.smartphone_rounded),
            title: const Text('This phone', style: TextStyle(fontSize: 16)),
            trailing: cast.step == CastStep.off ? const Icon(Icons.check_rounded) : null,
            onTap: () {
              unawaited(player.stopCasting());
              Navigator.pop(context);
            },
          ),
          for (final s in others)
            ListTile(
              key: ValueKey(s.id),
              contentPadding: edge,
              leading: Icon(_icon(s)),
              title: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16)),
              subtitle: cast.step == CastStep.connecting && cast.speaker!.id == s.id
                  ? const Text('Connecting', style: Type.second)
                  : s.model.isEmpty
                      ? null
                      : Text(s.group ? 'Speaker group' : s.model,
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.second),
              trailing: cast.step == CastStep.connecting && cast.speaker!.id == s.id
                  ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.5))
                  : null,
              onTap: () => _choose(s),
            ),
          if (_long && _all.isEmpty && !cast.on)
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 8, 20, 8),
              child: Text(
                'No speakers found. Google Cast speakers and TVs show up here when they are on the same Wi-Fi as '
                'this phone.\n\nBluetooth speakers are paired in your phone\'s settings instead.',
                style: Type.second,
              ),
            ),
          const SizedBox(height: 12),
        ]),
      ),
    );
  }
}

IconData _icon(Speaker s) => s.group
    ? Icons.speaker_group_rounded
    : s.screen
        ? Icons.tv_rounded
        : Icons.speaker_rounded;

/// The speaker that is playing, with its volume.
class _Now extends ConsumerWidget {
  const _Now(this.cast);
  final CastState cast;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.watch(appProvider).player;
    final s = cast.speaker!;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
      decoration: BoxDecoration(color: Colors.white10, borderRadius: BorderRadius.circular(16)),
      child: Column(children: [
        Row(spacing: 14, children: [
          Icon(_icon(s)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s.name,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              const Text('Connected', style: Type.second),
            ]),
          ),
          TextButton(
            onPressed: () {
              unawaited(player.stopCasting());
              Navigator.pop(context);
            },
            child: const Text('Stop casting'),
          ),
        ]),
        if (cast.fixed)
          const Padding(
            padding: EdgeInsets.fromLTRB(0, 8, 8, 8),
            child: Text('Change the volume on the device itself.', style: Type.second),
          )
        else
          Row(children: [
            Icon(cast.volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded, size: 22),
            Expanded(
              child: Slider(
                value: cast.volume,
                onChanged: player.setSpeakerVolume,
                semanticFormatterCallback: (v) => 'Volume ${(v * 100).round()}%',
              ),
            ),
          ]),
      ]),
    );
  }
}
