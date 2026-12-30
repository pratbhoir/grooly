import 'dart:async';

import 'package:flutter/foundation.dart';

import 'api.dart';

@immutable
class ScanState {
  const ScanState(this.text, [this.share]);
  final String text;

  /// How much has been read, or null while the files are still being listed.
  final double? share;
}

/// Has the server look for music that was added, changed or removed. The value is null
/// while nothing is going on. A scan that already runs, for example one started in the
/// web client, is followed instead.
class LibraryScan extends ValueNotifier<ScanState?> {
  LibraryScan(this._api, {required this.onDone, this.step = const Duration(seconds: 1)}) : super(null);
  final Api _api;
  final void Function() onDone;
  final Duration step;

  final _news = StreamController<String>.broadcast();

  /// How each scan ended, in words for the listener.
  Stream<String> get news => _news.stream;

  var _stop = false;

  Future<void> start() async {
    if (value != null) return;
    _stop = false;
    value = const ScanState('Looking through your folders');
    String end;
    try {
      end = await _run();
    } on Unreachable {
      end = 'Can\'t reach your server';
    } on ServerSaid catch (e) {
      end = e.status == 403 ? 'Only the account that manages the server can scan for music' : 'The scan did not start. ${e.message}';
    }
    value = null;
    if (!_stop) _news.add(end);
  }

  /// Signing out ends the watching. The server carries on.
  void forget() {
    if (value != null) _stop = true;
  }

  Future<String> _run() async {
    final before = await _api.songCount();
    var now = await _api.startScan();
    var lost = 0;
    final all = Stopwatch()..start();
    while (now.running && !_stop) {
      value = describe(now);
      // Often at first, because a small scan is over in seconds.
      await Future<void>.delayed(all.elapsed < step * 60 ? step : step * 3);
      if (_stop) break;
      try {
        now = await _api.scanNow();
        lost = 0;
      } on Unreachable {
        if (++lost < 5) continue;
        return 'Lost contact with your server. The scan carries on there';
      }
    }
    if (_stop) return '';
    onDone();
    return _result(before, await _api.songCount());
  }

  static String _result(int before, int now) {
    final n = (now - before).abs();
    final songs = n == 1 ? '1 song' : '$n songs';
    return now > before
        ? '$songs added to your library'
        : now < before
            ? '$songs removed from your library'
            : 'Your library is up to date';
  }

  @visibleForTesting
  static ScanState describe(ScanNow s) {
    if (s.all <= 0) return const ScanState('Looking through your folders');
    if (s.done >= s.all) return const ScanState('Updating your library');
    return ScanState('Reading new songs', s.all < 3 ? null : s.done / s.all);
  }
}
