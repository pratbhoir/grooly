import 'dart:io';

import 'package:path/path.dart' as p;

import 'disk.dart';

/// Files the app keeps on the phone, written under other names by versions before 1.11.
const _files = ['downloads.json', 'queue.json', 'history.json', 'plays.json'];

/// Brings what an earlier version kept, such as the downloads and the history, over to
/// the names used now. Runs once, and does nothing on a new phone.
Future<void> bringOver(Disk disk) async {
  if (await disk.read('kept.json') != null) return;
  for (final f in _files) {
    final old = await disk.read(f);
    if (old != null) await disk.write(f, renamed(old));
  }
  // Pages seen before are read from the server again. Lyrics look the same as they did.
  final cache = Directory(p.join(disk.root.path, 'cache'));
  if (await cache.exists()) {
    await for (final f in cache.list()) {
      if (f is File && !p.basename(f.path).startsWith('lyrics_')) await f.delete();
    }
  }
  await disk.write('kept.json', {'since': 11});
}

/// The same content under today's names.
Object? renamed(Object? v) {
  if (v is List) return [for (final e in v) renamed(e)];
  if (v is! Map) return v;
  final song = v['trackhash'];
  if (song != null && v['timestamp'] is int) {
    return {'song': '$song', 'at': (v['timestamp'] as int) * 1000, 'ms': (v['duration'] as int? ?? 0) * 1000};
  }
  final names = song != null
      ? const {
          'trackhash': 'id',
          'albumhash': 'albumId',
          'duration': 'seconds',
          'filepath': 'path',
          'image': 'cover',
          'bitrate': 'kbps',
          'is_favorite': 'liked',
          'track': 'no',
        }
      : const {'artisthash': 'id', 'hashes': 'ids'};
  return {for (final e in v.entries) names[e.key] ?? '${e.key}': renamed(e.value)};
}
