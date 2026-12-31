import 'package:flutter/foundation.dart';

import '../core/disk.dart';
import '../core/models.dart';

@immutable
class Heard {
  const Heard(this.track, this.at);
  final Track track;
  final DateTime at;
}

/// What was played on this phone, newest first. Kept on the phone, so it works without
/// the server and includes the phone's own music.
class History extends ValueNotifier<List<Heard>> {
  History(this._disk) : super(const []);
  final Disk _disk;
  static const most = 500;

  Future<void> open() async {
    value = [
      for (final j in maps(await _disk.read('history.json')))
        if (j['track'] is Map && j['at'] is int)
          Heard(Track.of(Map<String, dynamic>.from(j['track'] as Map)), DateTime.fromMillisecondsSinceEpoch(j['at'] as int)),
    ];
  }

  void add(Track t, DateTime at) {
    // A song on repeat is one line, not twenty.
    final rest = value.isNotEmpty && value.first.track.id == t.id ? value.skip(1) : value;
    set([Heard(t, at), ...rest.take(most - 1)]);
  }

  /// Songs were renamed.
  void learn(Map<String, Track> names) {
    if (!value.any((h) => names.containsKey(h.track.id))) return;
    set([for (final h in value) if (names[h.track.id] case final n?) Heard(h.track.named(n), h.at) else h]);
  }

  void remove(Heard h) => set([for (final e in value) if (!identical(e, h)) e]);

  void set(List<Heard> all) {
    value = all;
    _disk.write('history.json', [
      for (final h in all) {'track': h.track.toJson(), 'at': h.at.millisecondsSinceEpoch},
    ]).ignore();
  }
}

const _days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
const _months = [
  'January', 'February', 'March', 'April', 'May', 'June', //
  'July', 'August', 'September', 'October', 'November', 'December',
];

/// "Today", "Yesterday", "Monday", "3 December" or "3 December 2025".
String dayName(DateTime t, DateTime now) {
  // Counted in UTC, because a day can have 23 or 25 hours where clocks change.
  final days = DateTime.utc(now.year, now.month, now.day).difference(DateTime.utc(t.year, t.month, t.day)).inDays;
  if (days <= 0) return 'Today';
  if (days == 1) return 'Yesterday';
  if (days < 7) return _days[t.weekday - 1];
  return '${t.day} ${_months[t.month - 1]}${t.year == now.year ? '' : ' ${t.year}'}';
}
