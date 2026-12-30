import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/models.dart';
import 'finder.dart';
import 'link.dart';
import 'relay.dart';

enum CastStep { off, connecting, on }

@immutable
class CastState {
  const CastState([this.step = CastStep.off, this.speaker, this.volume = 0, this.fixed = false]);
  final CastStep step;
  final Speaker? speaker;
  final double volume;

  /// True when only the speaker's own buttons change its volume.
  final bool fixed;

  bool get on => step == CastStep.on;

  @override
  bool operator ==(Object other) =>
      other is CastState &&
      other.step == step &&
      other.speaker?.id == speaker?.id &&
      other.volume == volume &&
      other.fixed == fixed;
  @override
  int get hashCode => Object.hash(step, speaker?.id, volume, fixed);
}

/// One speaker playing one song at a time. The queue stays with the player.
class CastDeck {
  CastDeck(this.speaker, this._relay, {
    required this.onChange,
    required this.onFinished,
    required this.onFailed,
    required this.onGone,
  });

  final Speaker speaker;
  final CastRelay _relay;

  /// [onGone] is told whether the line was lost, rather than ended at the speaker.
  final void Function() onChange, onFinished;
  final void Function(String why) onFailed;
  final void Function(bool lost) onGone;

  /// The player Google built into every cast device. It needs no registration.
  static const _app = 'CC1AD845';

  CastLink? _link;
  String? _session, _door;
  int? _media;
  var _load = 0;

  /// The song last sent, and whether it was moved before it arrived.
  Track? _song;
  var _moved = false;
  var _over = false;
  double? _nextVolume;
  var _volumeBusy = false;

  /// What the listener wants. The speaker may still be getting there.
  bool playing = false;
  bool busy = false;
  double volume = 0;
  bool fixed = false;
  Duration? duration;

  var _base = Duration.zero;
  final _clock = Stopwatch();
  Duration get position {
    final p = _base + _clock.elapsed;
    final d = duration;
    return d != null && p > d ? d : p;
  }

  void _at(Duration p, {bool moving = false}) {
    _base = p;
    _clock.reset();
    moving ? _clock.start() : _clock.stop();
  }

  /// False when a song has to be sent before anything can be heard.
  bool get loaded => _media != null || busy;

  bool get over => _over;

  // --- The line -------------------------------------------------------------

  Future<void> open() async {
    await _relay.open(speaker.host);
    await _dial();
    await _enter(launch: true);
    if (_over) throw const CastProblem('CLOSED');
  }

  Future<void> _dial() async {
    final link = await CastLink.open(speaker.host, speaker.port);
    if (_over) {
      link.close();
      throw const CastProblem('CLOSED');
    }
    _link = link;
    link.news.listen(_hear);
  }

  /// Starts the player on the speaker, or finds the one started earlier.
  Future<void> _enter({required bool launch}) async {
    final link = _link!, before = _session;
    final found = Completer<Map<String, dynamic>>();
    final sub = link.news.listen((m) {
      if (m.space != Space.receiver || found.isCompleted) return;
      final b = m.body;
      if (b['type'] == 'LAUNCH_ERROR') return found.completeError(CastProblem('${b['reason'] ?? 'LAUNCH_ERROR'}'));
      if (b['type'] != 'RECEIVER_STATUS') return;
      final app = _apps(b).where((a) => a['appId'] == _app && (launch || a['sessionId'] == before)).firstOrNull;
      if (app != null) {
        found.complete(app);
      } else if (!launch) {
        found.completeError(const CastProblem('ENDED'));
      }
    });
    unawaited(link.closed.then((_) {
      if (!found.isCompleted) found.completeError(const CastProblem('CLOSED'));
    }));
    try {
      link.ask('receiver-0', Space.receiver, launch ? const {'type': 'LAUNCH', 'appId': _app} : const {'type': 'GET_STATUS'})
          .ignore();
      final app = await found.future.timeout(const Duration(seconds: 20), onTimeout: () => throw const CastProblem('TIMEOUT'));
      _door = '${app['transportId']}';
      _session = '${app['sessionId']}';
      link.tell(_door!, Space.connection, const {'type': 'CONNECT', 'origin': <String, Object>{}});
    } finally {
      await sub.cancel();
    }
    unawaited(link.closed.then((_) => _dropped(link)));
    if (!link.isOpen) throw const CastProblem('CLOSED');
  }

  static List<Map<String, dynamic>> _apps(Map<String, dynamic> body) {
    final s = body['status'];
    return s is Map ? maps(s['applications']).toList() : const [];
  }

  /// Wi-Fi often drops for a moment, and the speaker may still be playing.
  Future<void> _dropped(CastLink link) async {
    if (_over || !identical(link, _link)) return;
    _clock.stop();
    busy = playing;
    onChange();
    for (final pause in const [0, 1, 3, 5]) {
      await Future<void>.delayed(Duration(seconds: pause));
      if (_over) return;
      try {
        await _dial();
        await _enter(launch: false);
        final s = await _link!.ask(_door!, Space.media, const {'type': 'GET_STATUS'});
        if (_over) return;
        busy = false;
        if (maps(s['status']).any((m) => m['mediaSessionId'] == _media)) {
          _mediaStatus(s);
        } else {
          _media = null;
          if (playing && _song != null) unawaited(load(_song!, position));
        }
        onChange();
        return;
      } on CastProblem catch (e) {
        _link?.close();
        if (e.type == 'ENDED') return _gone(lost: false);
      } on Exception {
        // Out of reach. Try again.
      }
    }
    _gone(lost: true);
  }

  void _gone({required bool lost}) {
    if (_over) return;
    _shut();
    onGone(lost);
  }

  void _shut() {
    _over = true;
    _clock.stop();
    _link?.close();
    unawaited(_relay.close());
  }

  /// Stops the speaker and hangs up.
  Future<void> close() async {
    if (_over) return;
    final link = _link, session = _session;
    _over = true;
    _clock.stop();
    if (link != null && link.isOpen && session != null) {
      try {
        await link.ask('receiver-0', Space.receiver, {'type': 'STOP', 'sessionId': session},
            patience: const Duration(seconds: 2));
      } on CastProblem {
        // It falls silent anyway, because the songs come from here.
      }
    }
    _shut();
  }

  // --- What the speaker says --------------------------------------------------

  void _hear(CastMessage m) {
    if (_over) return;
    final b = m.body;
    if (m.space == Space.connection && b['type'] == 'CLOSE' && m.from == _door) return _gone(lost: false);
    if (m.space == Space.receiver && b['type'] == 'RECEIVER_STATUS') {
      final s = b['status'];
      final v = s is Map ? s['volume'] : null;
      if (v is Map) {
        if (v['level'] is num && _nextVolume == null && !_volumeBusy) volume = (v['level'] as num).toDouble().clamp(0, 1);
        fixed = v['controlType'] == 'fixed';
        onChange();
      }
      if (_session != null && !_apps(b).any((a) => a['sessionId'] == _session)) _gone(lost: false);
    }
    // Answers are handled where they were asked for.
    if (m.space == Space.media && b['type'] == 'MEDIA_STATUS' && (b['requestId'] ?? 0) == 0) _mediaStatus(b);
  }

  void _mediaStatus(Map<String, dynamic> b) {
    // Until the new song answers, all news is about the old one.
    if (_media == null) return;
    final s = maps(b['status']).where((s) => s['mediaSessionId'] == _media).firstOrNull;
    if (s == null) return;
    _duration(s);
    final p = s['currentTime'];
    final at = p is num ? Duration(milliseconds: (p * 1000).round()) : position;
    switch (s['playerState']) {
      case 'PLAYING':
        playing = true;
        busy = false;
        _at(at, moving: true);
      case 'PAUSED':
        playing = false;
        busy = false;
        _at(at);
      case 'BUFFERING' || 'LOADING':
        busy = true;
        _at(at);
      case 'IDLE':
        final why = s['idleReason'];
        final reached = position;
        _media = null;
        busy = false;
        _at(why == 'FINISHED' ? Duration.zero : reached);
        if (why == 'FINISHED') return onFinished();
        if (why == 'ERROR') return onFailed('ERROR');
        playing = false;
    }
    onChange();
  }

  void _duration(Map<String, dynamic> s) {
    final m = s['media'];
    final d = m is Map ? m['duration'] : null;
    if (d is num && d > 0) duration = Duration(milliseconds: (d * 1000).round());
  }

  // --- Commands -------------------------------------------------------------

  /// Forgets the song without stopping the line, so [position] is where the next one starts.
  void rest(Duration position, Duration? length) {
    _load++;
    final media = _media;
    if (media != null) _ask({'type': 'STOP', 'mediaSessionId': media});
    _media = null;
    playing = false;
    busy = false;
    duration = length;
    _at(position);
    onChange();
  }

  Future<void> load(Track t, Duration position) async {
    final turn = ++_load;
    _song = t;
    _moved = false;
    _media = null;
    playing = true;
    busy = true;
    duration = t.duration;
    _at(position);
    onChange();
    final urls = _relay.offer(t);
    final Map<String, dynamic> b;
    try {
      b = await _link!.ask(
        _door!,
        Space.media,
        {
          'type': 'LOAD',
          'sessionId': _session,
          'autoplay': true,
          'currentTime': position.inMilliseconds / 1000,
          'media': {
            'contentId': '${urls.song}',
            'streamType': 'BUFFERED',
            'contentType': CastRelay.mime(_relay.kind(t)),
            if (t.seconds > 0) 'duration': t.seconds,
            'metadata': {
              'metadataType': 3,
              'title': t.title,
              'artist': t.artistLine,
              'albumName': t.album,
              'images': [
                {'url': '${urls.cover}'},
              ],
            },
          },
        },
        patience: const Duration(seconds: 30),
      );
    } on CastProblem catch (e) {
      // A dropped line is mended elsewhere.
      if (_over || turn != _load || e.type == 'CLOSED') return;
      busy = false;
      return onFailed(e.type);
    }
    if (_over || turn != _load) return;
    final s = maps(b['status']).firstOrNull;
    final id = s?['mediaSessionId'];
    if (b['type'] != 'MEDIA_STATUS' || id is! int) {
      busy = false;
      return onFailed('${b['type']}');
    }
    _media = id;
    final wanted = playing, place = _base;
    _mediaStatus(b);
    // Changed while the song was on its way.
    if (_media == null) return;
    if (_moved) seek(place);
    if (!wanted) pause();
  }

  void _ask(Map<String, Object?> body) {
    final link = _link, door = _door;
    if (link != null && door != null) link.ask(door, Space.media, body).ignore();
  }

  void play() {
    playing = true;
    if (_media != null) _ask({'type': 'PLAY', 'mediaSessionId': _media});
    onChange();
  }

  void pause() {
    playing = false;
    _at(position);
    if (_media != null) _ask({'type': 'PAUSE', 'mediaSessionId': _media});
    onChange();
  }

  void seek(Duration to) {
    _moved = _media == null;
    _at(to, moving: _clock.isRunning);
    if (_media != null) _ask({'type': 'SEEK', 'mediaSessionId': _media, 'currentTime': to.inMilliseconds / 1000});
    onChange();
  }

  /// Shown at once and sent one at a time, so a dragged slider does not flood the speaker.
  Future<void> setVolume(double v) async {
    if (fixed) return;
    volume = _nextVolume = v.clamp(0, 1).toDouble();
    onChange();
    if (_volumeBusy) return;
    _volumeBusy = true;
    while (_nextVolume != null && !_over) {
      final level = _nextVolume;
      _nextVolume = null;
      try {
        await _link!.ask('receiver-0', Space.receiver, {'type': 'SET_VOLUME', 'volume': {'level': level}},
            patience: const Duration(seconds: 3));
      } on CastProblem {
        // The next change tries again.
      }
    }
    _volumeBusy = false;
  }
}
