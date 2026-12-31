import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/api.dart';
import '../core/disk.dart';
import '../core/models.dart';

/// Times how long each song really played and reports it to the server.
///
/// A play is saved on the phone first and removed only when the server accepts
/// it, so plays made away from home are counted later with their own times.
class PlayCounter {
  PlayCounter(this._disk, this._api, {DateTime Function()? now, this.onHeard}) : _now = now ?? DateTime.now;
  final Disk _disk;
  final Api _api;
  final DateTime Function() _now;

  /// Told once per play, as soon as it is long enough to count.
  final void Function(Track, DateTime)? onHeard;
  Timer? _soon;
  var _told = false;

  final _watch = Stopwatch();
  final waiting = ValueNotifier<int>(0);

  /// Goes up after the server has taken in plays.
  final counted = ValueNotifier<int>(0);
  final _pending = <Map<String, dynamic>>[];
  Track? _track;
  Map<String, String>? _from;
  int _started = 0;
  bool _sending = false;

  /// The server refuses plays shorter than this.
  static const least = 5;

  Future<void> open() async {
    _pending.insertAll(0, maps(await _disk.read('plays.json')));
    waiting.value = _pending.length;
  }

  /// True when no song is being timed, as after the queue ended.
  bool get idle => _track == null;

  void playing(bool on) {
    on ? _watch.start() : _watch.stop();
    _arm();
  }

  void _arm() {
    _soon?.cancel();
    if (_track == null || _told || !_watch.isRunning) return;
    final left = const Duration(seconds: least) - _watch.elapsed;
    _soon = Timer(left.isNegative ? Duration.zero : left, _tell);
  }

  void _tell() {
    final t = _track;
    if (_told || t == null) return;
    _told = true;
    onHeard?.call(t, DateTime.fromMillisecondsSinceEpoch(_started * 1000));
  }

  /// Ends the current play and begins timing [track]. [from] says what it was started from.
  void begin(Track? track, [Map<String, String>? from]) {
    finish(_watch.elapsed.inSeconds);
    _watch.reset();
    _track = track;
    _from = from;
    _started = _now().millisecondsSinceEpoch ~/ 1000;
    _told = false;
    _arm();
  }

  @visibleForTesting
  void finish(int seconds) {
    final t = _track;
    if (t == null || seconds < least) return;
    _tell();
    // The server knows nothing of files that are only on the phone.
    if (t.onPhone) return;
    _pending.add({'song': t.id, 'at': _started * 1000, 'ms': seconds * 1000, 'from': ?_from});
    _changed();
    unawaited(send());
  }

  void _changed() {
    waiting.value = _pending.length;
    _disk.write('plays.json', _pending).ignore();
  }

  Future<void> send() async {
    if (_sending || _api.session == null) return;
    _sending = true;
    var sent = false;
    try {
      while (_pending.isNotEmpty) {
        final play = _pending.first;
        try {
          await _api.logPlay(play);
          sent = true;
        } on ServerSaid catch (e) {
          // 400 and 404 will never succeed: the song is gone or the entry is bad.
          if (e.status != 400 && e.status != 404) return;
        }
        _pending.remove(play);
        _changed();
      }
    } on Unreachable {
      // Tried again when the server is back.
    } finally {
      _sending = false;
      if (sent) counted.value++;
    }
  }

  Future<void> forget() async {
    _soon?.cancel();
    _track = null;
    _pending.clear();
    _changed();
  }
}
