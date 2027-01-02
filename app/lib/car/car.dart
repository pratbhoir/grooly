import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:audio_service_platform_interface/audio_service_platform_interface.dart' show AudioServicePlatform, NotifyChildrenChangedRequest;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:rxdart/rxdart.dart' show BehaviorSubject, ValueStream;

import '../core/answers.dart';
import '../core/api.dart';
import '../core/app.dart';
import '../core/home.dart';
import '../core/models.dart';
import '../player/player.dart';
import 'art.dart';
import 'letters.dart';

const _phone = MethodChannel('app.grooly/phone');

/// Whether the phone is connected to a car. False when nobody can say.
Future<bool> inCar() async {
  try {
    return await _phone.invokeMethod<bool>('car') ?? false;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}

/// Songs to play, and where they came from.
typedef CarSongs = ({PlaySource source, List<Track> tracks});

/// What Android Auto shows and does. Android draws the screens; the app gives lists and plays.
///
/// A list goes by the same code as in [PlaySource], such as `album:12`. An entry that plays
/// something is `song|<song>|<list>`, `play|<list>` or `shuffle|<list>`.
class Car {
  Car(this._app);
  final App _app;
  late final pictures = CarPictures(_app);
  GroolyPlayer get _player => _app.player;

  static const _grid = AndroidContentStyle.gridItemHintValue, _rows = AndroidContentStyle.listItemHintValue;
  static const style = <String, dynamic>{
    AndroidContentStyle.supportedKey: true,
    AndroidContentStyle.browsableHintKey: _rows,
    AndroidContentStyle.playableHintKey: _rows,
    'android.media.browse.SEARCH_SUPPORTED': true,
  };
  static const _heading = 'android.media.browse.CONTENT_STYLE_GROUP_TITLE_HINT';
  static const _single = 'android.media.browse.CONTENT_STYLE_SINGLE_ITEM_HINT';

  static const offline = 'Offline: music on this phone';
  static const signIn = 'Sign in on your phone for the rest';
  static const _signInFirst = 'Sign in to Grooly on your phone when parked.';

  /// Android Auto gives up after ten seconds.
  static const _patience = Duration(seconds: 7);

  static String songId(Track t, String list) => 'song|${t.id}|$list';

  // --- Being there ------------------------------------------------------------

  final _ready = Completer<void>();
  DateTime? _last, _asked;

  /// Whether a car has asked for something lately, or plays.
  bool get near {
    final l = _last;
    return l != null && (_player.playing.value || DateTime.now().difference(l) < const Duration(minutes: 10));
  }

  void _touch() {
    final now = _last = DateTime.now();
    if (_app.session.value == null || _app.reachable.value) return;
    if (_asked != null && now.difference(_asked!) < const Duration(seconds: 10)) return;
    _asked = now;
    unawaited(_app.api.ping());
  }

  Future<void> open() async {
    const MethodChannel('app.grooly/car').setMethodCallHandler((c) async => c.method == 'art' ? pictures.plan('${c.arguments}') : null);
    _phone.setMethodCallHandler((_) => _hear());
    for (final l in <Listenable>[_app.session, _app.reachable, _app.library]) {
      l.addListener(() {
        _sorted.clear();
        _late.clear();
        _changed();
      });
    }
    _app.lists.addListener(() => _changed({'lists', 'home'}));
    _app.favorites.addListener(() => _changed({'lists', 'favourites'}));
    _app.downloads.addListener(_kept);
    _app.shelf.addListener(_kept);
    _player.now.addListener(_played);
    _before = _inventory;
    _ready.complete();
    // A car that started the app asked before anything could answer, and was given an empty list.
    AudioServicePlatform.instance
        .notifyChildrenChanged(const NotifyChildrenChangedRequest(parentMediaId: AudioService.browsableRootId))
        .ignore();
    // Guests have no favourites, and so no heart.
    if (_signedIn) _who().then((_) => _player.refresh(), onError: (Object _) {}).ignore();
    await _hear();
  }

  /// What somebody asked the phone itself to play.
  Future<void> _hear() async {
    try {
      final j = await _phone.invokeMapMethod<String, Object?>('asked');
      if (j != null) unawaited(say('${j['query'] ?? ''}', j));
    } on MissingPluginException {
      // No screen yet, or not on Android.
    }
  }

  // --- When lists change --------------------------------------------------------

  final _watched = <String, BehaviorSubject<Map<String, dynamic>>>{};
  ValueStream<Map<String, dynamic>> watch(String id) => _watched[id] ??= BehaviorSubject();

  Timer? _soon;
  final _stale = <String>{};
  var _all = false;

  /// Has the car read these lists again, or all of them. Changes close together count as one.
  void _changed([Set<String>? ids]) {
    if (ids == null) {
      _all = true;
    } else {
      _stale.addAll(ids);
    }
    _soon ??= Timer(const Duration(seconds: 1), () {
      _soon = null;
      for (final MapEntry(:key, :value) in _watched.entries.toList()) {
        if (_all || _stale.contains(key)) value.add(const {});
      }
      _all = false;
      _stale.clear();
    });
  }

  String _before = '';

  /// Changes with every song and list that comes or goes, but not with the progress of a download.
  String get _inventory {
    final d = _app.downloads.value;
    return '${d.done.length}|${d.groups.values.map((g) => '${g.id}${g.title}').join('|')}|${_app.shelf.value.songs.length}';
  }

  void _kept() {
    final now = _inventory;
    if (now == _before) return;
    _before = now;
    if (_online) {
      _changed({'down', for (final id in _watched.keys) if (id.startsWith('down:') || id == 'kept') id});
    } else {
      _sorted.clear();
      _changed();
    }
  }

  String _from = '';
  Timer? _count;

  /// "Recently played" follows, once the server has heard of the play.
  void _played() {
    final n = _player.now.value, from = '${n.source.code}|${n.source.first}';
    if (from == _from) return;
    _from = from;
    _count?.cancel();
    _count = Timer(const Duration(seconds: 45), () => _changed({'home'}));
  }

  // --- Entries --------------------------------------------------------------------

  bool get _signedIn => _app.session.value != null;
  bool get _online => _signedIn && _app.reachable.value;
  String get _without => _signedIn ? offline : signIn;

  MediaItem _entry(String id, String title, String sub, Uri? art, {bool plays = false, String under = '', int? only, int? inside}) => MediaItem(
        id: id,
        title: title,
        displayTitle: title,
        displaySubtitle: sub.isEmpty ? null : sub,
        artUri: art,
        playable: plays,
        extras: {
          if (under.isNotEmpty) _heading: under,
          _single: ?only,
          if (inside != null) ...{AndroidContentStyle.browsableHintKey: inside, AndroidContentStyle.playableHintKey: inside},
        },
      );

  /// One with a plain white picture, which Android Auto draws smaller. [grid] where tiles are around it.
  MediaItem _plain(String id, String title, String sub, String icon, {bool plays = false, String under = '', bool grid = false, int? inside}) =>
      _entry(id, title, sub, CarPictures.icon(icon),
          plays: plays,
          under: under,
          inside: inside,
          only: grid ? AndroidContentStyle.categoryGridItemHintValue : AndroidContentStyle.categoryListItemHintValue);

  /// Says why there is nothing. Choosing it says so once more.
  MediaItem _word(String title, String sub) => _plain('word|$title. $sub', title, sub, 'info', plays: true);

  MediaItem _album(Album a, {String under = '', String? list}) =>
      _entry(list ?? 'album:${a.id}', a.title, a.artistLine, pictures.album(a.id, a.image), under: under);
  MediaItem _artist(Artist a, {String under = ''}) =>
      _entry('artist:${a.id}', a.name, a.trackCount > 0 ? plural(a.trackCount, 'song') : 'Artist', pictures.artist(a), under: under);
  MediaItem _song(Track t, String list, {String under = ''}) =>
      _entry(songId(t, list), t.title, t.artistLine, pictures.song(t), plays: true, under: under);
  MediaItem _list(Playlist p, {String under = '', String? sub}) =>
      _entry('playlist:${p.id}', p.name, sub ?? (p.note.isNotEmpty ? p.note : plural(p.count, 'song')), pictures.list(p), under: under);

  /// A mix plays at once.
  MediaItem _mix(Playlist p, {String under = ''}) => _entry('play|playlist:${p.id}', p.name, p.note, pictures.list(p), plays: true, under: under);
  MediaItem _favourites(String sub, {String under = '', bool grid = false}) =>
      _plain('favourites', 'Favourites', sub, 'heart', under: under, grid: grid);

  MediaItem? _thing(Object o, String under) => switch (o) {
        Album() => _album(o, under: under),
        Artist() => _artist(o, under: under),
        Track() => _song(o, 'album:${o.albumId}', under: under),
        Playlist(id: favouritesList) => _favourites(o.note, under: under, grid: true),
        Playlist() when o.id.startsWith(autoMark) => _mix(o, under: under),
        Playlist() => _list(o, under: under),
        _ => null,
      };

  /// The songs of a list, with "Shuffle" on top. Of a very long list the first ones are shown;
  /// playing it takes all of them.
  List<MediaItem> _songs(String code, List<Track> tracks, {String under = ''}) => [
        if (tracks.length > 1)
          _plain('shuffle|$code', 'Shuffle',
              tracks.length > mostRows ? '${plural(tracks.length, 'song')}, the first $mostRows are listed' : plural(tracks.length, 'song'), 'shuffle',
              plays: true, under: under),
        for (final t in tracks.take(mostRows)) _song(t, code, under: under),
      ];

  // --- Lists ------------------------------------------------------------------------

  static const _tabs = ['home', 'lists', 'lib', 'down'];

  /// Answers that came too late for the car, kept for when it asks again.
  final _late = <String, List<MediaItem>>{};

  Future<List<MediaItem>> children(String id) async {
    if (id == AudioService.recentRootId) return const [];
    await _ready.future;
    if (id == AudioService.browsableRootId) {
      return [
        _entry('home', 'Home', '', CarPictures.icon('home'), inside: _grid),
        _entry('lists', 'Playlists', '', CarPictures.icon('lists'), inside: _rows),
        _entry('lib', 'Library', '', CarPictures.icon('library'), inside: _rows),
        _entry('down', 'Downloads', '', CarPictures.icon('downloads'), inside: _rows),
      ];
    }
    _touch();
    final List<MediaItem> found;
    if (_onPhone(id)) {
      found = _kepts(id);
    } else {
      found = await _asking(id, () => _ask(id)) ?? await _away(id);
    }
    if (found.isNotEmpty) return found;
    return [if (_tabs.contains(id) || !_online) _nothing else _word('Nothing here', 'Try another list.')];
  }

  MediaItem get _nothing => _signedIn
      ? _online
          ? _word('No music yet', 'Add songs to your server first.')
          : _word('Can\'t reach your server', 'No music is on this phone.')
      : _word('Sign in to Grooly', 'Do it on your phone when parked.');

  /// Null when the server does not answer in time. A late answer has the car ask again.
  Future<List<MediaItem>?> _asking(String id, Future<List<MediaItem>> Function() ask) async {
    if (!_online) return null;
    if (_late.remove(id) case final l?) return l;
    final answer = ask();
    try {
      final l = await answer.timeout(_patience);
      return _online ? l : null;
    } on TimeoutException {
      answer.then((l) {
        if (!_online) return;
        _late[id] = l;
        _changed({id});
      }).ignore();
      return null;
    } on Exception {
      return null;
    }
  }

  Future<List<MediaItem>> _ask(String id) async {
    switch (id) {
      case 'home':
        return _home();
      case 'lists':
        final [info as HomeInfo?, lists as List<Playlist>] = await Future.wait<Object?>([_who(), _app.api.playlists()]);
        final n = info?.favourites ?? 0;
        return [
          if (!_guest) _favourites(info == null ? '' : n == 0 ? 'No songs yet' : plural(n, 'song')),
          for (final p in lists.take(mostRows)) _list(p),
          if (lists.isEmpty) _word('No playlists yet', 'Make one on your phone.'),
        ];
      case 'lib':
        final info = await _who();
        if (info?.stage == Stage.empty) return const [];
        return [
          _any(info),
          _plain('fresh', 'New in your library', 'The latest albums', 'new', inside: _grid),
          _plain('albums', 'Albums', 'By letter', 'library'),
          _plain('artists', 'Artists', 'By name', 'artists'),
        ];
      case 'fresh':
        return [for (final a in (await _app.api.albums(0, limit: 50)).items) _album(a)];
    }
    if (_sortedList(id) case final kind?) return _part(id, await _byName(kind));
    final s = await _find(id);
    return s.tracks.isEmpty ? [_word('No songs here', 'Add some on your phone.')] : _songs(id, s.tracks);
  }

  MediaItem _any(HomeInfo? info, {bool grid = false}) {
    final n = info?.songs ?? 500;
    return _plain('shuffle|any', 'Shuffle all', n < 500 ? plural(n, 'song') : '500 songs, picked at random', 'shuffle', plays: true, grid: grid);
  }

  var _guest = false;
  Future<HomeInfo?> _who() async {
    final info = await _app.api.homeInfo();
    if (info != null) _guest = info.stage == Stage.guest;
    return info;
  }

  Future<List<MediaItem>> _home() async {
    final [info as HomeInfo?, rows as List<HomeRow>] = await Future.wait<Object?>([_who(), _app.api.home()]);
    if (info?.stage == Stage.empty) return const [];
    List<T> of<T>(String id) => [for (final r in rows) if (r.id == id) ...r.items.whereType<T>()];
    final recent = info?.recent ?? of<Album>('recently_played');
    final stage = info?.stage ?? (recent.isEmpty ? Stage.fresh : Stage.regular);
    final lists = listsFor(stage, of<Playlist>('made_for_you'));
    final there = <String>{};
    return [
      if (recent.isEmpty) _any(info, grid: true),
      for (final p in lists.take(8)) _mix(p, under: listsTitle(stage, lists)),
      for (final o in recent.take(12)) ?_thing(o, 'Recently played'),
      if (recent.isEmpty)
        for (final a in of<Album>('recently_added').take(16)) _album(a, under: 'New in your library'),
      // A mix that was played lately is among the mixes already.
    ].where((i) => there.add(i.id)).toList();
  }

  // --- Albums and artists by letter -----------------------------------------------------

  /// Whole lists by name, until the library changes.
  final _sorted = <String, Future<List<Object>>>{};

  static String? _sortedList(String id) {
    final kind = id.split('#').first;
    return kind == 'albums' || kind == 'artists' ? kind : null;
  }

  Future<List<Object>> _byName(String kind) => _sorted[kind] ??= _readAll(kind).onError<Object>((e, s) {
        _sorted.remove(kind);
        Error.throwWithStackTrace(e, s);
      });

  Future<List<Object>> _readAll(String kind) async {
    const page = 200; // the server gives no more at once
    final all = <Object>[];
    while (true) {
      final l = kind == 'albums'
          ? (await _app.api.albums(all.length, limit: page, sort: 'name')).items
          : (await _app.api.artists(all.length, limit: page)).items;
      all.addAll(l);
      if (l.length < page) return all;
    }
  }

  static String _name(Object o) => o is Album ? o.title : (o as Artist).name;
  MediaItem _named(Object o, {String under = ''}) => o is Album ? _album(o, under: under) : _artist(o as Artist, under: under);

  List<MediaItem> _part(String id, List<Object> all, {String under = ''}) {
    final kind = _sortedList(id)!, number = id.contains('#') ? int.tryParse(id.split('#').last) : null;
    if (number == null && all.length <= shortList) return [for (final o in all) _named(o, under: under)];
    final parts = lettersOf([for (final o in all) _name(o)], (n) => plural(n, kind == 'albums' ? 'album' : 'artist'));
    if (number == null) {
      return [
        for (final (i, p) in parts.indexed) _plain('$kind#$i', p.name, p.note, kind == 'albums' ? 'library' : 'artists', under: under),
      ];
    }
    if (number < 0 || number >= parts.length) return const [];
    return [for (final o in all.sublist(parts[number].from, parts[number].to)) _named(o, under: under)];
  }

  // --- On this phone ------------------------------------------------------------------------

  /// Every song that plays without the server, as long as the listener wants it kept.
  List<Track> get _here {
    final all = {for (final s in _app.downloads.value.done) s.track.id: s.track};
    for (final k in _app.shelf.value.songs.values) {
      all[k.track.id] ??= k.track;
    }
    return all.values.toList();
  }

  bool _has(Track t) => t.onPhone || _app.downloads.value.has(t.id) || _app.shelf.has(t.id);

  static int _inOrder(Track a, Track b) {
    final album = a.album.toLowerCase().compareTo(b.album.toLowerCase());
    if (album != 0) return album;
    return a.disc != b.disc ? a.disc.compareTo(b.disc) : a.number.compareTo(b.number);
  }

  List<Object> _hereByName(String kind) {
    final found = <String, Object>{};
    if (kind == 'albums') {
      for (final t in _here) {
        found[t.albumId] ??= Album(id: t.albumId, title: t.album, artists: t.artists, image: t.image);
      }
    } else {
      final songs = <String, int>{}, one = <String, (ArtistRef, String)>{};
      for (final t in _here) {
        for (final a in t.artists.where((a) => a.id.isNotEmpty)) {
          songs[a.id] = (songs[a.id] ?? 0) + 1;
          one[a.id] ??= (a, t.image);
        }
      }
      for (final MapEntry(:key, value: (a, image)) in one.entries) {
        found[key] = Artist(id: key, name: a.name, image: image, trackCount: songs[key]!);
      }
    }
    return found.values.toList()..sort((a, b) => _name(a).toLowerCase().compareTo(_name(b).toLowerCase()));
  }

  static bool _onPhone(String id) => id == 'down' || id.startsWith('down:') || id == 'kept' || id == 'saved' || id == 'singles';

  /// Songs downloaded one by one.
  List<Track> get _singles => [
        for (final s in _app.downloads.value.done)
          if (s.groups.every((g) => !_app.downloads.value.groups.containsKey(g))) s.track,
      ];

  /// The Downloads tab and the lists inside it.
  List<MediaItem> _kepts(String id) {
    if (id != 'down') return _songs(id, _local(id)?.tracks ?? const []);
    final d = _app.downloads.value, all = _here.length, kept = _app.shelf.value.songs.length, singles = _singles.length;
    if (all == 0) {
      return [if (_signedIn) _word('No downloads yet', 'Download music on your phone before you drive.') else _nothing];
    }
    Iterable<MediaItem> of(Set<String> kinds, String under) sync* {
      for (final g in d.groups.values.toList().reversed.where((g) => kinds.contains(g.kind))) {
        final n = g.ids.where(d.has).length;
        if (n == 0) continue;
        final sub = g.kind == 'album' ? g.subtitle : n < g.ids.length ? '$n of ${plural(g.ids.length, 'song')}' : plural(n, 'song');
        final first = d.songs[g.ids.firstWhere(d.has)]!.track;
        final covers = g.kind == 'playlist' ? g.image.split(' ').where((c) => c.isNotEmpty).toList() : const <String>[];
        yield _entry('down:${g.id}', g.title, sub,
            covers.isEmpty ? pictures.song(first) : pictures.list(Playlist(id: g.key, name: g.title, images: covers)),
            under: under);
      }
    }

    return [
      _plain('shuffle|saved', 'Shuffle downloads', '${plural(all, 'song')} on this phone', 'shuffle', plays: true),
      if (kept > 0) _plain('kept', 'Kept automatically', 'Most played, favourites and mixes', 'downloads'),
      if (singles > 0) _plain('singles', 'Single songs', plural(singles, 'song'), 'lists'),
      ...of(const {'playlist', 'favourites'}, 'Playlists'),
      ...of(const {'album'}, 'Albums'),
      ...of(const {'artist', 'folder', 'request'}, 'Artists and folders'),
    ].take(mostRows).toList();
  }

  /// The songs of a list that lives on the phone. Null for all others.
  CarSongs? _local(String code) {
    final d = _app.downloads.value;
    switch (code) {
      case 'saved':
        return (source: const PlaySource('saved', 'Downloads', 'Downloads'), tracks: _here..sort(_inOrder));
      case 'singles':
        return (source: const PlaySource('singles', 'Downloads', 'Single songs'), tracks: _singles);
      case 'kept':
        final there = <String>{};
        return (
          source: const PlaySource('kept', 'Downloads', 'Kept automatically'),
          tracks: [
            for (final l in _app.shelf.value.lists)
              for (final t in l.tracks)
                if (_app.shelf.has(t.id) && there.add(t.id)) t,
            for (final k in _app.shelf.value.songs.values)
              if (there.add(k.track.id)) k.track,
          ],
        );
    }
    if (!code.startsWith('down:')) return null;
    final g = d.groups[code.substring(5)];
    if (g == null) return (source: PlaySource.none, tracks: const []);
    return (source: PlaySource(g.id, g.kind, g.title), tracks: [for (final h in g.ids) if (d.has(h)) d.songs[h]!.track]);
  }

  /// A list with the server out of reach, or signed out: only what plays all the same.
  Future<List<MediaItem>> _away(String id) async {
    switch (id) {
      case 'home':
        final mixes = [
          for (final l in _app.shelf.value.lists)
            if (l.key.startsWith('mix') && l.tracks.any(_has)) l,
        ];
        final albums = <String, (Album, int)>{};
        for (final s in _app.downloads.value.done) {
          final t = s.track, old = albums[t.albumId];
          if (old == null || s.at > old.$2) albums[t.albumId] = (Album(id: t.albumId, title: t.album, artists: t.artists, image: t.image), s.at);
        }
        for (final t in _here) {
          albums[t.albumId] ??= (Album(id: t.albumId, title: t.album, artists: t.artists, image: t.image), 0);
        }
        final newest = albums.values.toList()..sort((a, b) => b.$2.compareTo(a.$2));
        return [
          for (final l in mixes)
            _entry('play|playlist:$autoMark${l.key}', l.name, plural(l.tracks.where(_has).length, 'song'),
                pictures.list(await _looks(l.key) ?? Playlist(id: '$autoMark${l.key}', name: l.name, color: 0, images: {for (final t in l.tracks.where(_has)) t.albumId}.take(4).toList())),
                plays: true, under: _without),
          for (final (a, _) in newest.take(24)) _album(a, under: _without),
        ];
      case 'lists':
        return _listsAway();
      case 'lib':
        final albums = _hereByName('albums'), artists = _hereByName('artists');
        if (albums.length + artists.length <= shortList * 2) {
          return [for (final a in albums) _named(a, under: _without), for (final a in artists) _named(a, under: 'Artists')];
        }
        return [
          _plain('albums', 'Albums', plural(albums.length, 'album'), 'library', under: _without),
          _plain('artists', 'Artists', plural(artists.length, 'artist'), 'artists', under: _without),
        ];
      case 'fresh':
        return [for (final a in _hereByName('albums').take(mostRows)) _named(a, under: _without)];
    }
    if (_sortedList(id) case final kind?) return _part(id, _hereByName(kind), under: _without);
    return _songs(id, (await _findAway(id)).tracks, under: _without);
  }

  /// A mix as the server described it last, for the same picture as before.
  Future<Playlist?> _looks(String key) async {
    try {
      final rows = await Api.copies(_app.api.home);
      return rows.expand((r) => r.items).whereType<Playlist>().where((p) => p.id == '$autoMark$key').firstOrNull;
    } on Exception {
      return null;
    }
  }

  Future<List<MediaItem>> _listsAway() async {
    String some(int n, int all) => n < all ? '$n of ${plural(all, 'song')}' : plural(all, 'song');
    final out = <MediaItem>[];
    final liked = await _copy('favourites'), likedHere = liked.where(_has).length;
    if (likedHere > 0) out.add(_favourites(some(likedHere, liked.length), under: _without));
    var lists = const <Playlist>[];
    try {
      lists = await Api.copies(_app.api.playlists);
    } on Exception {
      // Never seen on this phone. The downloaded ones follow.
    }
    final seen = <String>{};
    for (final p in lists.take(mostRows)) {
      final all = await _copy('playlist:${p.id}'), n = all.where(_has).length;
      if (n > 0 && seen.add('playlist:${p.id}')) out.add(_list(p, under: _without, sub: some(n, all.length)));
    }
    for (final g in _app.downloads.value.groups.values.where((g) => g.kind == 'playlist' && !seen.contains(g.id))) {
      final n = g.ids.where(_app.downloads.value.has).length;
      if (n == 0) continue;
      final covers = g.image.split(' ').where((c) => c.isNotEmpty).toList();
      out.add(_list(Playlist(id: g.key, name: g.title, count: n, images: covers), under: _without, sub: some(n, g.ids.length)));
    }
    return out.isNotEmpty || _here.isEmpty ? out : [_word('No playlists on this phone', 'Other music is under Downloads.')];
  }

  /// The songs of a list as last seen, or nothing.
  Future<List<Track>> _copy(String code) async {
    try {
      return (await Api.copies(() => _find(code))).tracks;
    } on Exception {
      return const [];
    }
  }

  // --- The songs of a list ------------------------------------------------------------------

  Future<CarSongs> _find(String code) async {
    final at = code.indexOf(':'), kind = at < 0 ? code : code.substring(0, at), id = at < 0 ? '' : code.substring(at + 1);
    switch (kind) {
      case 'any':
        return (source: const PlaySource('', 'library', 'All songs'), tracks: await _app.api.anySongs());
      case 'favourites':
        return (source: const PlaySource('favourites', 'favourites', 'Favourites'), tracks: await _app.api.favorites());
      case 'album':
        final a = await _app.api.album(id);
        return (source: PlaySource(code, 'album', a.album.title), tracks: a.tracks);
      case 'playlist':
        final p = await _app.api.playlist(id);
        return (source: PlaySource(code, 'playlist', p.info.name), tracks: p.tracks);
      case 'artist':
        return _by(code, id, await _app.api.artistTracks(id));
    }
    return (source: PlaySource.none, tracks: const <Track>[]);
  }

  static CarSongs _by(String code, String id, List<Track> tracks) {
    final name = tracks.expand((t) => t.artists).where((a) => a.id == id).firstOrNull?.name ?? 'Artist';
    return (source: PlaySource(code, 'artist', name), tracks: tracks);
  }

  /// The same without the server: the songs of the list that are on the phone.
  Future<CarSongs> _findAway(String code) async {
    final at = code.indexOf(':'), id = at < 0 ? '' : code.substring(at + 1);
    if (code == 'any') return (source: const PlaySource('', 'Downloads', 'Downloads'), tracks: _here);
    CarSongs? known;
    try {
      known = await Api.copies(() => _find(code));
    } on Exception {
      // Never opened on this phone. What is on the phone may still belong to it.
    }
    final there = known?.tracks.where(_has).toList() ?? const <Track>[];
    if (there.isNotEmpty) return (source: known!.source, tracks: there);
    if (code.startsWith('album:')) {
      final t = _here.where((t) => t.albumId == id).toList()..sort(_inOrder);
      return (source: PlaySource(code, 'album', t.firstOrNull?.album ?? ''), tracks: t);
    }
    if (code.startsWith('artist:')) return _by(code, id, _here.where((t) => t.artists.any((a) => a.id == id)).toList()..sort(_inOrder));
    if (code.startsWith('playlist:$autoMark')) {
      final l = _app.shelf.value.lists.where((l) => '$autoMark${l.key}' == id).firstOrNull;
      if (l != null) return (source: PlaySource(code, 'playlist', l.name), tracks: l.tracks.where(_has).toList());
    }
    return _local('down:$code') ?? (source: PlaySource.none, tracks: const <Track>[]);
  }

  Future<CarSongs> _get(String code) async {
    if (_local(code) case final l?) return l;
    if (_online) {
      try {
        final s = await _find(code).timeout(_patience);
        if (_online && s.tracks.isNotEmpty) return s;
      } on Exception {
        // What is on the phone may do.
      }
    }
    return _findAway(code);
  }

  // --- Playing ----------------------------------------------------------------------------------

  var _turn = 0;

  /// Plays what [find] gives, here and not on a speaker. Of several wishes the last one counts.
  Future<void> _start(Future<({CarSongs songs, int at, bool shuffle})?> Function() find, String Function() nothing) async {
    await _ready.future;
    _touch();
    final turn = ++_turn;
    _player.finding(true);
    try {
      final l = await find();
      if (turn != _turn) return;
      if (l == null || l.songs.tracks.isEmpty) {
        _player.tell(nothing());
      } else {
        await _player.stopCasting(quiet: true);
        if (turn != _turn) return;
        await _player.playAll(l.songs.tracks, l.songs.source, start: l.at, shuffle: l.shuffle);
      }
    } on Exception catch (e) {
      _app.journal.add('The car could not play: $e');
      if (turn == _turn) _player.tell(nothing());
    } finally {
      if (turn == _turn) _player.finding(false);
    }
  }

  String _sorry() => !_signedIn
      ? _signInFirst
      : _online
          ? 'There is nothing to play here.'
          : 'Can\'t reach your server. Downloads still play.';

  Future<void> play(String id) async {
    final parts = id.split('|'), what = parts.length > 1 ? parts.first : 'play';
    if (what == 'word') {
      _player.tell(parts.skip(1).join('|'));
      return;
    }
    final song = what == 'song' ? parts[1] : '';
    final code = parts.skip(song.isNotEmpty ? 2 : parts.length > 1 ? 1 : 0).join('|');
    await _start(() async {
      final songs = await _get(code);
      final at = song.isEmpty ? 0 : songs.tracks.indexWhere((t) => t.id == song);
      if (at >= 0) return (songs: songs, at: at, shuffle: what == 'shuffle');
      // No longer in that list. Better the song alone than another one.
      final t = _here.where((t) => t.id == song).firstOrNull ?? (_online ? (await _app.api.songsById([song])).firstOrNull : null);
      return t == null ? null : (songs: (source: PlaySource('', '', t.title), tracks: [t]), at: 0, shuffle: false);
    }, _sorry);
  }

  // --- Buttons ------------------------------------------------------------------------------------

  /// Whether the song is a favourite. Null where there are none: music of the phone, and guests.
  bool? likes(Track t) => t.onPhone || _guest || !_signedIn ? null : _app.isFavorite(t);

  Future<void> like() async {
    final t = _player.now.value.track;
    if (t == null || likes(t) == null) return;
    try {
      await _app.setFavorite('track', t.id, !_app.isFavorite(t));
    } on Exception catch (e) {
      _player.tell(e is ServerSaid ? e.message : 'Can\'t reach your server. Try again later.');
    }
  }

  // --- Search and voice -----------------------------------------------------------------------------

  /// Small letters and no signs, so that what was heard fits what is written.
  static String plain(String s) => s.toLowerCase().replaceAll(RegExp(r"['’]"), '').replaceAll(RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true), ' ').trim();

  Future<({List<Track> songs, List<Album> albums, List<Artist> artists, List<Playlist> lists, Object? top})> _look(String query) async {
    final want = plain(query);
    if (_online) {
      try {
        final [r as TopResults, lists as List<Playlist>] = await Future.wait<Object>([_app.api.search(query), _allLists()]).timeout(_patience);
        if (_online) return (songs: r.tracks, albums: r.albums, artists: r.artists, lists: _fitting(lists, want), top: r.top);
      } on Exception {
        // Looks through the music on the phone.
      }
    }
    final words = want.split(' ');
    bool hit(String s) => want.isNotEmpty && words.every(plain(s).contains);
    final albums = _hereByName('albums').cast<Album>().where((a) => hit('${a.title} ${a.artistLine}')).take(8).toList();
    final artists = _hereByName('artists').cast<Artist>().where((a) => hit(a.name)).take(8).toList();
    final songs = _here.where((t) => hit('${t.title} ${t.artistLine}')).toList()
      ..sort((a, b) => (plain(a.title) == want ? 0 : 1) - (plain(b.title) == want ? 0 : 1));
    final lists = <Playlist>[];
    try {
      for (final p in _fitting(await Api.copies(_allLists), want)) {
        if ((await _findAway('playlist:${p.id}')).tracks.isNotEmpty) lists.add(p);
      }
    } on Exception {
      // No list was ever seen here.
    }
    final top = artists.where((a) => plain(a.name) == want).firstOrNull ??
        albums.where((a) => plain(a.title) == want).firstOrNull ??
        songs.firstOrNull ?? artists.firstOrNull ?? albums.firstOrNull;
    return (songs: songs.take(8).toList(), albums: albums, artists: artists, lists: lists, top: top);
  }

  /// The listener's playlists, then the mixes.
  Future<List<Playlist>> _allLists() async {
    final [mine, rows] = await Future.wait<List<Object>>([_app.api.playlists(), _app.api.home()]);
    return [
      ...mine.cast<Playlist>(),
      for (final r in rows.cast<HomeRow>()) if (r.id == 'made_for_you') ...r.items.whereType<Playlist>(),
    ];
  }

  /// Those whose name has [want] in it, the best fit first.
  static List<Playlist> _fitting(List<Playlist> all, String want) {
    if (want.isEmpty) return const [];
    final hits = [for (final p in all) if (' ${plain(p.name)} '.contains(' $want ')) p];
    return [...hits.where((p) => plain(p.name) == want), ...hits.where((p) => plain(p.name) != want)];
  }

  static final _liked = RegExp(r'^(my )?(favou?rites?|liked)( songs| music| tracks)?$');

  Future<List<MediaItem>> search(String query) async {
    await _ready.future;
    _touch();
    if (plain(query).isEmpty) return const [];
    final r = await _look(query);
    return [
      for (final t in r.songs) _song(t, 'album:${t.albumId}', under: 'Songs'),
      for (final a in r.albums) _album(a, under: 'Albums'),
      for (final a in r.artists) _artist(a, under: 'Artists'),
      for (final p in r.lists.take(8)) p.id.startsWith(autoMark) ? _mix(p, under: 'Playlists') : _list(p, under: 'Playlists'),
    ];
  }

  /// "Play ... on Grooly". Android fills in [about] when it understood more than the words.
  Future<void> say(String query, Map<String, Object?> about) async {
    await _ready.future;
    String said(String key) => '${about['android.intent.extra.$key'] ?? ''}'.trim();
    var want = query.trim();
    if (want.isEmpty) want = [said('title'), said('album'), said('playlist'), said('artist')].where((s) => s.isNotEmpty).firstOrNull ?? '';
    want = want.replaceFirst(RegExp(r'\s+(on|in|with|from) grooly$', caseSensitive: false), '').trim();
    final words = plain(want);
    if (words.isEmpty || const ['music', 'some music', 'my music', 'something', 'grooly'].contains(words)) {
      // "Play music" goes on where it stopped.
      if (_player.now.value.queue.isEmpty) return play('shuffle|any');
      await _player.stopCasting(quiet: true);
      return _player.play();
    }
    await _start(() async {
      final code = _liked.hasMatch(words) ? 'favourites' : await _heard(want, said);
      if (code == null) return null;
      final parts = code.split('|'), song = parts.length > 1 ? parts.first : '';
      final songs = await _get(parts.last);
      final at = songs.tracks.indexWhere((t) => t.id == song);
      return (songs: songs, at: at < 0 ? 0 : at, shuffle: false);
    }, () => _signedIn && _online ? 'Nothing found for "$want".' : _signedIn ? 'Nothing on this phone for "$want".' : _signInFirst);
  }

  /// The list for the words, or a song and its album as `<song>|album:<album>`.
  Future<String?> _heard(String want, String Function(String) said) async {
    final focus = said('focus').split('/').last, by = plain(said('artist'));
    String song(Track t) => '${t.id}|album:${t.albumId}';
    final bare = plain(want).replaceFirst(RegExp(r'^(my |the )?(playlist|mix called|album|artist|song) '), '').replaceFirst(RegExp(r' (playlist|album)$'), '');
    var r = await _look(want);
    bool exact(String name) => plain(name) == plain(want) || plain(name) == bare;

    // Android named a song, an album or an artist.
    if (focus == 'audio' || focus == 'album') {
      final name = said(focus == 'audio' ? 'title' : 'album');
      if (name.isNotEmpty) {
        final f = await _look(name);
        bool theirs(String line) => by.isEmpty || plain(line).contains(by);
        if (focus == 'album') {
          final a = f.albums.where((a) => theirs(a.artistLine)).firstOrNull;
          if (a != null) return 'album:${a.id}';
        } else {
          final t = f.songs.where((t) => theirs(t.artistLine)).firstOrNull;
          if (t != null) return song(t);
        }
      }
    }
    if (focus == 'artist' && by.isNotEmpty) {
      final a = (await _look(said('artist'))).artists.firstOrNull;
      if (a != null) return 'artist:${a.id}';
    }

    if (bare != plain(want) && r.top == null && r.lists.isEmpty) r = await _look(bare);
    for (final p in r.lists) {
      if (exact(p.name) || focus == 'playlist') return 'playlist:${p.id}';
    }
    for (final a in r.artists) {
      if (exact(a.name)) return 'artist:${a.id}';
    }
    for (final a in r.albums) {
      if (exact(a.title)) return 'album:${a.id}';
    }
    for (final t in r.songs) {
      if (exact(t.title)) return song(t);
    }
    // "Low Tide by Mara Voss"
    final cut = want.toLowerCase().lastIndexOf(' by ');
    if (cut > 0) {
      final f = await _look(want.substring(0, cut)), who = plain(want.substring(cut + 4)), name = plain(want.substring(0, cut));
      final albums = f.albums.where((a) => plain(a.artistLine).contains(who)), songs = f.songs.where((t) => plain(t.artistLine).contains(who));
      for (final a in albums) {
        if (plain(a.title) == name) return 'album:${a.id}';
      }
      if (songs.firstOrNull case final t?) return song(t);
      if (albums.firstOrNull case final a?) return 'album:${a.id}';
    }
    return switch (r.top) {
      final Track t => song(t),
      final Album a => 'album:${a.id}',
      final Artist a => 'artist:${a.id}',
      _ => r.lists.isEmpty ? null : 'playlist:${r.lists.first.id}',
    };
  }
}
