import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/api.dart';
import '../core/disk.dart';
import '../core/kept_lyrics.dart';
import '../core/models.dart';
import '../core/settings.dart';

enum SaveState { waiting, downloading, paused, done, failed }

@immutable
class Saved {
  const Saved({
    required this.track,
    required this.state,
    this.groups = const {},
    this.size = 0,
    this.progress = 0,
    this.error = '',
    this.at = 0,
    this.kind = '',
  });

  final Track track;
  final SaveState state;

  /// What asked for this song, such as `album:<id>` or `song:<id>`.
  final Set<String> groups;
  final int size, at;
  final double progress;
  final String error;

  /// File type, when the server sent a smaller file of another type.
  final String kind;

  String get fileName => '${track.id}.${kind.isNotEmpty ? kind : track.type.isEmpty ? 'audio' : track.type}';

  Saved copyWith({Track? track, SaveState? state, Set<String>? groups, int? size, double? progress, String? error, int? at, String? kind}) => Saved(
        track: track ?? this.track,
        state: state ?? this.state,
        groups: groups ?? this.groups,
        size: size ?? this.size,
        progress: progress ?? this.progress,
        error: error ?? this.error,
        at: at ?? this.at,
        kind: kind ?? this.kind,
      );

  Map<String, dynamic> toJson() => {
        'track': track.toJson(),
        'state': state.name,
        'groups': groups.toList(),
        'size': size,
        'error': error,
        'at': at,
        if (kind.isNotEmpty) 'kind': kind,
      };

  static Saved? of(Map<String, dynamic> j) {
    if (j['track'] is! Map) return null;
    return Saved(
      track: Track.of(Map<String, dynamic>.from(j['track'] as Map)),
      state: SaveState.values.asNameMap()[j['state']] ?? SaveState.failed,
      groups: {for (final g in j['groups'] as List? ?? const []) '$g'},
      size: j['size'] as int? ?? 0,
      error: '${j['error'] ?? ''}',
      at: j['at'] as int? ?? 0,
      kind: '${j['kind'] ?? ''}',
    );
  }
}

/// An album, folder, artist or list that was downloaded as a whole.
@immutable
class SavedGroup {
  const SavedGroup(this.id, this.title, this.subtitle, this.image, this.ids);
  final String id, title, subtitle, image;
  final List<String> ids;

  /// "album", "folder", "artist", "playlist" or "favourites".
  String get kind => id.split(':').first;

  /// What the server calls it. Paths may hold colons of their own.
  String get key => id.substring(id.indexOf(':') + 1);

  Map<String, dynamic> toJson() =>
      {'id': id, 'title': title, 'subtitle': subtitle, 'image': image, 'ids': ids};
  factory SavedGroup.of(Map<String, dynamic> j) => SavedGroup(
        '${j['id']}',
        '${j['title']}',
        '${j['subtitle']}',
        '${j['image']}',
        [for (final h in j['ids'] as List? ?? const []) '$h'],
      );
}

@immutable
class SavedState {
  const SavedState(this.songs, this.groups);
  final Map<String, Saved> songs;
  final Map<String, SavedGroup> groups;

  bool has(String id) => songs[id]?.state == SaveState.done;
  Iterable<Saved> get done => songs.values.where((s) => s.state == SaveState.done);
  Iterable<Saved> get active => songs.values.where((s) => s.state != SaveState.done);
  int get used => done.fold(0, (n, s) => n + s.size);

  /// Share of [ids] on the phone, from 0 to 1, or null if none were asked for.
  double? shareOf(Iterable<String> ids) {
    if (ids.isEmpty || !ids.any(songs.containsKey)) return null;
    final sum = ids.fold(0.0, (n, h) {
      final s = songs[h];
      return n + (s == null ? 0 : s.state == SaveState.done ? 1 : s.progress.clamp(0, 1));
    });
    return sum / ids.length;
  }
}

/// Keeps songs, their covers and their lyrics on the phone.
///
/// The index file is the truth. When the app opens, it is compared with the files.
class Downloads extends ValueNotifier<SavedState> {
  Downloads(this._disk, this._api, this._settings) : super(const SavedState({}, {}));
  final Disk _disk;
  final Api _api;
  final SettingsStore _settings;
  final _finished = StreamController<Track>.broadcast();
  final _loader = FileDownloader();
  Timer? _save;

  /// Set when a request was turned down because of the storage limit.
  final notice = ValueNotifier<String?>(null);

  /// Songs that have just become playable without the server.
  Stream<Track> get finished => _finished.stream;

  static const _group = 'songs';

  File _music(Saved s) => File(p.join(_disk.root.path, 'music', s.fileName));
  File _cover(String albumId) => File(p.join(_disk.root.path, 'covers', '$albumId.webp'));

  /// The song on the phone, or null when it must be streamed.
  File? fileFor(String id) {
    final s = value.songs[id];
    return s != null && s.state == SaveState.done ? _music(s) : null;
  }

  /// File type of a song on the phone, or null when it is not here.
  String? kindOf(String id) {
    final s = value.songs[id];
    return s == null || s.state != SaveState.done ? null : s.kind.isEmpty ? s.track.type : s.kind;
  }

  final _covers = <String>{};
  File? coverFor(String albumId) => _covers.contains(albumId) ? _cover(albumId) : otherCover?.call(albumId);

  /// Only covers of songs the listener downloaded.
  File? savedCover(String albumId) => _covers.contains(albumId) ? _cover(albumId) : null;

  /// Covers that are on the phone for another reason.
  File? Function(String albumId)? otherCover;

  /// The words kept for a song: those seen last, or else those saved with its download.
  Future<Map<String, dynamic>> keptWords(String id) async {
    Future<Map<String, dynamic>> read(String name) async {
      final j = await _disk.read(name);
      return j is Map ? Map<String, dynamic>.from(j) : const {};
    }

    final seen = await read('cache/lyrics_$id.json'), saved = await read('lyrics/$id.json');
    if (seen['v'] == 2) return seen;
    if (saved['v'] == 2 || Lyrics.of(saved) != null) return saved;
    return seen;
  }

  /// Keeps what [keptWords] is to give from now on. An empty [body] drops what was there.
  /// Downloaded songs get their own copy if [save] is on.
  Future<void> rememberWords(String id, Map<String, dynamic> body, {required bool changed, required bool save}) async {
    final seen = 'cache/lyrics_$id.json', saved = 'lyrics/$id.json';
    if (body.isEmpty) {
      for (final name in [seen, saved]) {
        if (changed && await _disk.file(name).exists()) await _disk.write(name, null);
      }
      return;
    }
    if (changed || !await _disk.file(seen).exists()) await _disk.write(seen, body);
    // A copy already saved is brought up to date even if saving has been switched off since.
    if (value.has(id) && (save || await _disk.file(saved).exists())) await _disk.write(saved, body);
  }

  /// Songs on the phone that came from [path] or a folder inside it. All of them for "".
  List<Track> savedIn(String path) => [
        for (final s in value.done)
          if (path.isEmpty || s.track.filepath.startsWith('${cleanPath(path)}/')) s.track,
      ]..sort((a, b) => a.filepath.toLowerCase().compareTo(b.filepath.toLowerCase()));

  Future<void> open() async {
    final j = await _disk.read('downloads.json');
    if (j is Map) {
      final songs = {for (final s in maps(j['songs']).map(Saved.of).nonNulls) s.track.id: s};
      for (final s in songs.values.toList()) {
        if (s.state == SaveState.done) {
          final f = _music(s);
          if (!await f.exists() || await f.length() == 0) {
            songs[s.track.id] = s.copyWith(state: SaveState.failed, error: 'The file is missing', progress: 0);
          }
        }
      }
      value = SavedState(songs, {for (final g in maps(j['groups']).map(SavedGroup.of)) g.id: g});
    }
    final covers = Directory(p.join(_disk.root.path, 'covers'));
    if (await covers.exists()) {
      await for (final f in covers.list()) {
        if (f is File && p.extension(f.path) == '.webp') _covers.add(p.basenameWithoutExtension(f.path));
      }
    }

    // Songs already saved can play now. The transfer engine starts on its own,
    // so a slow or stuck one cannot keep the app from opening.
    unawaited(_engine.future.catchError((Object _) {}));
    unawaited(_startEngine());
  }

  final _engine = Completer<void>();

  Future<void> _startEngine() async {
    try {
      await _openEngine();
      _engine.complete();
    } catch (e) {
      notice.value = 'Downloads could not start. Close the app fully and open it again.';
      _engine.completeError(e);
    }
  }

  Future<void> _openEngine() async {
    _loader.updates.listen(_onUpdate);
    _loader.configureNotificationForGroup(
      _group,
      running: const TaskNotification('Downloading music', '{numFinished} of {numTotal} songs'),
      complete: const TaskNotification('Downloads finished', '{numTotal} songs are on this phone'),
      error: const TaskNotification('Some downloads stopped', '{numFailed} of {numTotal} songs need another try'),
      progressBar: true,
      groupNotificationId: _group,
    );
    await _loader.configure(globalConfig: (Config.holdingQueue, (3, 3, 3)));
    await _loader.start(autoCleanDatabase: true);
    // The package restarts tasks Android killed, five seconds after start. Check after that.
    Timer(const Duration(seconds: 9), _repair);
  }

  /// Songs marked as unfinished that nothing is working on are asked for again.
  Future<void> _repair() async {
    if (_api.session == null) return;
    final known = {for (final t in await _loader.allTasks(group: _group)) t.taskId};
    for (final r in await _loader.database.allRecords(group: _group)) {
      if (r.status == TaskStatus.paused) known.add(r.taskId);
    }
    await _startAll([
      for (final s in value.active)
        if ((s.state == SaveState.waiting || s.state == SaveState.downloading) &&
            !known.contains(s.track.id) &&
            !_queueing.contains(s.track.id))
          s,
    ]);
  }

  // --- Requests -----------------------------------------------------------

  Future<void> addSong(Track t) => _add([t], 'song:${t.id}', null);

  Future<void> addAlbum(AlbumPage a) =>
      addGroup('album:${a.album.id}', a.album.title, a.album.artistLine, a.album.image, a.tracks);

  /// Downloads [tracks] under one name. Asking again adds only what is new or failed.
  Future<void> addGroup(String id, String title, String subtitle, String image, List<Track> tracks) =>
      _add(tracks, id, SavedGroup(id, title, subtitle, image, {for (final t in tracks) t.id}.toList()));

  /// The albums that downloaded albums belong to once their songs are called [names].
  Set<String> albumsOf(Map<String, Track> names) => {
        for (final g in value.groups.values)
          if (g.kind == 'album' && g.ids.any(names.containsKey)) ?_albumOf(g, names),
      };

  /// The one album all songs of [g] are in, or null when they are in several.
  String? _albumOf(SavedGroup g, Map<String, Track> names) {
    final all = {for (final id in g.ids) ?(names[id] ?? value.songs[id]?.track)?.albumId};
    return all.length == 1 ? all.first : null;
  }

  /// Songs were renamed. The files stay as they are.
  void learn(Map<String, Track> names, Map<String, Album> albums) {
    if (!names.keys.any(value.songs.containsKey)) return;
    final songs = {
      for (final MapEntry(:key, value: s) in value.songs.entries)
        key: names[key] == null ? s : s.copyWith(track: s.track.named(names[key]!)),
    };
    final groups = <String, SavedGroup>{};
    for (final g in value.groups.values) {
      final a = g.kind == 'album' && g.ids.any(names.containsKey) ? albums[_albumOf(g, names)] : null;
      if (a == null) {
        groups[g.id] ??= g;
        continue;
      }
      // Two downloaded albums that became one are one download.
      final id = 'album:${a.id}', other = groups[id] ?? (id == g.id ? null : value.groups[id]);
      groups[id] = SavedGroup(id, a.title, a.artistLine, a.image, {...?other?.ids, ...g.ids}.toList());
      if (id == g.id) continue;
      for (final MapEntry(:key, value: s) in songs.entries.toList()) {
        if (s.groups.contains(g.id)) songs[key] = s.copyWith(groups: {...s.groups.where((x) => x != g.id), id});
      }
    }
    _set(songs, groups);
    unawaited(() async {
      for (final t in names.values) {
        if (value.has(t.id) && !_covers.contains(t.albumId)) await _extras(value.songs[t.id]!.track);
      }
    }());
  }

  /// Gets the cover of an album again, because it was changed.
  Future<void> freshCover(String albumId) async {
    if (!_covers.contains(albumId)) return;
    final song = value.songs.values.where((s) => s.track.albumId == albumId).firstOrNull;
    if (song != null) await _picture(song.track, again: true);
  }

  /// Bytes left under the storage limit, or null when there is none.
  int? get room {
    final limit = _settings.value.limitGb;
    return limit == 0 ? null : (limit * (1 << 30) - value.used).clamp(0, limit * (1 << 30));
  }

  Future<void> _add(List<Track> tracks, String group, SavedGroup? info) async {
    if (_full) {
      notice.value = 'Downloads have reached the ${_settings.value.limitGb} GB limit. Raise it in Settings.';
      return;
    }
    notice.value = null;
    final songs = Map.of(value.songs);
    // A song taken out of a playlist since the last time goes, unless something else asked for it.
    final gone = <Saved>[];
    if (info != null && info.kind == 'playlist') {
      for (final h in value.groups[group]?.ids ?? const <String>[]) {
        final s = songs[h];
        if (s == null || info.ids.contains(h)) continue;
        final left = {...s.groups}..remove(group);
        if (left.isEmpty) {
          gone.add(s);
          songs.remove(h);
        } else {
          songs[h] = s.copyWith(groups: left);
        }
      }
    }
    final fresh = <Saved>[];
    for (final t in tracks) {
      final old = songs[t.id];
      if (old != null) {
        final again = old.state == SaveState.failed;
        songs[t.id] = old.copyWith(
          groups: {...old.groups, group},
          state: again ? SaveState.waiting : null,
          error: again ? '' : null,
          progress: again ? 0 : null,
        );
        if (again) fresh.add(songs[t.id]!);
      } else {
        final s = Saved(
          track: t,
          state: SaveState.waiting,
          groups: {group},
          at: DateTime.now().millisecondsSinceEpoch,
        );
        songs[t.id] = s;
        fresh.add(s);
      }
    }
    _set(songs, info == null ? null : {...value.groups, info.id: info});
    if (gone.isNotEmpty) await _delete(gone);
    try {
      await _engine.future;
    } catch (_) {
      return;
    }
    if (await _loader.permissions.status(PermissionType.notifications) != PermissionStatus.granted) {
      await _loader.permissions.request(PermissionType.notifications);
    }
    await _startAll(fresh);
  }

  /// Songs being handed to the transfer engine at this moment.
  final _queueing = <String>{};

  /// Hands songs over in batches, so a folder of hundreds is quick and can still be
  /// cancelled half way.
  Future<void> _startAll(List<Saved> list) async {
    final ids = [for (final s in list) s.track.id];
    _queueing.addAll(ids);
    try {
      await _engine.future;
      for (var i = 0; i < ids.length; i += 40) {
        if (_api.session == null) return;
        final batch = [
          for (final h in ids.skip(i).take(40))
            if (value.songs[h] case final s? when s.state != SaveState.done && s.state != SaveState.failed) s,
        ];
        if (batch.isEmpty) continue;
        final ok = await _loader.enqueueAll([for (final s in batch) _task(s)]);
        final gone = <String>[];
        final songs = Map.of(value.songs);
        for (final (n, s) in batch.indexed) {
          final now = songs[s.track.id];
          if (now == null) {
            gone.add(s.track.id);
          } else if (n >= ok.length || !ok[n]) {
            songs[s.track.id] = now.copyWith(state: SaveState.failed, error: 'Android did not accept the download');
          }
        }
        _set(songs, null);
        if (gone.isNotEmpty) await _loader.cancelTasksWithIds(gone);
      }
    } catch (_) {
      final songs = Map.of(value.songs);
      for (final h in ids) {
        final s = songs[h];
        if (s != null && s.state == SaveState.waiting) {
          songs[h] = s.copyWith(state: SaveState.failed, error: 'Downloads could not start');
        }
      }
      _set(songs, null);
    } finally {
      _queueing.removeAll(ids);
    }
  }

  bool get _full {
    final limit = _settings.value.limitGb;
    return limit > 0 && value.used >= limit * (1 << 30);
  }

  Task _task(Saved s) => DownloadTask(
        taskId: s.track.id,
        url: _api.fileUri(s.track, quality: _settings.value.keep, keep: true).toString(),
        headers: _api.session!.headers,
        filename: s.fileName,
        baseDirectory: BaseDirectory.applicationSupport,
        directory: 'music',
        group: _group,
        updates: Updates.statusAndProgress,
        requiresWiFi: _settings.value.wifiOnly,
        allowPause: true,
        retries: 3,
        displayName: s.track.title,
      );

  Future<void> _start(Saved s) async {
    if (_api.session == null) return;
    _put(s.copyWith(state: SaveState.waiting, error: '', progress: 0));
    try {
      await _engine.future;
    } catch (_) {
      _put(s.copyWith(state: SaveState.failed, error: 'Downloads could not start'));
      return;
    }
    final ok = await _loader.enqueue(_task(s));
    if (!ok) _put(s.copyWith(state: SaveState.failed, error: 'Android did not accept the download'));
  }

  Future<void> retry(String id) async {
    final s = value.songs[id];
    if (s != null) await _start(s);
  }

  Future<void> retryAll() async {
    final songs = Map.of(value.songs);
    final again = <Saved>[];
    for (final s in value.songs.values.where((s) => s.state == SaveState.failed)) {
      again.add(songs[s.track.id] = s.copyWith(state: SaveState.waiting, error: '', progress: 0));
    }
    notice.value = null;
    _set(songs, null);
    await _startAll(again);
  }

  Future<void> pause(String id) async {
    final t = await _loader.taskForId(id);
    // A song still waiting its turn cannot be paused, so it keeps its place.
    if (t != null) await _loader.pause(t);
  }

  Future<void> resume(String id) async {
    final s = value.songs[id];
    final t = await _loader.taskForId(id) ?? (await _loader.database.recordForId(id))?.task;
    if (t != null && await _loader.resume(t)) return;
    if (s != null) await _start(s);
  }

  /// Drops [group]. A song goes only when nothing else asked for it.
  Future<void> removeGroup(String group) async {
    final songs = Map.of(value.songs);
    final gone = <Saved>[];
    for (final s in value.songs.values) {
      if (!s.groups.contains(group)) continue;
      final left = {...s.groups}..remove(group);
      if (left.isEmpty) {
        gone.add(s);
        songs.remove(s.track.id);
      } else {
        songs[s.track.id] = s.copyWith(groups: left);
      }
    }
    _set(songs, {...value.groups}..remove(group));
    await _delete(gone);
  }

  Future<void> removeSong(String id) async {
    final s = value.songs[id];
    if (s == null) return;
    _set(Map.of(value.songs)..remove(id), {
      for (final g in value.groups.values)
        if (!(g.ids.length == 1 && g.ids.first == id))
          g.id: SavedGroup(g.id, g.title, g.subtitle, g.image, [...g.ids]..remove(id)),
    });
    await _delete([s]);
  }

  Future<void> removeAll() async {
    final all = value.songs.values.toList();
    _set({}, {});
    await _delete(all);
  }

  Future<void> _delete(List<Saved> gone) async {
    final running = [for (final s in gone) if (s.state != SaveState.done) s.track.id];
    if (running.isNotEmpty) {
      try {
        await _loader.cancelTasksWithIds(running);
      } on Exception {
        // A transfer that cannot be stopped is ignored when it ends. The files still go.
      }
    }
    final albums = {for (final s in value.songs.values) s.track.albumId};
    for (final s in gone) {
      await _remove(_music(s));
      await _remove(_disk.file('lyrics/${s.track.id}.json'));
      if (!albums.contains(s.track.albumId) && _covers.remove(s.track.albumId)) {
        await _remove(_cover(s.track.albumId));
      }
    }
  }

  static Future<void> _remove(File f) async {
    try {
      if (await f.exists()) await f.delete();
    } on FileSystemException {
      // Android may still hold the file while it plays. It is no longer listed.
    }
  }

  // --- Progress -----------------------------------------------------------

  /// Lets a test stand in for Android.
  @visibleForTesting
  Future<void> receive(TaskUpdate u) => _onUpdate(u);

  Future<void> _onUpdate(TaskUpdate u) async {
    final s = value.songs[u.task.taskId];
    if (s == null) return;
    switch (u) {
      case TaskProgressUpdate(:final progress, :final expectedFileSize):
        if (progress < 0 || progress >= 1 || s.state == SaveState.done) return;
        _put(
          s.copyWith(
            state: SaveState.downloading,
            progress: progress,
            size: expectedFileSize > 0 ? expectedFileSize : null,
          ),
          keep: false,
        );
      case TaskStatusUpdate(:final status, :final exception, :final responseStatusCode):
        switch (status) {
          case TaskStatus.enqueued || TaskStatus.waitingToRetry:
            _put(s.copyWith(state: SaveState.waiting));
          case TaskStatus.running:
            _put(s.copyWith(state: SaveState.downloading));
          case TaskStatus.paused:
            _put(s.copyWith(state: SaveState.paused));
          case TaskStatus.complete:
            await _complete(s);
          case TaskStatus.notFound:
            _put(s.copyWith(state: SaveState.failed, error: 'The server no longer has this file'));
          case TaskStatus.failed:
            _put(s.copyWith(
              state: SaveState.failed,
              error: responseStatusCode == 401
                  ? 'Sign in again, then retry'
                  : exception is TaskFileSystemException
                      ? 'There is not enough space on this phone'
                      : 'The connection was lost',
            ));
          case TaskStatus.canceled:
            break;
        }
    }
  }

  Future<void> _complete(Saved s) async {
    if (s.state == SaveState.done) return;
    final f = _music(s);
    final size = await f.exists() ? await f.length() : 0;
    // `size` was filled from the length the server announced, when it gave one.
    if (size == 0 || (s.size > 0 && size != s.size)) {
      await _remove(f);
      _put(s.copyWith(state: SaveState.failed, error: 'The file arrived incomplete', progress: 0, size: 0));
      return;
    }
    await _extras(s.track);
    final still = value.songs[s.track.id];
    if (still == null) {
      await _delete([s]);
      return;
    }
    var latest = still;
    // A smaller file is of another type than the song on the server. Its name should say so.
    final kind = await fileKind(f);
    if (kind != null && kind != kindFamily(s.track.type)) {
      try {
        latest = latest.copyWith(kind: kind);
        await f.rename(_music(latest).path);
      } on FileSystemException {
        latest = latest.copyWith(kind: s.kind);
      }
    }
    _put(latest.copyWith(state: SaveState.done, size: size, progress: 1, error: ''));
    _finished.add(s.track);
    if (_full) {
      final waiting = value.songs.values.where((e) => e.state == SaveState.waiting).toList();
      if (waiting.isNotEmpty) {
        await _loader.cancelTasksWithIds([for (final w in waiting) w.track.id]);
        final songs = Map.of(value.songs);
        for (final w in waiting) {
          songs[w.track.id] = w.copyWith(state: SaveState.failed, error: 'Stopped at the storage limit');
        }
        _set(songs, null);
        notice.value = 'Downloads have reached the ${_settings.value.limitGb} GB limit. Raise it in Settings.';
      }
    }
  }

  /// With limits, so a stalled cover cannot keep a finished song from being marked as saved.
  late final _pictures = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 6),
    receiveTimeout: const Duration(seconds: 15),
    responseType: ResponseType.bytes,
  ));

  /// The cover of [t], or null when its album has none. Throws when the server is away.
  Future<List<int>?> pictureOf(Track t) async {
    final url = _api.coverUrl(t.image, 'large');
    if (url == null) return null;
    final r = await _pictures.get<List<int>>(url, options: Options(headers: _api.pictureHeaders));
    // "no-store" marks the server's stand-in for a missing cover.
    final real = !'${r.headers.value('cache-control')}'.contains('no-store') && (r.data?.isNotEmpty ?? false);
    return real ? r.data : null;
  }

  /// With [again] the picture that is here is replaced, and stays if the server is away.
  Future<void> _picture(Track t, {bool again = false}) async {
    if (again || !_covers.contains(t.albumId)) {
      try {
        if (_api.coverUrl(t.image, 'large') != null) {
          final picture = await pictureOf(t);
          if (picture != null) {
            final f = _cover(t.albumId);
            await f.parent.create(recursive: true);
            await f.writeAsBytes(picture, flush: true);
            _covers.add(t.albumId);
          } else if (again && _covers.remove(t.albumId)) {
            await _remove(_cover(t.albumId));
          }
        }
      } on Exception {
        // The cover is shown from the network, or drawn, until then.
      }
    }
  }

  /// Cover and lyrics. Losing either must not fail the song.
  Future<void> _extras(Track t) async {
    await _picture(t);
    if (_settings.value.saveLyrics) {
      final body = await keepWords(t);
      // The song is not marked as downloaded yet, so its own copy is written here.
      if (body.isNotEmpty) await _disk.write('lyrics/${t.id}.json', body);
    }
  }

  /// Gets the words of [t], to have them without the server. Empty when that fails.
  Future<Map<String, dynamic>> keepWords(Track t) async {
    try {
      final before = await keptWords(t.id);
      final body = keptLyrics((await _api.lyrics(t)).body, before);
      await rememberWords(t.id, body, changed: jsonEncode(body) != jsonEncode(before), save: false);
      return body;
    } on Exception {
      return const {}; // asked for again when the lyrics page opens
    }
  }

  void _put(Saved s, {bool keep = true}) => _set({...value.songs, s.track.id: s}, null, keep: keep);

  void _set(Map<String, Saved> songs, Map<String, SavedGroup>? groups, {bool keep = true}) {
    value = SavedState(songs, groups ?? value.groups);
    if (!keep) return;
    _save ??= Timer(const Duration(milliseconds: 300), () {
      _save = null;
      _disk.write('downloads.json', {
        'songs': [for (final s in value.songs.values) s.toJson()],
        'groups': [for (final g in value.groups.values) g.toJson()],
      }).ignore();
    });
  }
}

/// What a file really is, seen from its first bytes. Null when that is not certain.
Future<String?> fileKind(File f) async {
  final r = await f.open();
  try {
    return kindOfBytes(await r.read(12));
  } finally {
    await r.close();
  }
}

String? kindOfBytes(List<int> b) {
  if (b.length < 12) return null;
  final head = String.fromCharCodes(b);
  if (head.startsWith('OggS')) return 'opus';
  if (head.startsWith('fLaC')) return 'flac';
  if (head.startsWith('ID3')) return 'mp3';
  if (head.startsWith('RIFF')) return 'wav';
  return head.substring(4, 8) == 'ftyp' ? 'm4a' : null;
}

/// Types that begin the same count as one.
String kindFamily(String type) => switch (type) {
      'ogg' || 'oga' || 'opus' => 'opus',
      'm4a' || 'm4b' || 'mp4' || 'alac' || 'aac' => 'm4a',
      'mp3' || 'flac' || 'wav' => type,
      _ => type,
    };
