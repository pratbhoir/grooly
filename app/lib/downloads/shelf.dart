import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../core/answers.dart';
import '../core/api.dart';
import '../core/disk.dart';
import '../core/journal.dart';
import '../core/models.dart';
import '../core/quality.dart';
import '../core/settings.dart';
import '../player/ahead.dart';
import '../player/player.dart';
import 'downloads.dart';
import 'fetch.dart';

/// Where a song that is kept by itself comes from, most important first.
enum ShelfKind { top, liked, mix }

@immutable
class ShelfList {
  const ShelfList(this.kind, this.key, this.name, this.tracks);
  final ShelfKind kind;
  final String key, name;
  final List<Track> tracks;

  Map<String, dynamic> toJson() => {'kind': kind.name, 'key': key, 'name': name, 'tracks': [for (final t in tracks) t.toJson()]};
  static ShelfList? of(Map<String, dynamic> j) {
    final kind = ShelfKind.values.asNameMap()[j['kind']];
    return kind == null ? null : ShelfList(kind, '${j['key']}', '${j['name']}', maps(j['tracks']).map(Track.of).toList());
  }
}

/// What automatic downloads are doing, or what they wait for.
enum ShelfStep { off, waiting, wifi, battery, away, space, working, ready }

@immutable
class ShelfState {
  const ShelfState({
    this.songs = const {},
    this.lists = const [],
    this.never = const {},
    this.step = ShelfStep.off,
    this.missing = 0,
    this.tight = false,
    this.free,
    this.renewed,
  });

  /// On this phone now.
  final Map<String, Kept> songs;

  /// What should be here, from the last time the server was asked. Only what is switched on.
  final List<ShelfList> lists;

  /// Songs the listener does not want kept.
  final Map<String, Track> never;
  final ShelfStep step;

  /// Songs still to come.
  final int missing;

  /// Less is kept than was asked for, because the phone is filling up.
  final bool tight;

  /// Bytes free on the phone, when Android says so.
  final int? free;
  final DateTime? renewed;

  int get used => songs.values.fold(0, (n, k) => n + k.size);
  bool has(String id) => songs.containsKey(id);

  /// The first list with this song in it.
  ShelfList? listOf(String id) {
    for (final l in lists) {
      if (l.tracks.any((t) => t.id == id)) return l;
    }
    return null;
  }

  ShelfState copyWith({Map<String, Kept>? songs, List<ShelfList>? lists, Map<String, Track>? never, ShelfStep? step, int? missing, bool? tight, int? free, DateTime? renewed}) =>
      ShelfState(
        songs: songs ?? this.songs,
        lists: lists ?? this.lists,
        never: never ?? this.never,
        step: step ?? this.step,
        missing: missing ?? this.missing,
        tight: tight ?? this.tight,
        free: free ?? this.free,
        renewed: renewed ?? this.renewed,
      );
}

/// Automatic downloads: the songs somebody plays most, their newest favourites and the start of
/// their mixes, renewed once a day on Wi-Fi. They have room of their own, apart from downloads
/// the listener asked for, and give it back when the phone fills up.
class Shelf extends ValueNotifier<ShelfState> {
  Shelf(this._disk, this._api, this._downloads, this._settings, this._network, this._reachable, this._journal) : super(const ShelfState());
  final Disk _disk;
  final Api _api;
  final Downloads _downloads;
  final SettingsStore _settings;
  final Network _network;
  final ValueListenable<bool> _reachable;
  final Journal _journal;

  /// What always stays free on the phone.
  static const spare = 2 << 30;

  /// Room for new songs begins a little later than old ones have to go, so none come and go all day.
  static const margin = 50 << 20;
  static const sizes = [1, 2, 5];

  /// The least battery for fetching, unless the phone is charging.
  static const charge = 20;

  /// How long the app is open before it begins. Its pages come first.
  @visibleForTesting
  static Duration patience = const Duration(seconds: 6);

  /// Replaced in tests.
  static DateTime Function() clock = DateTime.now;

  /// Songs of each kind that go with a size. A mix has 50 at most.
  static int count(ShelfKind kind, int gb) {
    final times = gb >= 5 ? 4 : gb >= 2 ? 2 : 1;
    return switch (kind) { ShelfKind.top => 25 * times, ShelfKind.liked => 50 * times, ShelfKind.mix => min(25 * times, 50) };
  }

  static const mixes = ['mix1', 'mix2', 'mix3'];
  static int songsIn(int gb) => min(
      count(ShelfKind.top, gb) + count(ShelfKind.liked, gb) + mixes.length * count(ShelfKind.mix, gb), gb * 140);

  static int room(int? free, int used, int gb) => free == null ? gb << 30 : (free + used - spare).clamp(0, gb << 30);

  static const _folder = 'shelf', _index = 'shelf.json', _coverMark = 'cover-';
  File _file(String name) => File(p.join(_disk.root.path, _folder, name));
  File get _part => _file('part');

  bool has(String id) => value.has(id);
  File? fileFor(String id) {
    final k = value.songs[id];
    return k == null ? null : _file(k.name);
  }

  // --- Set-up -----------------------------------------------------------------

  ValueListenable<NowPlaying>? _now;
  late ValueListenable<bool> _playing, _waits;
  late bool Function() _casting, _busy;
  late Future<void> Function(Set<String>) _changed;

  /// What the lists were asked for: the day, the listener and the settings.
  var _asked = '';
  List<ShelfList> _lists = const [];

  Future<void> open() async {
    final j = await _disk.read(_index);
    final kept = <String, Kept>{};
    if (j is Map) {
      for (final k in maps(j['songs']).map(Kept.of).nonNulls) {
        final f = _file(k.name);
        if (await f.exists() && await f.length() == k.size) kept[k.track.id] = k;
      }
      _asked = '${j['asked'] ?? ''}';
      _lists = maps(j['lists']).map(ShelfList.of).nonNulls.toList();
      final at = j['renewed'];
      value = ShelfState(
        songs: kept,
        lists: _wanted(_lists),
        never: {for (final t in maps(j['never']).map(Track.of)) t.id: t},
        renewed: at is int ? DateTime.fromMillisecondsSinceEpoch(at) : null,
        step: _settings.value.auto ? ShelfStep.waiting : ShelfStep.off,
      );
    }
    // What a crash or an older index left behind.
    final names = {for (final k in kept.values) k.name}, albums = {for (final k in kept.values) k.track.albumId};
    final dir = Directory(p.join(_disk.root.path, _folder));
    if (!await dir.exists()) return;
    await for (final f in dir.list()) {
      if (f is! File) continue;
      final name = p.basename(f.path), album = name.startsWith(_coverMark) ? name.substring(_coverMark.length) : null;
      if (album != null && albums.contains(album)) {
        _covers.add(album);
      } else if (!names.contains(name)) {
        await deleteQuietly(f);
      }
    }
  }

  /// [changed] is told which songs are somewhere else now, before old files go. [busy] says that
  /// the songs of the queue are being fetched, which matter more.
  void attach({
    required ValueListenable<NowPlaying> now,
    required ValueListenable<bool> playing,
    required ValueListenable<bool> waits,
    required bool Function() casting,
    required bool Function() busy,
    required Future<void> Function(Set<String>) changed,
  }) {
    _now = now;
    _playing = playing;
    _waits = waits;
    _casting = casting;
    _busy = busy;
    _changed = changed;
    for (final l in <Listenable>[now, playing]) {
      l.addListener(look);
    }
    waits.addListener(() {
      _job?.rest(waits.value && playing.value);
      look();
    });
    for (final l in <Listenable>[_network, _reachable, _settings]) {
      l.addListener(_fresh);
    }
    _downloads.finished.listen((_) => look());
    look(patience);
  }

  var _open = true;

  /// Whether the app is on the screen. Android stops its network a while after, unless music plays.
  void shown(bool open) {
    _open = open;
    if (open) look(patience);
  }

  void _fresh() {
    _after = null;
    _fails = 0;
    look();
  }

  String get _song => _now?.value.track?.id ?? '';

  Timer? _soon;
  DateTime? _due;
  var _working = false, _again = false;

  /// Looks what is to do. Many calls close together count as one, and none puts off an earlier one.
  void look([Duration wait = const Duration(milliseconds: 400)]) {
    final due = DateTime.now().add(wait);
    if ((_soon?.isActive ?? false) && _due!.isBefore(due)) return;
    _soon?.cancel();
    _due = due;
    _soon = Timer(wait, () => unawaited(_work()));
  }

  // --- What to have ---------------------------------------------------------------

  List<ShelfList> _wanted(List<ShelfList> all) {
    final s = _settings.value;
    return [
      for (final l in all)
        if (switch (l.kind) { ShelfKind.top => s.autoTop, ShelfKind.liked => s.autoLiked, ShelfKind.mix => s.autoMixes }) l,
    ];
  }

  String get _askNow {
    final s = _settings.value, d = clock();
    return [d.year, d.month, d.day, _api.session?.base, _api.session?.user, s.autoGb, s.autoTop, s.autoLiked, s.autoMixes].join('|');
  }

  Future<List<ShelfList>> _ask() async {
    final s = _settings.value, gb = s.autoGb;
    Future<List<Track>> some(String by, ShelfKind kind) async {
      try {
        return await _api.songsBy(by, count(kind, gb));
      } on ServerSaid catch (e) {
        if (e.status == 403) return const []; // guests have neither plays nor favourites
        rethrow;
      }
    }

    return [
      if (s.autoTop) ShelfList(ShelfKind.top, 'top', 'Most played', await some('plays', ShelfKind.top)),
      if (s.autoLiked) ShelfList(ShelfKind.liked, 'liked', 'Favourites', await some('liked', ShelfKind.liked)),
      if (s.autoMixes)
        for (final key in mixes)
          if (await _mix(key) case final mix?) ShelfList(ShelfKind.mix, key, mix.info.name, mix.tracks.take(count(ShelfKind.mix, gb)).toList()),
    ];
  }

  /// Null when there is no such mix yet.
  Future<PlaylistPage?> _mix(String key) async {
    try {
      final page = await _api.playlist('$autoMark$key');
      if (!_reachable.value) throw const Unreachable();
      return page.tracks.isEmpty ? null : page;
    } on ServerSaid catch (e) {
      if (e.status == 404 || e.status == 403) return null;
      rethrow;
    }
  }

  Quality get _quality => Quality.values[max(Quality.high.index, _settings.value.keep.index)];

  /// Songs the server refused today, and sizes seen before.
  final _refused = <String>{};
  final _seen = <String, int>{};

  /// Nothing is fetched before this.
  DateTime? _after;
  var _fails = 0;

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
      _journal.add('Automatic downloads stopped: $e');
      _after = clock().add(const Duration(minutes: 5));
    } finally {
      _working = false;
    }
  }

  Future<void> _once() async {
    if (_now == null) return;
    if (!_settings.value.auto) {
      _job?.cancel();
      _asked = '';
      _lists = const [];
      if (value.songs.isEmpty && value.step == ShelfStep.off && value.lists.isEmpty) return;
      value = value.copyWith(lists: const [], step: ShelfStep.off, missing: 0, tight: false);
      _save();
      return _drop(value.songs.keys.toSet());
    }
    final gb = _settings.value.autoGb;
    var free = await freeSpace();
    final battery = await _batteryLow();
    if (!_settings.value.auto) return look();

    // Why nothing can be fetched right now, if so.
    final time = clock();
    final ShelfStep? stop = _network.value
        ? ShelfStep.wifi
        : _api.session == null || !_reachable.value
            ? ShelfStep.away
            : battery
                ? ShelfStep.battery
                : null;
    final mayAsk = stop == null && (_open || _playing.value) && !(_after?.isAfter(time) ?? false);

    if (_asked != _askNow && mayAsk) {
      final ask = _askNow;
      try {
        final lists = await _ask();
        if (!_reachable.value) throw const Unreachable();
        if (ask != _askNow || !_settings.value.auto) return look();
        _lists = lists;
        _asked = ask;
        _refused.clear();
        final names = {for (final l in lists) for (final t in l.tracks) t.id: t};
        value = value.copyWith(
          renewed: time,
          songs: {
            for (final MapEntry(:key, value: k) in value.songs.entries)
              key: names[key] == null ? k : Kept(names[key]!, k.quality, k.name, k.size, k.at),
          },
        );
        _save();
        _journal.add('Automatic downloads renewed');
      } on Unreachable {
        _after = time.add(const Duration(seconds: 30));
        value = value.copyWith(step: ShelfStep.away, free: free);
        return look(const Duration(seconds: 31));
      } on ServerSaid {
        _after = time.add(const Duration(minutes: 10));
      }
    }

    final lists = _wanted(_lists), quality = _quality;
    final most = room(free, value.used, gb), full = gb << 30;
    var old = most, fresh = most < full ? most - margin : most;
    final keep = <String>{}, want = <Track>[], seen = <String>{};
    var tight = false;
    for (final t in [for (final l in lists) ...l.tracks]) {
      if (!seen.add(t.id) || t.onPhone || value.never.containsKey(t.id) || _downloads.value.has(t.id)) continue;
      final k = value.songs[t.id];
      if (k == null && _refused.contains(t.id)) continue;
      final size = k?.size ?? _seen['${t.id} ${quality.name}'] ?? Ahead.guess(t, quality);
      if (size > (k == null ? fresh : old)) {
        if (most < full) tight = true;
        continue;
      }
      old -= size;
      fresh -= size;
      k == null ? want.add(t) : keep.add(t.id);
    }
    // Without lists nothing is known yet, so nothing goes.
    if (_lists.isNotEmpty || _asked == _askNow) {
      final before = value.songs.length;
      await _drop({for (final id in value.songs.keys) if (!keep.contains(id)) id});
      if (value.songs.length != before) free = await freeSpace();
    }

    final none = value.songs.isEmpty && want.isEmpty && tight;
    value = ShelfState(
      songs: value.songs,
      lists: lists,
      never: value.never,
      renewed: value.renewed,
      free: free,
      missing: want.length,
      tight: tight,
      step: none || free != null && free < spare && value.songs.isEmpty
          ? ShelfStep.space
          : want.isEmpty && _asked == _askNow
              ? ShelfStep.ready
              : stop ?? (_asked.isEmpty ? ShelfStep.waiting : ShelfStep.working),
    );

    if (_job case final job?) {
      if (stop != null || _casting() || !want.any((t) => t.id == job.id)) job.cancel();
      return;
    }
    if (want.isEmpty || stop != null || _casting() || !(_open || _playing.value)) return;
    if (_after case final a? when a.isAfter(time)) return look(a.difference(time) + const Duration(milliseconds: 50));
    if (_busy() || _playing.value && _waits.value) return look(const Duration(seconds: 3));
    unawaited(_get(want.first, quality));
  }

  // --- Fetching ---------------------------------------------------------------------

  Fetch? _job;

  Future<void> _get(Track t, Quality quality) async {
    final job = _job = Fetch(t.id);
    try {
      // Marked as a download, so on the server people who listen go first.
      final size = await job.get(_api.fileUri(t, quality: quality, keep: true), _api.session?.headers, _part);
      _seen['${t.id} ${quality.name}'] = size;
      final at = DateTime.now().millisecondsSinceEpoch;
      final name = '${t.id}-${at.toRadixString(36)}.${await fileKind(_part) ?? (t.type.isEmpty ? 'audio' : t.type)}';
      await _part.rename(_file(name).path);
      if (job.over) return await deleteQuietly(_file(name));
      value = value.copyWith(songs: {...value.songs, t.id: Kept(t, quality, name, size, at)});
      _fails = 0;
      _save();
      await _changed({t.id});
      await _extras(t);
    } on Refused catch (e) {
      if (e.status == 401) {
        _after = clock().add(const Duration(minutes: 10));
      } else {
        _refused.add(t.id);
      }
    } on FileSystemException {
      _after = clock().add(const Duration(minutes: 10)); // the phone is full
    } on Exception {
      if (!job.over) _after = clock().add(Duration(seconds: min(600, 15 << min(_fails++, 6))));
    } finally {
      if (identical(_job, job)) _job = null;
      look(const Duration(milliseconds: 100));
    }
  }

  final _covers = <String>{};

  /// The cover of a kept song, while the server cannot give it.
  File? coverFor(String albumId) => !_reachable.value && _covers.contains(albumId) ? _file('$_coverMark$albumId') : null;

  void forgetCover(String albumId) {
    if (_covers.remove(albumId)) unawaited(deleteQuietly(_file('$_coverMark$albumId')));
  }

  /// Cover and words. The song plays without them too.
  Future<void> _extras(Track t) async {
    try {
      if (!_covers.contains(t.albumId) && _downloads.savedCover(t.albumId) == null) {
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

  /// The song that plays stays until the next one begins.
  Future<void> _drop(Set<String> ids) async {
    final go = {for (final id in ids) if (id != _song && has(id)) id};
    if (go.isEmpty) return;
    final old = {for (final id in go) id: value.songs[id]!};
    value = value.copyWith(songs: {for (final e in value.songs.entries) if (!go.contains(e.key)) e.key: e.value});
    _save();
    await _changed(go);
    for (final MapEntry(:key, value: k) in old.entries) {
      if (key == _song) {
        // Its turn came in this very moment.
        value = value.copyWith(songs: {...value.songs, key: k});
        _save();
      } else {
        await deleteQuietly(_file(k.name));
      }
    }
    final albums = {for (final k in value.songs.values) k.track.albumId};
    _covers.difference(albums).forEach(forgetCover);
  }

  /// The listener does not want this song kept, or takes that back.
  Future<void> setNever(Track t, bool on) async {
    value = value.copyWith(never: on ? {...value.never, t.id: t} : ({...value.never}..remove(t.id)));
    _save();
    if (on) await _drop({t.id});
    look();
  }

  void allowAll() {
    value = value.copyWith(never: const {});
    _save();
    look();
  }

  /// This file does not play. The song is streamed instead.
  Future<void> spoiled(String id) async {
    final k = value.songs[id];
    if (k == null) return;
    _refused.add(id);
    value = value.copyWith(songs: ({...value.songs}..remove(id)));
    _save();
    await deleteQuietly(_file(k.name));
  }

  /// These songs are called something else now.
  void learn(Map<String, Track> names) {
    Track now(Track t) => names[t.id] ?? t;
    _lists = [for (final l in _lists) ShelfList(l.kind, l.key, l.name, l.tracks.map(now).toList())];
    value = value.copyWith(
      lists: _wanted(_lists),
      songs: {for (final MapEntry(:key, value: k) in value.songs.entries) key: Kept(now(k.track), k.quality, k.name, k.size, k.at)},
    );
    _save();
  }

  Future<void> clear() async {
    _soon?.cancel();
    _job?.cancel();
    _asked = '';
    _lists = const [];
    _covers.clear();
    _refused.clear();
    _seen.clear();
    _after = null;
    value = ShelfState(step: _settings.value.auto ? ShelfStep.waiting : ShelfStep.off);
    await _disk.write(_index, null);
    try {
      await _disk.deleteDir(_folder);
    } on FileSystemException {
      // A file still held is cleared at the next start.
    }
  }

  void _save() => _disk.write(_index, {
        'asked': _asked,
        if (value.renewed case final at?) 'renewed': at.millisecondsSinceEpoch,
        'lists': [for (final l in _lists) l.toJson()],
        'songs': [for (final k in value.songs.values) k.toJson()],
        'never': [for (final t in value.never.values) t.toJson()],
      }).ignore();
}

const _storage = MethodChannel('app.grooly/storage');

/// Android's word on it, or false when it says nothing. True as long as the app has had no screen.
Future<bool> _batteryLow() async {
  try {
    final j = await _storage.invokeMapMethod<String, Object?>('battery');
    final level = j?['level'];
    return level is int && level >= 0 && level < Shelf.charge && j?['charging'] != true;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    // Started by a car or a headset, where nobody tells about the battery or the free space either.
    return true;
  }
}
