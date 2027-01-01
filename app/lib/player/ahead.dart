import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../core/api.dart';
import '../core/disk.dart';
import '../core/journal.dart';
import '../core/models.dart';
import '../core/quality.dart';
import '../core/settings.dart';
import '../downloads/downloads.dart';
import '../downloads/fetch.dart';
import 'player.dart';

/// A song that is here because it was played, or is about to be.
@immutable
class Kept {
  const Kept(this.track, this.quality, this.name, this.size, this.at);
  final Track track;

  /// What was asked for when it was fetched.
  final Quality quality;

  /// Name of the file.
  final String name;
  final int size;

  /// When it was fetched or last played.
  final int at;

  Kept played(int now) => Kept(track, quality, name, size, now);

  Map<String, dynamic> toJson() => {'track': track.toJson(), 'quality': quality.name, 'name': name, 'size': size, 'at': at};

  static Kept? of(Map<String, dynamic> j) => j['track'] is Map && j['name'] is String && j['size'] is int
      ? Kept(Track.of(Map<String, dynamic>.from(j['track'] as Map)), Quality.of(j['quality'], Quality.normal), j['name'] as String,
          j['size'] as int, j['at'] is int ? j['at'] as int : 0)
      : null;
}

/// Keeps the queue playing when the network goes: fetches the next songs while one plays, and
/// holds on to the last ones. Nothing here is a download the listener asked for, so it has room
/// of its own, stays out of the list of downloads, and goes by itself.
///
/// It works only while music plays. That is when Android lets the app use the network.
class Ahead extends ValueNotifier<Map<String, Kept>> {
  Ahead(this._disk, this._api, this._downloads, this._settings, this._network, this._reachable, this._journal) : super(const {});
  final Disk _disk;
  final Api _api;
  final Downloads _downloads;
  final SettingsStore _settings;
  final Network _network;
  final ValueListenable<bool> _reachable;
  final Journal _journal;

  /// Songs to have ready on Wi-Fi and on mobile data, and played ones to hold on to.
  static const onWifi = 10, onMobile = 3, past = 10;

  /// The most room it takes, and what it always leaves free on the phone.
  static const most = 1 << 30, spare = 500 << 20;

  /// How long a song plays before others are fetched. Skipping through a list costs no data.
  @visibleForTesting
  static Duration patience = const Duration(seconds: 15);

  static const _folder = 'ahead', _index = 'ahead.json';
  File _file(String name) => File(p.join(_disk.root.path, _folder, name));
  File get _part => _file('part');

  bool has(String id) => value.containsKey(id);
  File? fileFor(String id) {
    final k = value[id];
    return k == null ? null : _file(k.name);
  }

  /// Songs that are here for another reason.
  bool Function(String id) elsewhere = (_) => false;

  int get used => value.values.fold(0, (n, k) => n + k.size);

  // --- Set-up -----------------------------------------------------------------

  ValueListenable<NowPlaying>? _now;
  late ValueListenable<bool> _playing, _waits;
  late bool Function() _casting;
  late Future<void> Function(Set<String>) _changed;

  Future<void> open() async {
    final j = await _disk.read(_index);
    final kept = <String, Kept>{};
    if (j is Map) {
      for (final k in maps(j['songs']).map(Kept.of).nonNulls) {
        final f = _file(k.name);
        if (await f.exists() && await f.length() == k.size) kept[k.track.id] = k;
      }
    }
    value = kept;
    // What a crash or an older index left behind.
    final names = {for (final k in kept.values) k.name}, albums = {for (final k in kept.values) k.track.albumId};
    final dir = Directory(p.join(_disk.root.path, _folder));
    if (!await dir.exists()) return;
    await for (final f in dir.list()) {
      if (f is! File) continue;
      final name = p.basename(f.path);
      if (name.startsWith(_coverMark) && albums.contains(name.substring(_coverMark.length))) {
        _covers.add(name.substring(_coverMark.length));
      } else if (!names.contains(name)) {
        await deleteQuietly(f);
      }
    }
  }

  /// [changed] is told which songs are somewhere else now, before old files go.
  void attach({
    required ValueListenable<NowPlaying> now,
    required ValueListenable<bool> playing,
    required ValueListenable<bool> waits,
    required bool Function() casting,
    required Future<void> Function(Set<String>) changed,
  }) {
    _now = now;
    _playing = playing;
    _waits = waits;
    _casting = casting;
    _changed = changed;
    now.addListener(_moved);
    for (final l in <Listenable>[playing, waits]) {
      l.addListener(_heard);
    }
    for (final l in <Listenable>[_network, _reachable, _settings]) {
      l.addListener(_fresh);
    }
    _downloads.finished.listen((_) => look());
  }

  // --- What is going on -----------------------------------------------------------

  final _listened = Stopwatch();
  int? _entry;
  String _song = '';

  void _moved() {
    final e = _now!.value.entry;
    if (e?.id != _entry) {
      final before = _song;
      _entry = e?.id;
      _song = e?.track.id ?? '';
      _listened.reset();
      final at = DateTime.now().millisecondsSinceEpoch;
      final next = {...value};
      for (final id in {before, _song}) {
        if (next[id] case final k?) next[id] = k.played(at);
      }
      value = next;
      _save();
      // It was streamed when its file came. Going back to it uses the file.
      if (before != _song && has(before)) unawaited(_changed({before}));
    }
    look();
  }

  void _heard() {
    _playing.value && !_waits.value ? _listened.start() : _listened.stop();
    // The song that plays needs the network more.
    _job?.rest(_waits.value && _playing.value);
    look();
  }

  /// Another network, or the server is back: what failed before may work now.
  void _fresh() {
    _after = null;
    look();
  }

  Timer? _soon;
  var _working = false, _again = false;

  void look([Duration wait = const Duration(milliseconds: 300)]) {
    _soon?.cancel();
    _soon = Timer(wait, () => unawaited(_work()));
  }

  // --- What to have ---------------------------------------------------------------

  static List<Track> next(NowPlaying n, int count) {
    final out = <Track>[], seen = {n.track?.id};
    for (var i = 1; i < n.queue.length && out.length < count; i++) {
      var at = n.index + i;
      if (at >= n.queue.length) {
        if (n.repeat != Repeat.all) break;
        at -= n.queue.length;
      }
      if (seen.add(n.queue[at].track.id)) out.add(n.queue[at].track);
    }
    return out;
  }

  /// How much may be used, given the bytes that are [free] on the phone now.
  static int room(int? free, int used) => free == null ? most : (free + used - spare).clamp(0, most);

  static int guess(Track t, Quality q) {
    final n = roughSize([t], q);
    return n > 0 ? n : max(t.seconds, 240) * 320 * 125;
  }

  Quality get _quality => _network.value ? _settings.value.mobile : _settings.value.wifi;

  /// Songs the server refused, and until when they are left alone.
  final _refused = <String, DateTime>{};

  /// Sizes seen before, which are better than a guess.
  final _sizes = <String, int>{};

  /// Nothing is fetched before this.
  DateTime? _after;

  Future<void> _work() async {
    if (_working) {
      _again = true;
      return;
    }
    _working = true;
    try {
      do {
        _again = false;
        await _once();
      } while (_again);
    } on Exception catch (e) {
      _journal.add('Keeping the queue ready failed: $e');
    } finally {
      _working = false;
    }
  }

  Future<void> _once() async {
    final now = _now;
    if (now == null) return;
    if (!_settings.value.ready) {
      _job?.cancel();
      return _drop(value.keys.toSet());
    }
    if (now.value.track == null) return;
    final free = await freeSpace();
    final n = now.value, current = n.track, wifi = !_network.value, quality = _quality;
    if (current == null) return;
    bool mine(Track t) => !t.onPhone && !_downloads.value.has(t.id) && !elsewhere(t.id);
    // The next songs already here stay when Wi-Fi ends, though fewer are fetched then.
    final coming = next(n, onWifi).where(mine).toList();
    final close = next(n, wifi ? onWifi : onMobile).where(mine).toList();
    final fetch = {if (wifi && mine(current)) current.id, for (final t in close) t.id};
    final near = {current.id, for (final t in coming) t.id};
    final gone = [for (final k in value.values) if (!near.contains(k.track.id) && mine(k.track)) k]..sort((a, b) => b.at.compareTo(a.at));

    var left = room(free, used);
    final fits = <String>{};
    for (final t in [if (mine(current)) current, ...coming, for (final k in gone.take(past)) k.track]) {
      final k = value[t.id];
      if (k == null && !fetch.contains(t.id)) continue;
      final size = k?.size ?? _sizes['${t.id} ${quality.name}'] ?? guess(t, quality);
      if (size > left) continue;
      left -= size;
      fits.add(t.id);
    }
    await _drop({for (final id in value.keys) if (!fits.contains(id)) id});

    bool better(Track t) {
      final k = value[t.id];
      // A song kept on mobile data is fetched again on Wi-Fi, before its turn comes.
      return k == null || t.id != current.id && wifi && servedAs(t, quality).index < servedAs(t, k.quality).index;
    }

    final time = DateTime.now();
    final want = [
      for (final t in [current, ...close])
        if (fetch.contains(t.id) && fits.contains(t.id) && better(t) && !(_refused[t.id]?.isAfter(time) ?? false)) t,
    ];
    final job = _job;
    if (job != null) {
      if (want.any((t) => t.id == job.id)) return;
      job.cancel();
      return;
    }
    if (want.isEmpty || !_playing.value || _waits.value || _casting() || !_reachable.value || _api.session == null) return;
    final wait = [patience - _listened.elapsed, if (_after case final a?) a.difference(time)].reduce((a, b) => a > b ? a : b);
    if (wait > Duration.zero) return look(wait + const Duration(milliseconds: 50));
    unawaited(_get(want.first, quality));
  }

  // --- Fetching ---------------------------------------------------------------------

  Fetch? _job;

  /// Whether a song is on its way.
  bool get busy => _job != null;

  Future<void> _get(Track t, Quality quality) async {
    final job = _job = Fetch(t.id);
    try {
      // Marked as a download, so on the server people who listen go first.
      final size = await job.get(_api.fileUri(t, quality: quality, keep: true), _api.session?.headers, _part, wait: _waits.value);
      _sizes['${t.id} ${quality.name}'] = size;
      final old = value[t.id];
      // Its turn came while a better copy was on the way. The one that plays stays.
      if (old != null && _song == t.id) return;
      final at = DateTime.now().millisecondsSinceEpoch;
      final name = '${t.id}-${at.toRadixString(36)}.${await fileKind(_part) ?? (t.type.isEmpty ? 'audio' : t.type)}';
      await _part.rename(_file(name).path);
      if (job.over) return await deleteQuietly(_file(name));
      value = {...value, t.id: Kept(t, quality, name, size, at)};
      _save();
      _journal.add('Ready without a network: "${t.title}"');
      await _changed({t.id});
      if (old != null) await deleteQuietly(_file(old.name));
      unawaited(_extras(t));
    } on Refused catch (e) {
      if (e.status == 401) {
        _after = DateTime.now().add(const Duration(minutes: 10));
      } else {
        _refused[t.id] = DateTime.now().add(const Duration(hours: 1));
      }
    } on FileSystemException {
      _after = DateTime.now().add(const Duration(minutes: 10)); // the phone is full
    } on Exception {
      if (!job.over) _after = DateTime.now().add(const Duration(seconds: 30));
    } finally {
      if (identical(_job, job)) _job = null;
      look();
    }
  }

  static const _coverMark = 'cover-';
  final _covers = <String>{};

  /// The cover of a kept song, while the server cannot give it.
  File? coverFor(String albumId) => !_reachable.value && _covers.contains(albumId) ? _file('$_coverMark$albumId') : null;

  void forgetCover(String albumId) {
    if (_covers.remove(albumId)) unawaited(deleteQuietly(_file('$_coverMark$albumId')));
  }

  /// Cover and words. The song plays without them too.
  Future<void> _extras(Track t) async {
    try {
      if (!_covers.contains(t.albumId) && _downloads.coverFor(t.albumId) == null) {
        final picture = await _downloads.pictureOf(t);
        if (picture != null && has(t.id)) {
          await _file('$_coverMark${t.albumId}').writeAsBytes(picture);
          _covers.add(t.albumId);
        }
      }
    } on Exception {
      // Drawn instead.
    }
    if (_settings.value.saveLyrics) await _downloads.keepWords(t);
  }

  // --- Letting go -------------------------------------------------------------------

  /// The song that plays always stays.
  Future<void> _drop(Set<String> ids) async {
    final go = {for (final id in ids) if (id != _song && has(id)) id};
    if (go.isEmpty) return;
    final old = {for (final id in go) id: value[id]!};
    value = {for (final e in value.entries) if (!go.contains(e.key)) e.key: e.value};
    _save();
    await _changed(go);
    for (final MapEntry(:key, value: k) in old.entries) {
      if (key == _song) {
        // Its turn came in this very moment.
        value = {...value, key: k};
        _save();
      } else {
        await deleteQuietly(_file(k.name));
      }
    }
    final albums = {for (final k in value.values) k.track.albumId};
    _covers.difference(albums).forEach(forgetCover);
  }

  /// This file does not play. The song is streamed instead.
  Future<void> spoiled(String id) async {
    final k = value[id];
    if (k == null) return;
    _refused[id] = DateTime.now().add(const Duration(hours: 1));
    value = {...value}..remove(id);
    _save();
    await deleteQuietly(_file(k.name));
  }

  Future<void> clear() async {
    _soon?.cancel();
    _job?.cancel();
    value = const {};
    _covers.clear();
    _refused.clear();
    _sizes.clear();
    _after = null;
    await _disk.write(_index, null);
    try {
      await _disk.deleteDir(_folder);
    } on FileSystemException {
      // A file still held is cleared at the next start.
    }
  }

  void _save() => _disk.write(_index, {'songs': [for (final k in value.values) k.toJson()]}).ignore();

}

const _storage = MethodChannel('app.grooly/storage');

/// Bytes free on the phone for this app, or null when Android does not say.
Future<int?> freeSpace() async {
  try {
    return await _storage.invokeMethod<int>('free');
  } on PlatformException {
    return null;
  } on MissingPluginException {
    return null;
  }
}
