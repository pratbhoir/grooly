import 'dart:async';
import 'dart:math';

import 'package:just_audio/just_audio.dart';

import '../core/models.dart';
import '../core/settings.dart';
import 'levels.dart';
import 'player.dart';

/// How songs sound: even volume, fading into each other, leaving out silence, falling asleep.
///
/// The player keeps the queue and joins songs without a gap by itself. For a fade, a second
/// player takes over the last seconds of a song while the first one goes on to the next.
class Sound {
  Sound({
    required AudioPlayer audio,
    required SettingsStore settings,
    required Levels levels,
    required this.now,
    required this.source,
    required this.resting,
  })  : _audio = audio,
        _settings = settings,
        _levels = levels {
    audio.playbackEventStream.listen((_) => aim(), onError: (Object _) {});
    audio.playingStream.listen((_) => aim());
    settings.addListener(aim);
    levels.addListener(() {
      _usualOf = null;
      aim();
    });
  }

  final AudioPlayer _audio;
  final SettingsStore _settings;
  final Levels _levels;
  final NowPlaying Function() now;
  final AudioSource Function(Entry) source;

  /// True when nothing should follow by itself: on a speaker, or stopping after this song.
  final bool Function() resting;

  /// Decibels above the usual reference, which leaves most music too quiet on a phone.
  static const _loud = 4.0;

  /// Seconds before the fade at which the second player gets ready.
  static const _early = Duration(seconds: 8);

  /// Less silence than this is not worth a jump.
  static const _worth = Duration(milliseconds: 300);

  AudioPlayer? _second;
  Timer? _timer, _ramp, _rest;
  int? _prepared;
  double _cross = 1, _night = 1, _sent = 1;

  Settings get _s => _settings.value;

  // --- How loud -------------------------------------------------------------

  List<Entry>? _usualOf;
  double? _usual;

  /// The level of songs without a measurement, among others that have one.
  double? _average(NowPlaying n) {
    if (!identical(_usualOf, n.queue)) {
      _usualOf = n.queue;
      final known = [for (final e in n.queue) ?_levels.of(e.track.id).gain];
      _usual = known.isEmpty ? null : known.reduce((a, b) => a + b) / known.length;
    }
    return _usual;
  }

  static bool _album(NowPlaying n) => n.source.kind == 'album' && !n.shuffled;

  double level() {
    final n = now(), t = n.track;
    if (t == null || !_s.even) return 1;
    final usual = _average(n), l = _levels.of(t.id);
    return volumeOf(l, usual: usual, album: _album(n));
  }

  /// From 0 to 1. An album keeps its own differences: one level for all its songs.
  static double volumeOf(Level l, {double? usual, bool album = false}) {
    if (usual == null) return 1;
    final own = album ? l.album ?? usual : l.gain ?? usual;
    return min(1, pow(10, (own + _loud) / 20).toDouble());
  }

  void _apply() {
    final v = (level() * _cross * _night).clamp(0.0, 1.0);
    if ((v - _sent).abs() < .002) return;
    _sent = v;
    unawaited(_audio.setVolume(v).catchError((Object _) {}));
  }

  /// Turns the music down before the sleep timer ends. 1 is as usual.
  void night(double v) {
    _night = v;
    _apply();
  }

  // --- Silence ----------------------------------------------------------------

  /// Where [t] begins to sound, when silence is left out.
  Duration headOf(Track? t) => t == null || !_s.skip ? Duration.zero : _worthy(_levels.of(t.id).head);
  Duration _tailOf(Track t) => _s.skip ? _worthy(_levels.of(t.id).tail) : Duration.zero;
  static Duration _worthy(Duration d) => d < _worth ? Duration.zero : d;

  /// A song has followed by itself.
  void arrived() {
    if (_ramp != null || resting()) return;
    final head = headOf(now().track);
    if (head > Duration.zero && _audio.playing && _audio.position < head - const Duration(milliseconds: 150)) {
      unawaited(_audio.seek(head));
    }
  }

  // --- From one song to the next ----------------------------------------------

  static int? _next(NowPlaying n) => n.repeat == Repeat.one
      ? null
      : n.index + 1 < n.queue.length
          ? n.index + 1
          : n.repeat == Repeat.all && n.queue.length > 1
              ? 0
              : null;

  Duration _fadeTo(NowPlaying n, Track next, Duration length) {
    if (!_s.fade) return Duration.zero;
    // An album stays as it was made.
    if (_album(n) && n.track!.albumId == next.albumId) return Duration.zero;
    final third = min(length.inMilliseconds, next.seconds > 0 ? next.seconds * 1000 : length.inMilliseconds) ~/ 3;
    return Duration(milliseconds: min(_s.fadeSeconds * 1000, third));
  }

  /// Works out when the next song takes over. Called whenever something changes.
  void aim() {
    _timer?.cancel();
    _timer = null;
    if (_ramp != null) {
      if (!_audio.playing) settle();
      return;
    }
    _apply();
    final n = now(), entry = n.entry, i = _next(n), length = _audio.duration;
    if (entry == null || i == null || length == null || resting()) return;
    if (!_audio.playing || _audio.processingState != ProcessingState.ready || _audio.currentIndex != n.index) return;
    final fade = _fadeTo(n, n.queue[i].track, length), tail = _tailOf(entry.track);
    if (fade == Duration.zero && tail == Duration.zero) return;
    final moment = length - tail - (fade > Duration.zero ? fade : const Duration(milliseconds: 40));
    final left = moment - _audio.position;
    if (left < const Duration(milliseconds: -400)) return; // someone moved to the very end, to hear it
    if (fade > Duration.zero && _prepared != entry.id) {
      if (left > _early) {
        _timer = Timer(left - _early, aim);
        return;
      }
      unawaited(_prepare(entry, moment));
    }
    _timer = Timer(left.isNegative ? Duration.zero : left, () => _go(entry.id, moment, fade));
  }

  Future<void> _prepare(Entry e, Duration from) async {
    _prepared = e.id;
    _rest?.cancel();
    final p = _second ??= AudioPlayer(handleInterruptions: false, handleAudioSessionActivation: false, useProxyForRequestHeaders: false);
    try {
      await p.pause();
      await p.setVolume(0);
      await p.setAudioSource(source(e), initialPosition: from);
    } on Object {
      // Without the second player the songs simply follow each other.
    }
  }

  void _go(int id, Duration moment, Duration fade) {
    _timer = null;
    final n = now(), i = _next(n);
    if (n.entry?.id != id || i == null || !_audio.playing || resting()) return;
    if ((_audio.position - moment).abs() > const Duration(milliseconds: 350)) return aim(); // it stood still in between
    final next = n.queue[i], head = headOf(next.track);
    if (fade == Duration.zero) {
      unawaited(_audio.seek(head, index: i));
      return;
    }
    final p = _second;
    if (p == null || _prepared != id || p.processingState != ProcessingState.ready) return;
    final from = level() * _night, clock = Stopwatch()..start();
    var moved = false;
    unawaited(p.setVolume(from));
    unawaited(p.play().catchError((Object _) {}));
    _ramp = Timer.periodic(const Duration(milliseconds: 40), (_) {
      // The second player needs a moment to sound, so both play the same for an instant.
      if (!moved && clock.elapsedMilliseconds >= 60) {
        moved = true;
        _cross = 0;
        _apply();
        unawaited(_audio.seek(head, index: i));
      }
      final x = clock.elapsedMilliseconds / fade.inMilliseconds;
      if (x >= 1) {
        settle();
        return aim();
      }
      unawaited(p.setVolume(from * cos(x * pi / 2)));
      if (moved && now().entry?.id == next.id) {
        _cross = sin(x * pi / 2);
        _apply();
      }
    });
  }

  /// Ends a fade at once. The song that plays now goes on at its full volume.
  void settle() {
    _timer?.cancel();
    _ramp?.cancel();
    _timer = _ramp = null;
    _prepared = null;
    _cross = 1;
    final p = _second;
    if (p != null && p.playing) {
      unawaited(p.pause().catchError((Object _) {}));
      // Kept ready for the next fade, but not for long: it holds memory and a connection.
      _rest?.cancel();
      _rest = Timer(const Duration(seconds: 30), () => unawaited(p.stop().catchError((Object _) {})));
    }
    _apply();
  }
}
