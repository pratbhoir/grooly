import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Small JSON files in the app's private folder.
///
/// Writes go to a temporary name and are then renamed, so a crash in the middle
/// of a write leaves the previous file intact. Writes to one file never overlap.
class Disk {
  Disk(this.root);
  final Directory root;
  final _tails = <String, Future<void>>{};

  File file(String name) => File(p.join(root.path, name));

  Future<Object?> read(String name) async {
    await _tails[name];
    final f = file(name);
    try {
      if (!await f.exists()) return null;
      return jsonDecode(await f.readAsString());
    } on FormatException {
      return null;
    } on FileSystemException {
      return null;
    }
  }

  Future<void> write(String name, Object? value) {
    final text = jsonEncode(value);
    final previous = _tails[name] ?? Future<void>.value();
    final next = previous.then((_) async {
      final f = file(name);
      await f.parent.create(recursive: true);
      final temp = File('${f.path}.tmp');
      await temp.writeAsString(text, flush: true);
      await temp.rename(f.path);
    });
    // Later writes must still run when this one fails, for example on a full disk.
    _tails[name] = next.catchError((Object _) {});
    return next;
  }

  Future<void> deleteDir(String name) async {
    final d = Directory(p.join(root.path, name));
    if (await d.exists()) await d.delete(recursive: true);
  }
}
