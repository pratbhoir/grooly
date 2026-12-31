import 'dart:async';

import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/models.dart';
import '../core/theme.dart';

/// Plays one song to compare it with what was found. It goes past the queue, so it does not count as a play.
class TryOut extends ChangeNotifier {
  TryOut(this._app, this.track) {
    _app.player.playing.addListener(_other);
  }
  final App _app;
  final Track track;
  AudioPlayer? _audio;
  final _subs = <StreamSubscription<Object?>>[];
  var on = false, failed = false, _over = false;
  Duration at = Duration.zero;
  var _held = false;

  /// The queue was started, for example from the lock screen.
  void _other() {
    if (_app.player.playing.value && on) unawaited(_audio?.pause());
  }

  Future<AudioPlayer?> _open() async {
    if (_audio case final a?) return a;
    final a = _audio = AudioPlayer(handleInterruptions: false, handleAudioSessionActivation: false, useProxyForRequestHeaders: false);
    _subs
      ..add(a.playerStateStream.listen((s) {
        on = s.playing && s.processingState != ProcessingState.completed;
        _tell();
        if (s.playing && s.processingState == ProcessingState.completed) {
          unawaited(a.pause().then((_) => a.seek(Duration.zero)));
        }
      }))
      ..add(a.positionStream.listen((p) {
        if (_held) return;
        at = p;
        _tell();
      }));
    final file = _app.downloads.fileFor(track.id), headers = _app.api.pictureHeaders;
    await a.setAudioSource(file != null ? AudioSource.file(file.path) : AudioSource.uri(_app.api.fileUri(track), headers: headers));
    return a;
  }

  void _tell() {
    if (!_over) notifyListeners();
  }

  Future<void> toggle() async => on ? await _audio?.pause() : await play();

  Future<void> play([Duration? from]) async {
    failed = false;
    try {
      if (_app.player.playing.value) await _app.player.pause();
      final a = await _open();
      if (_over || a == null) return;
      if (from != null) await a.seek(from);
      unawaited(a.play());
    } on Object {
      // The next try starts with a new player.
      await _close();
      failed = true;
      _tell();
    }
  }

  /// The place is being moved with a finger. It sounds from there when the finger lets go.
  void hold(Duration to) {
    _held = true;
    at = to;
    _tell();
  }

  Future<void> letGo(Duration to) async {
    await play(to);
    _held = false;
  }

  Future<void> _close() async {
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    final a = _audio;
    _audio = null;
    on = false;
    await a?.dispose();
  }

  @override
  void dispose() {
    _over = true;
    _app.player.playing.removeListener(_other);
    unawaited(_close());
    super.dispose();
  }
}

class ListenBar extends StatelessWidget {
  const ListenBar(this.song, {super.key});
  final TryOut song;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: song,
        builder: (context, _) {
          final all = Duration(seconds: song.track.seconds), at = song.at > all ? all : song.at;
          return DecoratedBox(
            decoration: BoxDecoration(color: Shade.bar, borderRadius: BorderRadius.circular(16)),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 14, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  IconButton(
                    onPressed: song.toggle,
                    tooltip: song.on ? 'Pause your song' : 'Play your song',
                    icon: Icon(song.on ? Icons.pause_circle_filled_rounded : Icons.play_circle_filled_rounded, size: 40),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Your song, ${clock(all)} long', style: Type.title),
                      if (song.on || at > Duration.zero)
                        SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: 3,
                            overlayShape: SliderComponentShape.noOverlay,
                            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                          ),
                          child: SizedBox(
                            height: 36,
                            child: Slider(
                              value: at.inMilliseconds.toDouble().clamp(0, all.inMilliseconds.toDouble()),
                              max: all.inMilliseconds.toDouble().clamp(1, double.infinity),
                              semanticFormatterCallback: (v) => '${clock(Duration(milliseconds: v.round()))} of ${clock(all)}',
                              onChanged: (v) => song.hold(Duration(milliseconds: v.round())),
                              onChangeEnd: (v) => song.letGo(Duration(milliseconds: v.round())),
                            ),
                          ),
                        ),
                    ]),
                  ),
                ]),
                if (song.failed)
                  const Padding(
                    padding: EdgeInsets.fromLTRB(8, 4, 0, 4),
                    child: Text('This song could not be played.', style: Type.second),
                  ),
              ]),
            ),
          );
        },
      );
}
