import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import '../car/car.dart';
import '../cast/cast.dart';
import '../downloads/downloads.dart';
import '../downloads/shelf.dart';
import '../player/history.dart';
import '../player/levels.dart';
import '../player/ahead.dart';
import '../player/player.dart';
import '../player/plays.dart';
import '../widgets/cover.dart' show forgetCover;
import 'api.dart';
import 'disk.dart';
import 'earlier.dart';
import 'home.dart';
import 'journal.dart';
import 'kept_lyrics.dart';
import 'models.dart';
import 'phone.dart';
import 'quality.dart';
import 'requests.dart';
import 'scan.dart';
import 'session.dart';
import 'settings.dart';
import 'share.dart';
import 'song_edit.dart';
import 'turns.dart';

/// Everything that outlives a screen. Built once, before the first frame.
class App with WidgetsBindingObserver {
  App._(this.disk, this.settings, this.journal);

  final Disk disk;
  final SettingsStore settings;
  final Journal journal;
  final session = ValueNotifier<Session?>(null);
  final reachable = ValueNotifier(true);
  final favorites = ValueNotifier<Map<String, bool>>(const {});
  late final Api api;
  late final Downloads downloads;
  late final phone = PhoneMusic(disk);
  late final history = History(disk);
  late final scan = LibraryScan(api, onDone: () => library.value++);

  /// Links from other apps.
  final shared = Shared();

  /// Goes up after a scan, so pages read the library again.
  final library = ValueNotifier(0);
  late final PlayCounter plays;
  final network = Network();
  late final ahead = Ahead(disk, api, downloads, settings, network, reachable, journal);
  late final shelf = Shelf(disk, api, downloads, settings, network, reachable, journal);
  late final levels = Levels(disk, api);
  late final GroolyPlayer player;
  late final car = Car(this);

  static const _vault = FlutterSecureStorage();
  Timer? _knock;

  /// [stage] is told what is being opened, so a start that gets stuck can say where.
  static Future<App> open(void Function(String) stage) async {
    stage('app storage');
    final disk = Disk(Directory((await getApplicationSupportDirectory()).path));
    await bringOver(disk);
    final app = App._(disk, await SettingsStore.open(disk), Journal(disk));
    await app._start(stage);
    return app;
  }

  Future<void> _start(void Function(String) stage) async {
    stage('sign-in');
    api = Api(disk: disk, onSession: _sessionChanged, onReachable: _reached);
    String? stored;
    try {
      stored = await _vault.read(key: 'session');
    } on Exception {
      // The phone's key store can lose its keys, for example after a restore. Sign in again.
    }
    api.session = session.value = Session.decode(stored);
    if (session.value case final s?) disk.write('server.json', {'base': s.base, 'server': s.server}).ignore();
    stage('saved plays');
    await journal.open();
    await history.open();
    plays = PlayCounter(disk, api, onHeard: (t, at) {
      if (settings.value.history) history.add(t, at);
    });
    await plays.open();
    stage('downloads');
    downloads = Downloads(disk, api, settings);
    await downloads.open();
    await phone.open();
    await levels.open();
    await network.open();
    stage('the songs of the queue');
    downloads.otherCover = (id) => shelf.coverFor(id) ?? ahead.coverFor(id);
    ahead.elsewhere = shelf.has;
    await ahead.open();
    await shelf.open();
    stage('the player');
    player = await AudioService.init(
      builder: () => GroolyPlayer(disk, api, downloads, phone, plays, journal, settings, network, levels, ahead, shelf)..car = car,
      config: const AudioServiceConfig(
        androidBrowsableRootExtras: Car.style,
        androidNotificationChannelId: 'app.grooly.playback',
        androidNotificationChannelName: 'Playback',
        androidNotificationIcon: 'drawable/ic_stat_music',
        androidNotificationOngoing: true,
        androidStopForegroundOnPause: true,
        artDownscaleWidth: 512,
        artDownscaleHeight: 512,
      ),
    );
    stage('the last queue');
    await player.open();
    WidgetsBinding.instance.addObserver(this);
    await car.open();
    await shared.open();
    if (session.value != null) unawaited(_wake());
  }

  Future<void> _wake() async {
    try {
      if (await api.ping()) await plays.send();
    } on Exception {
      // Offline. The knock timer takes over.
    }
  }

  void _sessionChanged(Session? s) {
    session.value = s;
    if (s != null) disk.write('server.json', {'base': s.base, 'server': s.server}).ignore();
    unawaited(s == null ? _vault.delete(key: 'session') : _vault.write(key: 'session', value: s.encode()));
    if (s != null) unawaited(player.signInChanged());
  }

  void _reached(bool yes) {
    if (reachable.value != yes) {
      reachable.value = yes;
      journal.add(yes ? 'Server reached' : 'Server out of reach');
      if (yes) unawaited(plays.send());
    }
    _knock?.cancel();
    // While the server is away, look for it now and then, but only with the app open or in a car.
    if (!yes) _knock = Timer(const Duration(seconds: 20), () => unawaited(api.ping()));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      if (!car.near) _knock?.cancel();
      shelf.shown(false);
      journal.add('App in the background or screen off');
    } else if (state == AppLifecycleState.resumed) {
      shelf.shown(true);
      journal.add('App opened');
      unawaited(phone.refresh());
      if (session.value != null) unawaited(_wake());
    }
  }

  Future<void> signIn(Session s) async {
    final before = session.value;
    // Names of songs and paths belong to one library, so another server starts clean.
    final last = before ?? await _last();
    if (last != null && !last.sameServer(s)) await _clear();
    api.session = s;
    _sessionChanged(s);
  }

  /// The server the music on this phone came from, also after the sign-in has ended.
  Future<Session?> _last() async {
    final j = await disk.read('server.json');
    return j is Map
        ? Session(base: j['grooly'] == false ? '' : '${j['base']}', token: '', user: '', server: '${j['server'] ?? ''}')
        : null;
  }

  Future<void> signOut() async {
    await api.leave();
    await _clear();
    api.session = null;
    _sessionChanged(null);
  }

  Future<void> _clear() async {
    scan.forget();
    await player.forget();
    await ahead.clear();
    await shelf.clear();
    await downloads.removeAll();
    await plays.forget();
    history.set(const []);
    await levels.forget();
    favorites.value = const {};
    await disk.deleteDir('cache');
  }

  /// Songs whose words the listener asked to be looked for once more.
  final _again = <String>{};
  void askLyricsAgain(String id) => _again.add(id);
  bool takeLyricsAgain(String id) => _again.remove(id);

  /// Gives the copy on the phone at once, then asks the server and gives its answer if that
  /// differs. With [again] the server looks online once more, and only its answer is given.
  Stream<LyricsFind> findLyrics(Track t, {bool again = false}) async* {
    if (t.onPhone) {
      final twin = await _twin(t);
      if (twin == null) {
        yield const LyricsFind(null, stranger: true);
      } else {
        yield* findLyrics(twin, again: again);
      }
      return;
    }
    final before = await downloads.keptWords(t.id);
    LyricsFind found(Map<String, dynamic> body, {bool? online}) =>
        LyricsFind(Lyrics.of(body), music: body['music'] == true, online: online ?? body['online'] == true);
    final has = Lyrics.of(before) != null || before['music'] == true;
    if (has && (!again || !reachable.value)) {
      yield found(before);
      if (!reachable.value) return;
    }
    final ({Map<String, dynamic> body, bool online}) got;
    try {
      got = await api.lyrics(t, again: again);
    } on Exception {
      if (!has) rethrow;
      if (again) yield found(before);
      return;
    }
    final body = keptLyrics(got.body, before);
    final changed = jsonEncode(body) != jsonEncode(before);
    await downloads.rememberWords(t.id, body, changed: changed, save: settings.value.saveLyrics);
    if (!has || again || changed) yield found(body, online: got.online);
  }

  /// The server's copy of a song on the phone. Remembered, so its lyrics open offline too.
  Future<Track?> _twin(Track t) async {
    final kept = 'cache/twin_${t.id}.json';
    final j = await disk.read(kept);
    if (j is Map) return Track.of(Map<String, dynamic>.from(j));
    var twin = twinOf(t, downloads.value.done.map((s) => s.track));
    if (twin == null) {
      final name = t.title.replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), '').trim();
      final found = await api.searchType('${name.isEmpty ? t.title : name} ${t.artists.firstOrNull?.name ?? ''}'.trim(), 'tracks');
      twin = twinOf(t, found.whereType<Track>());
    }
    if (twin != null) disk.write(kept, twin.toJson()).ignore();
    return twin;
  }

  /// Songs from [path] and the folders inside it that can play right now.
  Future<List<Track>> folderTracks(String path) async {
    if (reachable.value) {
      try {
        final all = await api.folderTracks(path);
        if (reachable.value) return all;
      } on Unreachable {
        // The songs on the phone still play.
      }
    }
    return downloads.savedIn(path);
  }

  /// Whether [t] plays without the server.
  bool here(Track t) => t.onPhone || downloads.value.has(t.id) || shelf.has(t.id) || ahead.has(t.id);

  /// Goes up whenever a playlist changes, so every page showing one reads it again.
  final lists = ValueNotifier(0);

  /// Requests for music that wait for the owner.
  final waiting = ValueNotifier(0);

  Future<void> changeLists(Future<void> Function(Api) change) async {
    await change(api);
    lists.value++;
  }

  /// Songs added to a downloaded playlist belong on the phone too.
  Future<void> savePlaylistAgain(String id) async {
    final g = downloads.value.groups['playlist:$id'];
    if (g == null) return;
    final p = await api.playlist(id);
    await downloads.addGroup(g.id, p.info.name, g.subtitle, p.info.images.join(' '), p.tracks);
  }

  bool isFavorite(Track t) => favorites.value[t.id] ?? t.favorite;

  /// Songs are called something else now. The queue, the downloads and the history learn the new
  /// names, and every page reads its songs again. Gives the songs as they are now.
  Future<List<Track>> namesChanged(List<String> ids) async {
    try {
      final now = await api.songsById(ids);
      final names = {for (final t in now) t.id: t};
      await player.learn(names);
      history.learn(names);
      shelf.learn(names);
      final albums = <String, Album>{};
      for (final id in downloads.albumsOf(names)) {
        albums[id] = (await api.album(id)).album;
      }
      downloads.learn(names, albums);
      return now;
    } on Exception {
      return const []; // The change itself is saved; the pages ask the server again.
    } finally {
      library.value++;
      lists.value++;
    }
  }

  /// What came of the last save of one song, for the page with its details.
  final told = ValueNotifier<SaveNote?>(null);

  /// These albums may have another cover now. Old copies go, on the phone too.
  Future<void> coversChanged(Set<String> albums) async {
    final ids = albums.where((id) => id.isNotEmpty).toSet();
    for (final id in ids) {
      for (final size in const ['small', 'medium', 'large']) {
        if (api.coverUrl(id, size) case final url?) {
          // The plain address is asked for again after the app has been closed.
          await forgetCover(url.split('&n=').first);
        }
      }
    }
    api.coverTurns.value = {...api.coverTurns.value, for (final id in ids) id: (api.coverTurns.value[id] ?? 0) + 1};
    for (final id in ids) {
      ahead.forgetCover(id);
      shelf.forgetCover(id);
      await downloads.freshCover(id);
    }
  }

  /// Takes a change to one song back. Gives the files that were left alone.
  Future<({List<String> left, List<Track> now})> undoSong(String change, String id, Set<String> albums) async {
    final left = await api.undoEdit(change);
    told.value = null;
    try {
      await coversChanged({...albums, for (final t in await api.songsById([id])) t.albumId});
    } on Exception {
      // It is undone all the same. The pages ask the server again.
    }
    return (left: left, now: await namesChanged([id]));
  }

  /// Changes several favourite artists at once.
  Future<void> likeArtists(List<String> on, List<String> off) async {
    await api.likeArtists(on, off);
    favorites.value = {...favorites.value, for (final id in on) id: true, for (final id in off) id: false};
    library.value++;
  }

  final _turns = Turns();

  /// Since when each song that was taken out had been a favourite.
  final _was = <String, int>{};

  /// [back] is for Undo: the song returns to its old place in the list.
  Future<void> setFavorite(String type, String id, bool on, {bool back = false}) => _turns.set('$type/$id', on, () async {
        final was = await api.setFavorite(type, id, on, was: back ? _was[id] : null);
        if (!on && was != null) _was[id] = was;
      }, (v) {
        favorites.value = {...favorites.value, id: v};
        if (type == 'track') player.setFavorite(id, v);
      });
}

final appProvider = Provider<App>((_) => throw UnimplementedError('Set in main()'));

Provider<T> _watch<T>(ValueListenable<T> Function(App) pick) => Provider((ref) {
      final l = pick(ref.watch(appProvider));
      void changed() => ref.invalidateSelf();
      l.addListener(changed);
      ref.onDispose(() => l.removeListener(changed));
      return l.value;
    });

final sessionProvider = _watch((a) => a.session);
final reachableProvider = _watch((a) => a.reachable);
final serverVersionProvider = _watch((a) => a.api.serverVersion);
final settingsProvider = _watch<Settings>((a) => a.settings);
final downloadsProvider = _watch<SavedState>((a) => a.downloads);
final aheadProvider = _watch((a) => a.ahead);
final shelfProvider = _watch<ShelfState>((a) => a.shelf);
final nowProvider = _watch((a) => a.player.now);
final problemProvider = _watch((a) => a.player.problem);
final favoritesProvider = _watch((a) => a.favorites);
final listsProvider = _watch((a) => a.lists);
final waitingProvider = _watch((a) => a.waiting);
final libraryProvider = _watch((a) => a.library);
final toldProvider = _watch<SaveNote?>((a) => a.told);
final coverTurnsProvider = _watch<Map<String, int>>((a) => a.api.coverTurns);
final scanProvider = _watch<ScanState?>((a) => a.scan);

/// Whether this account may scan. Unknown while the server is away.
final adminProvider = FutureProvider<bool>((ref) {
  ref.watch(sessionProvider.select((s) => (s?.base, s?.user)));
  if (!ref.watch(reachableProvider)) throw const Unreachable();
  return ref.watch(appProvider).api.admin();
});

/// Whether to offer changes to what songs are called.
final mayEditProvider = Provider<bool>((ref) => ref.watch(reachableProvider) && (ref.watch(adminProvider).value ?? false));

/// Requests for music: the listener's own, and for the owner those that wait for an answer.
final wishesProvider = FutureProvider.autoDispose<({List<Wish> mine, List<Wish> asked, List<Wish> all, bool owner})>((ref) async {
  ref.watch(sessionProvider.select((s) => (s?.base, s?.user)));
  if (!ref.watch(reachableProvider)) throw const Unreachable();
  final app = ref.watch(appProvider), api = app.api;
  final owner = await api.admin();
  final [mine, all] = await Future.wait([api.wishes(), owner ? api.wishes(everyone: true) : Future.value(const <Wish>[])]);
  final asked = [for (final w in all) if (waitsForOwner(w)) w];
  if (ref.mounted) app.waiting.value = asked.length;
  return (mine: mine, asked: asked, all: owner ? all : mine, owner: owner);
});

/// One request with its songs, and for the owner what the server is downloading.
final wishProvider = FutureProvider.autoDispose.family<({WishPage page, bool owner, Fetching? fetching}), String>((ref, id) async {
  ref.watch(sessionProvider.select((s) => (s?.base, s?.user)));
  if (!ref.watch(reachableProvider)) throw const Unreachable();
  final api = ref.watch(appProvider).api;
  final owner = await ref.watch(adminProvider.future);
  final [page, fetching] = await Future.wait<Object?>([api.wishPage(id), owner ? api.fetching() : Future.value()]);
  return (page: page! as WishPage, owner: owner, fetching: fetching as Fetching?);
});

/// What the server is downloading. Null for everyone but the owner, and on older servers.
final fetchingProvider = FutureProvider.autoDispose<Fetching?>((ref) async {
  ref.watch(sessionProvider.select((s) => (s?.base, s?.user)));
  if (!ref.watch(reachableProvider)) throw const Unreachable();
  if (!await ref.watch(adminProvider.future)) return null;
  try {
    return await ref.watch(appProvider).api.fetching();
  } on ServerSaid {
    return null;
  }
});
final historyProvider = _watch<List<Heard>>((a) => a.history);
final phoneProvider = _watch<PhoneState>((a) => a.phone);

/// The phone's own music without the folders the listener has hidden.
final phoneSongsProvider = Provider<List<Track>>((ref) {
  final all = ref.watch(phoneProvider.select((s) => s.songs));
  final hidden = ref.watch(settingsProvider.select((s) => s.hidden)).toSet();
  return hidden.isEmpty ? all : [for (final t in all) if (!hidden.contains(parentFolder(t.filepath))) t];
});

/// Whether the phone is on mobile data.
final networkProvider = _watch<bool>((a) => a.network);

/// Sizes the server offers. Without ffmpeg it has only the files themselves.
final qualitiesProvider = FutureProvider.autoDispose<List<Quality>>((ref) async {
  ref.watch(reachableProvider);
  final base = ref.watch(sessionProvider.select((s) => s?.base));
  return base == null ? const [Quality.original] : ref.watch(appProvider).api.qualities();
});

final playingProvider = _watch<bool>((a) => a.player.playing);
final busyProvider = _watch<bool>((a) => a.player.busy);
final castProvider = _watch<CastState>((a) => a.player.cast);
final positionProvider = StreamProvider<Duration>((ref) => ref.watch(appProvider).player.positions());

/// Goes up when the server has taken in plays.
final countedProvider = _watch((a) => a.plays.counted);

/// What the home page is to show this listener. Null on older servers.
final homeInfoProvider = FutureProvider<HomeInfo?>((ref) {
  ref.watch(libraryProvider);
  ref.watch(listsProvider);
  ref.watch(reachableProvider);
  ref.watch(countedProvider);
  ref.watch(sessionProvider.select((s) => (s?.base, s?.user)));
  return ref.watch(appProvider).api.homeInfo();
});

/// Reloads by itself when the server comes back.
final homeProvider = FutureProvider<List<HomeRow>>((ref) async {
  ref.watch(libraryProvider);
  ref.watch(reachableProvider);
  ref.watch(sessionProvider.select((s) => s?.base));
  final api = ref.watch(appProvider).api;
  // Asked for again only when the server turns out to be another kind or the first mix is there, not after every play.
  final (known, _) = await ref.watch(homeInfoProvider.selectAsync((h) => (h != null, h?.stage == Stage.regular)));
  return api.home(yours: known);
});
final albumProvider = FutureProvider.autoDispose.family<AlbumPage, String>((ref, id) {
  ref.watch(libraryProvider);
  ref.watch(reachableProvider);
  return ref.watch(appProvider).api.album(id);
});
final artistProvider = FutureProvider.autoDispose.family<ArtistPage, String>((ref, id) {
  ref.watch(libraryProvider);
  ref.watch(reachableProvider);
  return ref.watch(appProvider).api.artist(id);
});
final folderProvider = FutureProvider.autoDispose.family<FolderPage, String>((ref, path) {
  ref.watch(libraryProvider);
  ref.watch(reachableProvider);
  return ref.watch(appProvider).api.folder(path);
});
final favoriteSongsProvider = FutureProvider.autoDispose<List<Track>>((ref) {
  ref.watch(libraryProvider);
  ref.watch(reachableProvider);
  return ref.watch(appProvider).api.favorites();
});

final playlistsProvider = FutureProvider.autoDispose<List<Playlist>>((ref) {
  ref.watch(reachableProvider);
  ref.watch(listsProvider);
  return ref.watch(appProvider).api.playlists();
});
final playlistProvider = FutureProvider.autoDispose.family<PlaylistPage, String>((ref, id) {
  ref.watch(reachableProvider);
  ref.watch(listsProvider);
  return ref.watch(appProvider).api.playlist(id);
});

/// Lyrics kept on the phone come first, so they open at once and work without the server.
final lyricsProvider = StreamProvider.autoDispose.family<LyricsFind, String>((ref, id) {
  ref.watch(reachableProvider);
  final app = ref.watch(appProvider);
  final t = app.player.now.value.queue.map((e) => e.track).where((t) => t.id == id).firstOrNull;
  return t == null ? Stream.value(const LyricsFind(null)) : app.findLyrics(t, again: app.takeLyricsAgain(id));
});
