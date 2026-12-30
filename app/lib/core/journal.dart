import 'dart:async';

import 'package:flutter/foundation.dart';

import 'disk.dart';

/// What happened during playback, kept so a long screen-off test can be checked
/// afterwards. It stays on the phone.
class Journal extends ChangeNotifier {
  Journal(this._disk);
  final Disk _disk;
  final lines = <String>[];
  Timer? _save;

  /// Longest stretch of playing without a pause, error or stall.
  Duration longest = Duration.zero;
  DateTime? _runStart;

  Future<void> open() async {
    final j = await _disk.read('journal.json');
    if (j is Map) {
      if (j['lines'] is List) lines.addAll([for (final l in j['lines'] as List) '$l']);
      longest = Duration(seconds: j['longest'] is int ? j['longest'] as int : 0);
    }
  }

  void add(String text) {
    final n = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    lines.add('${two(n.day)}/${two(n.month)} ${two(n.hour)}:${two(n.minute)}:${two(n.second)}  $text');
    if (lines.length > 600) lines.removeRange(0, lines.length - 600);
    _later();
    notifyListeners();
  }

  void running(bool on) {
    if (on) {
      _runStart ??= DateTime.now();
    } else {
      mark();
      _runStart = null;
    }
  }

  Duration get current => _runStart == null ? Duration.zero : DateTime.now().difference(_runStart!);

  void mark() {
    if (current > longest) {
      longest = current;
      _later();
      notifyListeners();
    }
  }

  void clear() {
    lines.clear();
    longest = Duration.zero;
    if (_runStart != null) _runStart = DateTime.now();
    _later();
    notifyListeners();
  }

  void _later() => _save ??= Timer(const Duration(seconds: 3), () {
        _save = null;
        _disk.write('journal.json', {'lines': lines, 'longest': longest.inSeconds}).ignore();
      });
}
