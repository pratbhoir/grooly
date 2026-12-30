import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/api.dart';
import '../core/disk.dart';

/// How loud a song is and how much silence it has, as the server measured it.
@immutable
class Level {
  const Level({this.gain, this.album, this.peak = 0, this.head = Duration.zero, this.tail = Duration.zero});

  /// Decibels to turn it up or down so that it sounds as loud as others. [album] keeps the
  /// differences inside an album.
  final double? gain, album;

  /// The loudest moment, 1 being the most a file can hold. Zero when unknown.
  final double peak;

  /// Silence at the start and end.
  final Duration head, tail;

  static const unknown = Level();

  factory Level.of(Map<dynamic, dynamic> j) {
    double? n(Object? v) => v is num && v.isFinite ? v.toDouble() : null;
    Duration ms(Object? v) => Duration(milliseconds: v is num ? v.toInt().clamp(0, 600000) : 0);
    return Level(gain: n(j['gain']), album: n(j['album']), peak: n(j['peak']) ?? 0, head: ms(j['head']), tail: ms(j['tail']));
  }

  Map<String, dynamic> toJson() => {
        if (gain != null) 'gain': gain,
        if (album != null) 'album': album,
        if (peak > 0) 'peak': peak,
        if (head > Duration.zero) 'head': head.inMilliseconds,
        if (tail > Duration.zero) 'tail': tail.inMilliseconds,
      };
}

/// Levels of the songs in the queue and on the phone. Kept, so downloads play evenly without the server.
class Levels extends ChangeNotifier {
  Levels(this._disk, this._api);
  final Disk _disk;
  final Api _api;
  final _all = <String, Level>{};
  final _asked = <String, DateTime>{};
  final _wanted = <String>{};
  Timer? _soon;
  static const _most = 8000;

  Level of(String id) => _all[id] ?? Level.unknown;

  Future<void> open() async {
    final j = await _disk.read('levels.json');
    if (j is Map) {
      for (final e in j.entries) {
        if (e.value is Map) _all['${e.key}'] = Level.of(e.value as Map);
      }
    }
  }

  /// Asks the server about these songs, together and not more than once an hour each.
  void want(Iterable<String> ids) {
    final old = DateTime.now().subtract(const Duration(hours: 1));
    for (final h in ids) {
      if (int.tryParse(h) != null && (_asked[h]?.isBefore(old) ?? true)) _wanted.add(h);
    }
    if (_wanted.isNotEmpty) _soon ??= Timer(const Duration(milliseconds: 400), _ask);
  }

  Future<void> _ask() async {
    _soon = null;
    final list = _wanted.take(1000).toList();
    _wanted.removeAll(list);
    try {
      final got = await _api.levels(list);
      final now = DateTime.now();
      for (final h in list) {
        _asked[h] = now;
        _all.remove(h); // the newest go to the end
        if (got[h] case final Map<dynamic, dynamic> v) _all[h] = Level.of(v);
      }
      while (_all.length > _most) {
        _all.remove(_all.keys.first);
      }
      _disk.write('levels.json', {for (final e in _all.entries) e.key: e.value.toJson()}).ignore();
      notifyListeners();
    } on Exception {
      return; // asked again with the next queue
    }
    if (_wanted.isNotEmpty) _soon ??= Timer(const Duration(milliseconds: 400), _ask);
  }

  /// Lets a test decide what was measured.
  @visibleForTesting
  void put(String id, Level l) {
    _all[id] = l;
    notifyListeners();
  }

  Future<void> forget() async {
    _soon?.cancel();
    _soon = null;
    _all.clear();
    _asked.clear();
    _wanted.clear();
    await _disk.write('levels.json', null);
  }
}
