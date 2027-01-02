import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'answers.dart';
import 'disk.dart';
import 'home.dart';
import 'models.dart';
import 'quality.dart';
import 'requests.dart';
import 'session.dart';
import 'song_edit.dart';

/// The server could not be reached at all.
class Unreachable implements Exception {
  const Unreachable();
  @override
  String toString() => 'Can\'t reach your server';
}

/// The server answered, but refused or failed.
class ServerSaid implements Exception {
  const ServerSaid(this.status, this.message);
  final int status;
  final String message;
  @override
  String toString() => message;
}

/// How far a scan has come.
typedef ScanNow = ({bool running, int done, int all});

/// The list of songs heard lately, on any device.
const recentList = 'recent';

/// Every request the app makes to the Grooly server.
class Api {
  Api({required this.disk, required this.onSession, required this.onReachable, Dio? dio}) : _dio = dio ?? Dio() {
    _dio.options
      ..connectTimeout = const Duration(seconds: 6)
      ..receiveTimeout = const Duration(seconds: 25)
      ..headers['User-Agent'] = 'Grooly/1.11'
      ..validateStatus = (_) => true;
  }

  static const root = '/api/v1';
  final Dio _dio;
  final Disk disk;

  /// Told null when the sign-in has ended.
  final void Function(Session?) onSession;
  final void Function(bool) onReachable;

  /// What the server last said about itself, such as 0.3.0.
  final serverVersion = ValueNotifier('');

  Session? session;

  Never _fail(DioException e) {
    if (e.type != DioExceptionType.cancel) onReachable(false);
    throw const Unreachable();
  }

  static String _message(Response<dynamic> r) {
    final d = r.data;
    return d is Map && d['error'] is String && '${d['error']}'.isNotEmpty ? '${d['error']}' : 'The server returned an error (${r.statusCode})';
  }

  /// [patience] is for requests that may rightly take long. Running out of it does
  /// not mean the server is away.
  Future<Response<dynamic>> _send(String method, String path,
      {Object? body, Map<String, dynamic>? query, Duration? patience}) async {
    if (Zone.current[#copies] == true) throw const Unreachable();
    final used = session;
    if (used == null) throw const ServerSaid(401, 'Sign in first');
    Future<Response<dynamic>> go(Session s) => _dio.request<dynamic>(
          '${s.base}$root$path',
          data: body,
          queryParameters: query,
          options: Options(
            method: method,
            headers: s.headers,
            receiveTimeout: patience,
            contentType: body is Uint8List ? 'application/octet-stream' : null,
          ),
        );
    try {
      var r = await go(used);
      onReachable(true);
      if (r.statusCode == 401) {
        if (identical(session, used)) {
          // A sign-in lasts as long as the app is used, so a refusal is final.
          session = null;
          onSession(null);
        }
        // Somebody may have signed in again while this request was away.
        final now = session;
        if (now == null) throw const ServerSaid(401, 'Your sign-in has expired');
        r = await go(now);
      }
      return r;
    } on DioException catch (e) {
      if (patience != null && e.type == DioExceptionType.receiveTimeout) {
        throw const ServerSaid(0, 'Your server took too long to answer');
      }
      _fail(e);
    }
  }

  Future<Object?> _json(String method, String path,
      {Object? body, Map<String, dynamic>? query, Duration? patience}) async {
    final r = await _send(method, path, body: body, query: query, patience: patience);
    final code = r.statusCode ?? 0;
    if (code < 200 || code > 299) throw ServerSaid(code, _message(r));
    return r.data;
  }

  /// Runs [ask] with the copies on the phone only, so nothing waits for a server that is away.
  /// Throws [Unreachable] where there is no copy.
  static Future<T> copies<T>(Future<T> Function() ask) => runZoned(ask, zoneValues: {#copies: true});

  /// Like [_json], but keeps a copy for when the server is out of reach.
  Future<Object?> _saved(String key, String path, {Map<String, dynamic>? query}) async {
    final name = cacheName(key);
    if (Zone.current[#copies] == true) return await disk.read(name) ?? (throw const Unreachable());
    try {
      final data = await _json('GET', path, query: query);
      disk.write(name, data).ignore();
      return data;
    } on Unreachable {
      final copy = await disk.read(name);
      if (copy == null) rethrow;
      return copy;
    }
  }

  /// A safe file name for [key]. The hash keeps folders named in Hindi or other
  /// scripts apart, because every letter outside ASCII becomes "_".
  static String cacheName(String key) {
    var h = 0x811c9dc5;
    for (final c in key.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    final plain = key.replaceAll(RegExp('[^A-Za-z0-9_-]'), '_');
    return 'cache/${plain.length > 60 ? plain.substring(0, 60) : plain}_${h.toRadixString(16)}_${key.length}.json';
  }

  static Map<String, dynamic> _map(Object? v) {
    if (v is Map) return Map<String, dynamic>.from(v);
    throw const ServerSaid(0, 'This address answered, but not like a Grooly server');
  }

  // --- Signing in ---------------------------------------------------------

  /// Asks what answers at the address a person typed.
  Future<({String base, String server})> _find(String typed) async {
    final base = normalizeAddress(typed) ?? '';
    final Response<dynamic> r;
    try {
      r = await _dio.get<dynamic>('$base$root/hello', options: Options(receiveTimeout: const Duration(seconds: 8)));
    } on DioException catch (e) {
      _fail(e);
    }
    final j = r.data;
    if (j is! Map || j['app'] != 'Grooly') throw const ServerSaid(0, 'This address answered, but not like a Grooly server');
    if (j['setup'] == true) {
      throw const ServerSaid(0, 'This server is new and has no owner yet. Open its address in a browser first');
    }
    serverVersion.value = text(j['version']);
    return (base: base, server: text(j['id']));
  }

  Future<Session> _enter(String typed, String path, Map<String, String> body) async {
    final at = await _find(typed);
    final Response<dynamic> r;
    try {
      r = await _dio.post<dynamic>('${at.base}$root$path', data: body);
    } on DioException catch (e) {
      _fail(e);
    }
    onReachable(true);
    if (r.statusCode != 200) throw ServerSaid(r.statusCode ?? 0, _message(r));
    final j = _map(r.data), user = j['user'];
    if (j['token'] is! String || user is! Map) throw const ServerSaid(0, 'This address answered, but not like a Grooly server');
    return Session(base: at.base, token: '${j['token']}', user: text(user['name']), server: at.server);
  }

  Future<Session> login(String typed, String user, String password) =>
      _enter(typed, '/signin', {'name': user, 'password': password});
  Future<Session> pair(String typed, String code) => _enter(typed, '/pair/use', {'code': code});

  /// Takes this phone off the server's list of devices. The app signs out either way.
  Future<void> leave() async {
    try {
      await _json('POST', '/signout', body: const {}).timeout(const Duration(seconds: 4));
    } on Exception {
      // The server forgets a phone it has not seen for 90 days.
    }
  }

  // --- Library ------------------------------------------------------------

  /// Minutes ahead of UTC, so "today" and "this week" are the listener's own.
  static Map<String, dynamic> get _zone => {'tz': DateTime.now().timeZoneOffset.inMinutes};

  Future<List<Quality>> qualities() async {
    try {
      final l = await _json('GET', '/qualities');
      final known = [for (final q in l is List ? l : const []) ?Quality.values.asNameMap()['$q']];
      return known.isEmpty ? const [Quality.original] : known;
    } on ServerSaid {
      return const [Quality.original];
    }
  }

  Future<Map<String, dynamic>> levels(List<String> ids) async =>
      _map(await _json('POST', '/levels', body: {'ids': ids}));

  Future<bool> ping() async {
    try {
      await user();
      return true;
    } on Unreachable {
      return false;
    } on ServerSaid {
      return true;
    }
  }

  Future<Map<String, dynamic>> user() async {
    final used = session;
    final j = _map(await _json('GET', '/hello'));
    serverVersion.value = text(j['version']);
    if (j['user'] is Map) return Map<String, dynamic>.from(j['user'] as Map);
    if (j['app'] == 'Grooly' && identical(used, session)) {
      session = null;
      onSession(null);
    }
    throw const ServerSaid(401, 'Your sign-in has expired');
  }

  /// What the home page is to show this listener. Null when the server is older than that, or
  /// is out of reach and never said.
  Future<HomeInfo?> homeInfo() async {
    try {
      return HomeInfo.of(await _saved('home', '/home', query: _zone));
    } on Unreachable {
      return null;
    } on ServerSaid catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  /// Puts a card of the home page away on every device, or brings it back.
  Future<void> closeCard(String key, bool closed) => _json(closed ? 'PUT' : 'DELETE', '/tips/$key');

  /// Songs in any order, from everything or only from favourites.
  Future<List<Track>> anySongs({bool liked = false}) async =>
      readSongs(await _json('GET', '/songs', query: {'by': liked ? 'likedrandom' : 'random', 'limit': 500}));

  /// Artists to choose from: found by name, or all of them with the most fitting first.
  Future<List<Artist>> someArtists({String find = '', int skip = 0, int limit = 60}) async => maps(await _json('GET', '/artists',
          query: find.isEmpty ? {'by': 'yours', 'skip': skip, 'limit': limit} : {'q': find, 'limit': limit}))
      .map(readArtist)
      .toList();
  Future<List<Artist>> likedArtists() async =>
      maps(await _json('GET', '/artists', query: {'by': 'liked', 'limit': 200})).map(readArtist).toList();
  Future<void> likeArtists(List<String> on, List<String> off) =>
      _json('POST', '/artists/likes', body: {'on': on, 'off': off});

  /// [yours] asks for the artists that fit the listener best, which older servers do not know.
  Future<List<HomeRow>> home({bool yours = false}) async {
    // Guests have no history and no plays, and the server says so.
    Future<Object?> mine(String key, String path, Map<String, dynamic> query) async {
      try {
        return await _saved(key, path, query: query);
      } on ServerSaid catch (e) {
        if (e.status == 403) return const [];
        rethrow;
      }
    }

    final [autos, heard, often, artists, fresh] = await Future.wait([
      _saved('autos', '/autos', query: _zone),
      mine('home_history', '/history', {'limit': 80}),
      mine('home_often', '/songs', {'by': 'plays', 'limit': 12}),
      _saved('home_artists', '/artists', query: {'by': yours ? 'yours' : 'plays', 'limit': 12}),
      _saved('home_new', '/albums', query: {'by': 'new', 'limit': 16}),
    ]);
    final seen = <String>{};
    final recent = [
      for (final p in maps(heard))
        if (p['song'] case final Map<dynamic, dynamic> s when s['playable'] != false && seen.add('${s['albumId']}'))
          Album(
            id: '${s['albumId']}',
            title: text(s['album']),
            artists: readBy(Map<String, dynamic>.from(s)),
            image: coverId(s['albumId']),
          ),
    ];
    return homeRows(
      autos: maps(autos).map(readAuto).toList(),
      recent: recent.take(16).toList(),
      // A song heard once is not yet one that is played most.
      repeated: readSongs([for (final j in maps(often)) if (whole(j['plays']) >= 2) j]),
      artists: maps(artists).map(readArtist).toList(),
      fresh: maps(fresh).map(readAlbum).toList(),
    );
  }

  /// The server does not count ahead. A full page means there may be more.
  Future<({List<T> items, int total})> _page<T>(
      String kind, int start, int limit, String sort, T Function(Map<String, dynamic>) read) async {
    final l = maps(await _saved('all_${kind}_${sort}_$start', '/$kind',
        query: {'by': sort, 'skip': start, 'limit': limit}));
    return (items: l.map(read).toList(), total: start + l.length + (l.length < limit ? 0 : 1));
  }

  /// [sort] is new, name, year, last or plays.
  Future<({List<Album> items, int total})> albums(int start, {int limit = 60, String sort = 'new'}) =>
      _page('albums', start, limit, sort, readAlbum);

  /// [sort] is name, songs, last or plays.
  Future<({List<Artist> items, int total})> artists(int start, {int limit = 60, String sort = 'name'}) =>
      _page('artists', start, limit, sort, readArtist);

  Future<AlbumPage> album(String id) async {
    final j = _map(await _saved('album_$id', '/albums/$id'));
    final tracks = readSongs(j['songs']);
    return AlbumPage(
        readAlbum(Map<String, dynamic>.from(j['album'] as Map), seconds: tracks.fold(0, (n, t) => n + t.seconds)), tracks);
  }

  Future<ArtistPage> artist(String id) async {
    final j = _map(await _saved('artist_$id', '/artists/$id', query: {'limit': 12}));
    return ArtistPage(
      readArtist(j),
      readSongs(j['top']),
      {
        'Albums': maps(j['albums']).map(readAlbum).toList(),
        'Appears on': maps(j['appears']).map(readAlbum).toList(),
      }..removeWhere((_, v) => v.isEmpty),
      near: maps(j['near']).map(readArtist).toList(),
      photo: text(j['photo']),
    );
  }

  Future<List<Track>> artistTracks(String id) async =>
      readSongs(_map(await _json('GET', '/artists/$id', query: {'limit': 5000}))['top']);

  Future<FolderPage> folder(String path) async {
    final j = _map(await _saved('folder_${cleanPath(path)}', '/browse', query: {'path': folderQuery(path)}));
    return FolderPage(
      path,
      [for (final f in maps(j['folders'])) Folder(text(f['name']), slashes(text(f['path'])), whole(f['songs']))],
      readSongs(j['songs']),
    );
  }

  Future<List<Track>> folderTracks(String path) async =>
      readSongs(_map(await _json('GET', '/browse', query: {'path': folderQuery(path), 'deep': 1}))['songs']);

  /// The first songs in the order of "plays" or "liked", as they are now.
  Future<List<Track>> songsBy(String by, int limit) async => readSongs(await _json('GET', '/songs', query: {'by': by, 'limit': limit}));

  Future<List<Track>> favorites() async {
    final out = <Track>[];
    while (true) {
      final l = maps(await _saved('liked_${out.length}', '/songs', query: {'by': 'liked', 'limit': 500, 'skip': out.length}));
      out.addAll(l.map(readSong));
      if (l.length < 500) return out;
    }
  }

  /// Taking a song out returns since when it was a favourite. Sent back as [was],
  /// that gives it its old place in the list.
  Future<int?> setFavorite(String type, String id, bool on, {int? was}) async {
    final kind = switch (type) { 'album' => 'albums', 'artist' => 'artists', _ => 'songs' };
    final r = await _json(on ? 'PUT' : 'DELETE', '/$kind/$id/like', query: was == null ? null : {'was': was});
    final since = r is Map ? r['was'] : null;
    return since is int && since > 0 ? since : null;
  }

  // --- Search -------------------------------------------------------------

  Future<TopResults> search(String q) async {
    final j = _map(await _json('GET', '/search', query: {'q': q, 'limit': 8}));
    final tracks = readSongs(j['songs']);
    final albums = maps(j['albums']).map(readAlbum).toList(), artists = maps(j['artists']).map(readArtist).toList();
    final typed = q.trim().toLowerCase();
    // Somebody who types a whole name wants that artist or album. Otherwise the best song leads.
    final top = artists.where((a) => a.name.toLowerCase() == typed).firstOrNull ??
        albums.where((a) => a.title.toLowerCase() == typed).firstOrNull ??
        tracks.firstOrNull ??
        artists.firstOrNull ??
        albums.firstOrNull;
    return TopResults(top, tracks, albums.take(8).toList(), artists, instead: text(j['instead']));
  }

  Future<List<Object>> searchType(String q, String type) async {
    final j = _map(await _json('GET', '/search', query: {'q': q, 'limit': 50}));
    return switch (type) {
      'albums' => maps(j['albums']).map(readAlbum).toList(),
      'artists' => maps(j['artists']).map(readArtist).toList(),
      _ => readSongs(j['songs']),
    };
  }

  // --- Scanning -----------------------------------------------------------

  /// True when this account may change the server.
  Future<bool> admin() async => (await user())['role'] == 'owner';

  static ScanNow _scan(Object? v) {
    final j = _map(v);
    return (running: j['running'] == true, done: whole(j['done']), all: whole(j['all']));
  }

  /// What a scan is doing now.
  Future<ScanNow> scanNow() async => _scan(await _json('GET', '/scan'));

  /// Looks for files that are new, changed or gone. While a scan runs, this does nothing.
  Future<ScanNow> startScan() async => _scan(await _json('POST', '/scan'));

  Future<int> songCount() async {
    final totals = _map(await _json('GET', '/server'))['totals'];
    return totals is Map ? whole(totals['songs']) : 0;
  }

  // --- Playlists ----------------------------------------------------------

  /// Newest first, with pinned ones on top.
  Future<List<Playlist>> playlists() async {
    final all = maps(await _saved('playlists', '/playlists')).map(readList).toList();
    return [...all.where((p) => p.pinned), ...all.where((p) => !p.pinned)];
  }

  Future<Playlist> createPlaylist(String name) async =>
      Playlist(id: text(_map(await _json('POST', '/playlists', body: {'name': name}))['id']), name: name.trim());
  Future<void> renamePlaylist(Playlist p, String name) => _json('PUT', '/playlists/${p.id}', body: {'name': name});

  /// Pins it, or takes the pin away.
  Future<void> pinPlaylist(Playlist p) => _json('PUT', '/playlists/${p.id}', body: {'pinned': !p.pinned});
  Future<void> deletePlaylist(String id) => _json('DELETE', '/playlists/$id');

  Future<PlaylistPage> playlist(String id) async {
    if (id.startsWith(autoMark)) {
      final key = id.substring(autoMark.length);
      final j = _map(await _saved('auto_$key', '/autos/${Uri.encodeComponent(key)}', query: _zone));
      return PlaylistPage(readAuto(j), readSongs(j['songs']));
    }
    if (id == recentList) {
      final seen = <String>{};
      final heard = [for (final p in maps(await _saved('history', '/history', query: {'limit': 300}))) p['song']];
      return PlaylistPage(Playlist(id: id, name: 'Recently played'), readSongs(heard).where((t) => seen.add(t.id)).toList());
    }
    return _read(await _saved('playlist_$id', '/playlists/$id'));
  }

  PlaylistPage _read(Object? answer) {
    final j = _map(answer);
    final items = maps(j['items']);
    final tracks = [
      for (final i in items)
        if (i['song'] case final Map<dynamic, dynamic> s when s['playable'] != false)
          readSong(Map<String, dynamic>.from(s), item: text(i['id'])),
    ];
    return PlaylistPage(
      readList(Map<String, dynamic>.from(j['playlist'] as Map)),
      tracks,
      // Songs that were asked for join the playlist when their files arrive.
      waiting: items.where((i) => i['song'] == null).length,
    );
  }

  Future<PlaylistPage> _fresh(String id) async => _read(await _json('GET', '/playlists/$id'));

  /// Songs already in it are left where they are. When all of them are, it answers 409.
  Future<void> addToPlaylist(String id, List<String> ids) async {
    final here = {for (final t in (await _fresh(id)).tracks) t.id};
    final add = [for (final i in ids) if (!here.contains(i)) i];
    if (add.isEmpty) throw const ServerSaid(409, 'Already in this playlist');
    await _json('POST', '/playlists/$id/songs', body: {'songs': add});
  }

  /// The place [t] has in the playlist now. A song that was taken out and put back has a new one.
  static String? _place(PlaylistPage p, Track t) =>
      (p.tracks.where((e) => e.item == t.item).firstOrNull ?? p.tracks.where((e) => e.id == t.id).lastOrNull)?.item;

  Future<void> removeFromPlaylist(String id, Track t) async {
    final item = _place(await _fresh(id), t);
    if (item != null) await _json('DELETE', '/playlists/$id/items/$item');
  }

  Future<void> moveInPlaylist(String id, Track t, Track? before) async {
    final p = await _fresh(id);
    final item = _place(p, t);
    if (item == null) return;
    await _json('POST', '/playlists/$id/move',
        body: {'item': item, 'before': (before == null ? null : _place(p, before)) ?? '0'});
  }

  // --- Lyrics and plays ---------------------------------------------------

  /// The words as the server has them, in the form that is kept on the phone, and whether
  /// it may look online. [again] has it look once more. Empty when it no longer has the song.
  Future<({Map<String, dynamic> body, bool online})> lyrics(Track t, {bool again = false}) async {
    try {
      // Looking online can take the server twenty seconds.
      final j = _map(await _json('GET', '/songs/${t.id}/lyrics',
          query: again ? {'again': 1} : null, patience: const Duration(seconds: 30)));
      final timed = j['timed'] == true, online = j['online'] == true;
      final letters = readLrc(text(j['letters']), timed: timed);
      return (
        body: <String, dynamic>{
          ...readLrc(text(j['text']), timed: timed),
          if (letters.isNotEmpty) 'letters': letters,
          if (j['music'] == true) 'music': true,
          if (online) 'online': true,
          // A server that sends letters also keeps adverts out. Copies without this may hold them.
          if (j.containsKey('letters')) 'v': 2,
        },
        online: online,
      );
    } on ServerSaid catch (e) {
      if (e.status == 404) return (body: const <String, dynamic>{}, online: false);
      rethrow;
    }
  }

  /// [play] holds the song, when it began and how long it was heard, both in milliseconds.
  Future<void> logPlay(Map<String, dynamic> play) async {
    try {
      await _json('POST', '/plays', body: play);
    } on ServerSaid catch (e) {
      // The server keeps no plays for guests. Trying again would never help.
      if (e.status != 403) rethrow;
    }
  }

  // --- Asking for music ---------------------------------------------------

  Future<Look> look(String words) async =>
      Look.of(_map(await _json('POST', '/requests/look', body: {'text': words}, patience: const Duration(seconds: 90))), readSongs);

  Future<Wish> wish(Look l, {required String name, required bool playlist, String note = '', bool follow = false}) async =>
      Wish.of(_map(await _json('POST', '/requests', body: {
        'name': name,
        'source': l.source,
        'link': l.link,
        'playlist': playlist,
        'note': note,
        'picture': l.picture,
        'following': l.follow && follow,
        'songs': [for (final s in l.songs) if (!s.off) s.toJson()],
        'left': [for (final s in l.songs) if (s.off) s.toJson()],
      })));

  Future<List<Wish>> wishes({bool everyone = false}) async =>
      maps(await _json('GET', everyone ? '/requests' : '/requests/mine')).map(Wish.of).toList();

  Future<void> cancelWish(String id) => _json('DELETE', '/requests/$id');

  /// Deletes requests, all or none. Their songs and playlists stay. Gives whether it can be undone:
  /// an older server only lets somebody cancel a request that waits, for good.
  Future<bool> deleteWishes(List<String> ids) async {
    try {
      await _json('POST', '/requests/delete', body: {'ids': ids});
      return true;
    } on ServerSaid catch (e) {
      if (e.status != 405) rethrow;
      if (ids.length > 1) throw const ServerSaid(405, 'Your server needs an update before it can do this.');
      await cancelWish(ids.single);
      return false;
    }
  }

  Future<void> undeleteWishes(List<String> ids) => _json('POST', '/requests/undelete', body: {'ids': ids});

  /// How many requests wait for the owner. None on older servers and for everybody else.
  Future<int> waitingWishes() async {
    if (!await admin()) return 0;
    try {
      return whole(_map(await _json('GET', '/requests/waiting'))['waiting']);
    } on ServerSaid {
      return 0;
    }
  }
  Future<void> answerWish(String id, {required bool yes, String reason = ''}) =>
      _json('POST', '/requests/$id/${yes ? 'approve' : 'decline'}', body: {'reason': reason});

  Future<WishPage> wishPage(String id) async => WishPage.of(_map(await _json('GET', '/requests/$id')));

  /// [what] is approve, decline, reopen, pause, continue or stop, which only the owner can do,
  /// or archive, restore, again or follow.
  Future<void> wishDo(String id, String what, [Map<String, Object?> body = const {}]) =>
      _json('POST', '/requests/$id/$what', body: body);

  /// Looks for songs added to the playlist, and says how many there were.
  Future<int> checkWish(String id) async {
    final j = _map(await _json('POST', '/requests/$id/check', body: const <String, Object?>{}, patience: const Duration(seconds: 90)));
    return whole(j['here']) + whole(j['coming']) + whole(j['asked']);
  }

  /// Songs that came to the playlist of a request while it was not tracked: how many, and the first few.
  /// Nothing when the server is too old to say.
  Future<({int songs, List<String> names})?> addedTo(String id) async {
    try {
      final j = _map(await _json('GET', '/requests/$id/added', patience: const Duration(seconds: 90)));
      return (songs: whole(j['songs']), names: [for (final n in j['names'] as List? ?? const []) '$n']);
    } on ServerSaid catch (e) {
      if (e.status == 404 || e.status == 405) return null;
      rethrow;
    }
  }

  Future<void> reportPiece(String piece, bool wrong) => _json('POST', '/requests/songs/$piece/wrong', body: {'on': wrong});

  /// What became of requests since this was last asked.
  Future<List<WishNews>> wishNews() async =>
      maps(await _json('POST', '/requests/news', body: const <String, Object?>{})).map(WishNews.of).toList();

  /// What the server is downloading. Only for the owner.
  Future<Fetching> fetching() async => Fetching.of(_map(await _json('GET', '/downloads')));
  Future<void> pauseFetching(bool on) => _json('PUT', '/downloads', body: {'paused': on});

  /// Tries a song again, or gets the recording [video] for it.
  Future<void> fetchPiece(String piece, {String video = ''}) =>
      _json('POST', '/downloads/$piece', body: {if (video.isNotEmpty) 'video': video});
  Future<void> leavePiece(String piece) => _json('DELETE', '/downloads/$piece');

  /// Recordings that could be a song. Without [words] the server chooses what to search for.
  Future<({String words, List<Offer> offers})> offers(String piece, String words) async {
    final j = _map(await _json('GET', '/downloads/$piece/offers', query: {'q': words}, patience: const Duration(seconds: 60)));
    return (words: text(j['q']), offers: maps(j['offers']).map(Offer.of).toList());
  }

  Future<Listening> listening(String period) async =>
      Listening.of(_map(await _saved('stats_$period', '/stats', query: {'period': period, ..._zone})));

  /// What the server knows about one song, and where each value came from.
  Future<Map<String, dynamic>> songDetails(String id) async {
    try {
      return _map(await _saved('details_$id', '/songs/$id/details'));
    } on ServerSaid catch (e) {
      if (e.status == 404) throw const ServerSaid(404, 'Update your Grooly server to see song details');
      rethrow;
    }
  }

  // --- Correcting names, for the owner ------------------------------------

  Future<Editing> _editing(List<String> ids, {Map<String, Set<String>> have = const {}}) async {
    if (ids.isEmpty) throw const ServerSaid(404, 'These songs are not here any more');
    final Map<String, dynamic> d;
    try {
      d = _map(await _json('GET', '/songs/${ids.first}/details'));
    } on ServerSaid catch (e) {
      if (e.status == 404) throw const ServerSaid(404, 'This song is not here any more, or your Grooly server needs an update');
      rethrow;
    }
    final values = <String, String>{}, files = <String, String>{}, mixed = <String>{};
    if (d['fields'] case final Map<dynamic, dynamic> fields) {
      for (final MapEntry(:key, :value) in fields.entries) {
        if (value is! Map) continue;
        final differs = (have['$key']?.length ?? 1) > 1;
        if (differs) mixed.add('$key');
        values['$key'] = differs ? '' : text(value['value']);
        if (ids.length == 1) files['$key'] = text(value['file']);
      }
    }
    return Editing(ids, values, files: files, mixed: mixed);
  }

  Future<Editing> editSong(String id) => _editing([id]);

  Future<Editing> editAlbum(String id) async {
    final songs = maps(_map(await _json('GET', '/albums/$id'))['songs']);
    return _editing([for (final s in songs) text(s['id'])], have: {
      for (final k in const ['artist', 'album', 'year', 'genre', 'lang']) k: {for (final s in songs) text(s[k])},
    });
  }

  /// Changes the fields in [set]. The id takes the change back; it is "0" when nothing was different.
  Future<({String id, int songs})> edit(List<String> ids, Map<String, String> set, {bool numbers = false}) async {
    final j = _map(await _json('POST', '/details',
        body: {'ids': ids, 'set': set, 'numbers': numbers}, patience: const Duration(seconds: 60)));
    return (id: text(j['id']), songs: whole(j['songs']));
  }

  /// Gives the files that were left alone, because another program changed them since.
  Future<List<String>> undoEdit(String change) async {
    final left = _map(await _json('POST', '/changes/$change/undo', patience: const Duration(minutes: 5)))['left'];
    return left is List ? [for (final p in left) text(p)] : const [];
  }

  /// One song with all that the form needs. A server from before this says 404.
  Future<SongEdit> songEdit(String id) async => SongEdit.of(_map(await _json('GET', '/songs/$id/edit')));

  /// [what] comes from [toSend]. With [file] the music files are changed too.
  Future<({String change, List<FileResult> files, Track song})> saveSong(String id, String version,
      {Map<String, Object> what = const {}, Pic? cover, bool file = false}) async {
    final j = _map(await _json('POST', '/songs/$id/edit',
        body: {
          'version': version,
          ...what,
          'cover': {
            if (cover != null && cover.from.isNotEmpty) 'from': cover.from,
            if (cover != null && cover.picture.isNotEmpty) 'picture': cover.picture,
            if (cover != null && cover.ofFile) 'use': 'file',
          },
          'file': file,
        },
        patience: const Duration(minutes: 5)));
    return (change: text(_map(j['change'])['id']), files: maps(j['files']).map(FileResult.of).toList(), song: readSong(_map(j['song'])));
  }

  /// Tries again for files that could not be written.
  Future<List<FileResult>> saveFiles(String id, String change, List<String> paths) async =>
      maps(_map(await _json('POST', '/songs/$id/files', body: {'change': change, 'paths': paths}, patience: const Duration(minutes: 5)))['files'])
          .map(FileResult.of)
          .toList();

  /// Songs online that could be this one. [missed] says that a database did not answer.
  Future<({List<Hit> found, bool missed})> findSong(String id, String words) async {
    final j = _map(await _json('GET', '/songs/$id/find', query: {'q': words}, patience: const Duration(seconds: 90)));
    return (found: maps(j['found']).map(Hit.of).toList(), missed: j['missed'] == true);
  }

  Future<List<CoverHit>> findCovers(String album, String artist) async =>
      maps(await _json('GET', '/covers', query: {'album': album, 'artist': artist}, patience: const Duration(seconds: 90))).map(CoverHit.of).toList();

  /// Sends a picture that may become a cover. The server keeps it for a while.
  Future<String> sendPicture(Uint8List bytes) async =>
      text(_map(await _json('POST', '/pictures', body: bytes, patience: const Duration(minutes: 2)))['id']);

  /// Lets the server look for details or covers online.
  Future<void> allowOnline({bool covers = false}) => _json('PUT', '/server', body: {covers ? 'onlineCovers' : 'onlineDetails': true});

  /// Songs by their ids, as they are called now.
  Future<List<Track>> songsById(List<String> ids) async =>
      maps(await _json('POST', '/songs/these', body: {'ids': ids})).map(readSong).toList();

  // --- Addresses ----------------------------------------------------------

  /// Without [quality] this is the file itself. [keep] says it is a download, so listeners go first.
  Uri fileUri(Track t, {Quality? quality, bool keep = false}) => Uri.parse('${session!.base}$root/songs/${t.id}/audio')
      .replace(queryParameters: quality == null ? null : {'quality': quality.name, if (keep) 'for': 'keep'});

  /// How often the cover of each album was changed since the app started. It is part of the
  /// address, so that a new cover shows at once.
  final coverTurns = ValueNotifier<Map<String, int>>(const {});

  /// [size] is xsmall, small, medium or large.
  String? coverUrl(String image, String size) => image.isEmpty || session == null
      ? null
      : '${session!.base}$root/albums/$image/cover?size=${switch (size) { 'xsmall' || 'small' => 96, 'medium' => 320, _ => 800 }}'
          '${switch (coverTurns.value[image]) { null => '', final n => '&n=$n' }}';

  /// A cover that was found online but not chosen yet.
  String? foundCover(String id) => id.isEmpty || session == null ? null : '${session!.base}$root/covers/$id';

  /// The picture of a pasted link. The server fetches it, so the phone never asks those services itself.
  String? linkPicture(String picture) => picture.isEmpty || session == null
      ? null
      : '${session!.base}$root/requests/picture?u=${Uri.encodeQueryComponent(picture)}';

  /// The server shows pictures only to people who are signed in.
  Map<String, String> get pictureHeaders => session?.headers ?? const {};

  /// Where there is no picture of an artist, one of their albums stands in.
  String? artistUrl(String image, {bool large = false}) => session != null && image.startsWith('artists/')
      ? '${session!.base}$root/${image.replaceFirst('?', '/picture?size=${large ? 800 : 320}&')}'
      : coverUrl(image, large ? 'large' : 'medium');
}

/// How many recent albums the home page offers to go back to, and from how many it offers any.
const jumpBackMost = 6, jumpBackLeast = 2;

/// Whether a list the server makes comes from what somebody played. The others are
/// groups of the whole library, by language, genre or decade, and what is new.
bool fromPlays(String id) => RegExp('^$autoMark(mix\\d+|top|repeat|back|best|liked)\$').hasMatch(id);

/// The home page, top first: where to go back to, then what else there is to play.
/// Rows with nothing in them are left out.
List<HomeRow> homeRows({
  required List<Playlist> autos,
  required List<Album> recent,
  required List<Track> repeated,
  required List<Artist> artists,
  required List<Album> fresh,
}) {
  // What is already offered at the top is not offered again as new.
  final shown = {if (recent.length >= jumpBackLeast) for (final a in recent.take(jumpBackMost)) a.id};
  return [
    HomeRow('recently_played', 'Jump back in', recent),
    HomeRow('made_for_you', autos.any((p) => fromPlays(p.id)) ? 'Made for you' : 'Browse your library', autos),
    HomeRow('recently_added', 'New in your library', [for (final a in fresh) if (!shown.contains(a.id)) a]),
    HomeRow('often', 'You play these most', repeated.length >= 4 ? repeated : const <Track>[]),
    HomeRow('artists', 'Artists', artists),
  ]..removeWhere((r) => r.items.isEmpty);
}
