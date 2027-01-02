import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:rxdart/rxdart.dart' show ValueStream;

import '../car/car.dart';
import '../cast/cast.dart';
import '../cast/finder.dart';
import '../cast/relay.dart';
import '../core/api.dart';
import '../core/answers.dart';
import '../core/disk.dart';
import '../core/journal.dart';
import '../core/models.dart';
import '../core/phone.dart';
import '../core/quality.dart';
import '../core/settings.dart';
import '../downloads/downloads.dart';
import '../downloads/shelf.dart';
import 'ahead.dart';
import 'apart.dart' as player_apart;
import 'levels.dart';
import 'plays.dart';
import 'sound.dart';

/// One place in the queue. [id] stays the same when the song moves, so the same
/// song can appear twice and each can be dragged on its own.
@immutable
class Entry {
  const Entry(this.id, this.track, {this.via = ''});
  final int id;
  final Track track;

  /// Set for a song that was put in the queue on its own: its own ID.
  final String via;
}

/// Where the queue came from.
@immutable
class PlaySource {
  const PlaySource(this.code, this.kind, this.name, {this.first = ''});

  /// Says which album, playlist or folder it was, such as `album:<id>`.
  final String code;
  final String kind, name;

  /// The song that was started, which stands for lists that have no name of their own.
  final String first;
  static const none = PlaySource('', '', '');

  Map<String, dynamic> toJson() => {'code': code, 'kind': kind, 'name': name, if (first.isNotEmpty) 'first': first};
  factory PlaySource.of(Object? j) => j is Map ? PlaySource('${j['code']}', '${j['kind']}', '${j['name']}', first: '${j['first'] ?? ''}') : none;

  PlaySource startingWith(Track t) => PlaySource(code, kind, name, first: t.id);

  /// How the server is told what a play was started from. Searches, folders and the like are not
  /// named: they go by the song that was started. Null when nothing is known.
  Map<String, String>? get told {
    final at = code.indexOf(':');
    final what = at < 0 ? code : code.substring(0, at), id = at < 0 ? '' : code.substring(at + 1);
    if (what == 'favourites') return const {'kind': 'liked', 'id': ''};
    if (what == 'playlist' && id.startsWith(autoMark)) return {'kind': 'mix', 'id': id.substring(autoMark.length)};
    if (const ['album', 'artist', 'playlist'].contains(what) && int.tryParse(id) != null) return {'kind': what, 'id': id};
    return ofSong(first);
  }

  static Map<String, String>? ofSong(String id) => int.tryParse(id) == null ? null : {'kind': 'song', 'id': id};
}

enum Repeat { off, all, one }

@immutable
class NowPlaying {
  const NowPlaying({
    this.queue = const [],
    this.index = 0,
    this.source = PlaySource.none,
    this.shuffled = false,
    this.repeat = Repeat.off,
  });

  final List<Entry> queue;
  final int index;
  final PlaySource source;
  final bool shuffled;
  final Repeat repeat;

  Entry? get entry => index >= 0 && index < queue.length ? queue[index] : null;
  Track? get track => entry?.track;
  List<Entry> get upNext => index + 1 < queue.length ? queue.sublist(index + 1) : const [];

  NowPlaying copyWith({List<Entry>? queue, int? index, PlaySource? source, bool? shuffled, Repeat? repeat}) =>
      NowPlaying(
        queue: queue ?? this.queue,
        index: index ?? this.index,
        source: source ?? this.source,
        shuffled: shuffled ?? this.shuffled,
        repeat: repeat ?? this.repeat,
      );
}

/// Owns the queue. Screens, the lock screen and headset buttons all send it commands.
class GroolyPlayer extends BaseAudioHandler with SeekHandler {
  GroolyPlayer(this._disk, this._api, this._downloads, this._phone, this._plays, this._journal, this._settings, this._network, this._levels, this._ahead, this._shelf) {
    _wire();
  }

  final Disk _disk;
  final Api _api;
  final Downloads _downloads;
  final PhoneMusic _phone;
  final PlayCounter _plays;
  final Journal _journal;
  final SettingsStore _settings;
  final Network _network;
  final Levels _levels;
  final Ahead _ahead;
  final Shelf _shelf;

  /// The lists and buttons for Android Auto. Set right after this player is made.
  Car? car;

  /// Even volume, fades and silence.
  late final sound = Sound(
    audio: audio,
    settings: _settings,
    levels: _levels,
    now: () => now.value,
    source: _sourceOf,
    resting: () => _deck != null || atEndOfSong.value || _editing > 0,
  );

  /// What is streamed right now. Smaller on mobile data, when the listener wants that.
  Quality get quality => _network.value ? _settings.value.mobile : _settings.value.wifi;
  late Quality _streamed = quality;

  /// Asks for the songs that come next in the size that fits the network.
  void _qualityMayChange() {
    if (quality == _streamed) return;
    _streamed = quality;
    if (now.value.queue.every((e) => _here(e.track))) return;
    _journal.add('Streaming ${quality.label.toLowerCase()} quality${_network.value ? ' on mobile data' : ''}');
    unawaited(signInChanged());
  }

  /// Headers are sent by the player itself. The default sends every song through
  /// a small web server inside the app, which is one more thing to be killed.
  final audio = AudioPlayer(useProxyForRequestHeaders: false);

  /// Longest queue. Android and the saved queue both slow down with more.
  static const most = 2000;

  final now = ValueNotifier(const NowPlaying());

  /// Whether music is playing or trying to, here or on a speaker. [busy] is the trying.
  final playing = ValueNotifier(false);
  final busy = ValueNotifier(false);

  final cast = ValueNotifier(const CastState());
  final _castNews = StreamController<String>.broadcast();

  /// Things about casting to tell the listener, wherever they are.
  Stream<String> get castNews => _castNews.stream;

  /// The speaker that plays instead of the phone. While there is one, [audio] rests
  /// with an outdated queue, and is given the right one when casting ends.
  CastDeck? _deck;

  /// The speaker being called.
  CastDeck? _calling;

  /// Where a song that is not loaded yet will start. The player itself does not tell.
  final _waiting = ValueNotifier<Duration?>(null);

  Duration get position =>
      _deck?.position ??
      (audio.processingState == ProcessingState.idle ? _waiting.value : null) ??
      audio.position;
  Duration? get duration => _deck != null ? _deck!.duration : audio.duration;
  final problem = ValueNotifier<String?>(null);

  /// When the sleep timer will pause, or null. [atEndOfSong] waits for the song instead.
  final sleepAt = ValueNotifier<DateTime?>(null);
  final atEndOfSong = ValueNotifier(false);
  Timer? _sleep;

  /// Queue order before shuffle, by entry id.
  List<int> _original = const [];
  var _nextId = 1;
  Future<void> _tail = Future.value();

  /// Queue changes that run or wait.
  var _changes = 0;
  var _editing = 0;
  var _failures = 0;
  var _recovering = false;
  Timer? _save;

  // --- Set-up -------------------------------------------------------------

  void _wire() {
    problem.addListener(() {
      if (problem.value case final why?) tell(why);
    });
    audio.playbackEventStream.listen((_) => _broadcast(), onError: (Object _) {});
    audio.playingStream.listen((_) => _broadcast());
    playing.addListener(_broadcast);
    sound.aim();
    atEndOfSong.addListener(sound.aim);
    now.addListener(sound.aim);
    _network.addListener(_qualityMayChange);
    _settings.addListener(_qualityMayChange);
    audio.currentIndexStream.listen((i) {
      if (i == null || _editing > 0 || _deck != null || i == now.value.index) return;
      _arrive(i);
      sound.arrived();
    });
    audio.positionDiscontinuityStream.listen((d) {
      if (d.reason != PositionDiscontinuityReason.autoAdvance || _deck != null) return;
      if (atEndOfSong.value) {
        cancelSleep();
        _journal.add('Sleep timer paused playback');
        unawaited(pause());
      }
      // Repeating one song does not change the index, but it is a new play.
      if (d.previousEvent.currentIndex == d.event.currentIndex) _count();
    });
    audio.playerStateStream.listen((s) {
      if (_deck != null) return;
      _sync();
      if (s.playing && s.processingState == ProcessingState.completed) unawaited(_ended());
    });
    audio.processingStateStream.listen((s) {
      if (s != ProcessingState.idle) _waiting.value = null;
      if (s == ProcessingState.buffering && audio.playing && audio.position > const Duration(seconds: 1)) {
        _journal.add('Waiting for data at ${clock(audio.position)}');
      }
    });
    audio.errorStream.listen((e) => unawaited(_failed(e)));
    _downloads.finished.listen((t) {
      _levels.want([t.id]);
      unawaited(_freshen({t.id}));
    });
    _ahead.attach(now: now, playing: playing, waits: busy, casting: () => _deck != null, changed: _freshen);
    _shelf.attach(now: now, playing: playing, waits: busy, casting: () => _deck != null, busy: () => _ahead.busy, changed: _freshen);
    // Position changes constantly, so it is saved at intervals and when pausing.
    Timer.periodic(const Duration(seconds: 10), (_) {
      if (!playing.value) return;
      _journal.mark();
      _remember();
    });
  }

  void _sync() {
    final d = _deck, s = audio.playerState;
    final on = d?.playing ?? s.playing;
    final waits = d?.busy ?? (s.processingState == ProcessingState.loading || s.processingState == ProcessingState.buffering);
    final running = on && (d != null ? !d.busy : s.processingState == ProcessingState.ready);
    _plays.playing(running);
    _journal.running(running || on && waits);
    if (running) {
      _failures = 0;
      problem.value = null;
    }
    busy.value = on && waits;
    playing.value = on;
  }

  /// Where the song is, at least every [step], from the phone or the speaker.
  Stream<Duration> positions({Duration step = const Duration(milliseconds: 200)}) {
    StreamSubscription<Duration>? here;
    Timer? there;
    late final StreamController<Duration> out;
    void moved() => out.add(position);
    void choose() {
      if (cast.value.on == (there != null)) return;
      there?.cancel();
      there = cast.value.on ? Timer.periodic(step, (_) => out.add(position)) : null;
      out.add(position);
    }

    out = StreamController(
      onListen: () {
        final least = step < const Duration(milliseconds: 100) ? step : const Duration(milliseconds: 16);
        here = audio.createPositionStream(minPeriod: least, maxPeriod: step * (step > least ? 1 : 2)).listen((_) {
          if (_deck == null) out.add(position);
        });
        cast.addListener(choose);
        _waiting.addListener(moved);
        choose();
      },
      onCancel: () {
        cast.removeListener(choose);
        _waiting.removeListener(moved);
        there?.cancel();
        return here?.cancel();
      },
    );
    return out.stream;
  }

  Future<void> open() async {
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());
    final j = await _disk.read('queue.json');
    if (j is! Map) return;
    final tracks = maps(j['tracks']).map(Track.of).toList();
    if (tracks.isEmpty) return;
    final via = j['via'] is List ? j['via'] as List : const [];
    final entries = [for (final (i, t) in tracks.indexed) Entry(_nextId++, t, via: i < via.length ? '${via[i]}' : '')];
    final order = [for (final i in j['original'] as List? ?? const []) if (i is int && i >= 0 && i < entries.length) entries[i].id];
    _original = order.length == entries.length ? order : [for (final e in entries) e.id];
    final index = (j['index'] as int? ?? 0).clamp(0, entries.length - 1);
    final repeat = Repeat.values.asNameMap()[j['repeat']] ?? Repeat.off;
    now.value = NowPlaying(
      queue: entries,
      index: index,
      source: PlaySource.of(j['source']),
      shuffled: j['shuffled'] == true,
      repeat: repeat,
    );
    await _edit(() async {
      await audio.setLoopMode(_loop(repeat));
      await _load(index, Duration(milliseconds: j['position'] as int? ?? 0), preload: false);
    });
    _announce();
  }

  void _remember({bool soon = false}) {
    void write() {
      final n = now.value;
      final places = {for (final (i, e) in n.queue.indexed) e.id: i};
      _disk.write('queue.json', {
        'tracks': [for (final e in n.queue) e.track.toJson()],
        if (n.queue.any((e) => e.via.isNotEmpty)) 'via': [for (final e in n.queue) e.via],
        'original': [for (final id in _original) if (places[id] != null) places[id]],
        'index': n.index,
        'position': position.inMilliseconds,
        'source': n.source.toJson(),
        'shuffled': n.shuffled,
        'repeat': n.repeat.name,
      }).ignore();
    }

    if (!soon) return write();
    _save?.cancel();
    _save = Timer(const Duration(milliseconds: 400), write);
  }

  // --- Plumbing -----------------------------------------------------------

  /// Runs queue changes one at a time. While one runs, index events are ignored,
  /// because the player reports positions in a list that is still changing.
  Future<void> _edit(Future<void> Function() change) {
    _changes++;
    final run = _tail.then((_) async {
      _editing++;
      try {
        await change();
      } on PlayerInterruptedException {
        // A newer request replaced this one.
      } on PlayerException {
        // Reported through errorStream.
      } finally {
        _editing--;
        _changes--;
        sound.aim();
        _agree();
      }
    });
    _tail = run.catchError((Object e) => _journal.add('Queue change failed: $e'));
    return _tail;
  }

  Timer? _agreeing;

  /// A song that began while the queue was changed went unheard. This catches up with it.
  void _agree() {
    _agreeing?.cancel();
    _agreeing = Timer(const Duration(milliseconds: 600), () {
      if (_editing > 0 || _deck != null || audio.processingState == ProcessingState.idle) return;
      final i = audio.currentIndex;
      if (i != null && i != now.value.index && audio.audioSources.length == now.value.queue.length) _arrive(i);
    });
  }

  AudioSource _sourceOf(Entry e) {
    if (e.track.onPhone) {
      final id = e.track.id.substring(phoneMark.length);
      return AudioSource.uri(Uri.parse('content://media/external/audio/media/$id'), tag: e);
    }
    final file = _file(e.track.id);
    if (file != null) return AudioSource.file(file.path, tag: e);
    final s = _api.session;
    if (s == null) return AudioSource.uri(Uri.parse('http://127.0.0.1:1/${e.track.id}'), tag: e);
    return AudioSource.uri(_api.fileUri(e.track, quality: _streamed), headers: s.headers, tag: e);
  }

  /// While a speaker plays, the phone's own list waits.
  Future<void> _load(int index, Duration position, {bool preload = true}) async {
    if (_deck != null) return;
    sound.settle();
    _waiting.value = position;
    await audio.setAudioSources(
      [for (final e in now.value.queue) _sourceOf(e)],
      initialIndex: index,
      initialPosition: position,
      preload: preload,
    );
  }

  /// Begins timing the current song.
  void _count() {
    final e = now.value.entry;
    _plays.begin(e?.track, e == null ? null : e.via.isEmpty ? now.value.source.told : PlaySource.ofSong(e.via));
  }

  void _arrive(int i) {
    final n = now.value;
    if (i == n.index || i < 0 || i >= n.queue.length) return;
    now.value = n.copyWith(index: i);
    _count();
    _announce();
    _remember(soon: true);
  }

  /// True when the song plays without the server.
  /// A speaker gets songs from the server or the downloads, not from what is kept for the queue.
  bool _here(Track t) => t.onPhone || (_deck == null ? _file(t.id) : _downloads.fileFor(t.id)) != null;

  /// A download comes first: it has the quality the listener chose.
  File? _file(String id) => _downloads.fileFor(id) ?? _shelf.fileFor(id) ?? _ahead.fileFor(id);

  void _announce() {
    final n = now.value;
    final t = n.track;
    _levels.want([for (final e in n.queue) e.track.id]);
    if (t != null && t.onPhone && _phone.coverFor(t.image) == null) {
      // The lock screen gets the cover as soon as it has been read out of the file.
      unawaited(_phone.cover(t.image).then((f) {
        final e = now.value.entry;
        if (f != null && e != null && e.track.id == t.id) mediaItem.add(_item(e));
      }));
    }
    queue.add([for (final e in n.queue) _item(e, listed: true)]);
    final e = n.entry;
    mediaItem.add(e == null ? null : _item(e));
    _broadcast();
  }

  /// [listed] is for the queue, whose pictures only a car shows. It fetches them through the app.
  MediaItem _item(Entry e, {bool listed = false}) {
    final t = e.track;
    final cover = t.onPhone ? _phone.coverFor(t.image) : _downloads.coverFor(t.albumId);
    final url = t.onPhone ? null : _api.coverUrl(t.image, 'large');
    final inCar = listed ? car?.pictures.song(t) : null;
    return MediaItem(
      // The name the song has in the lists of a car, which marks it there while it plays.
      id: Car.songId(t, now.value.source.code),
      title: t.title,
      artist: t.artistLine,
      album: t.album,
      duration: t.duration,
      artUri: inCar ?? (cover != null ? Uri.file(cover.path) : url == null ? null : Uri.parse(url)),
      artHeaders: inCar == null && cover == null && url != null ? _api.pictureHeaders : null,
    );
  }

  /// A short message for the car. It goes by itself, unless nothing else can be shown.
  String? _note;
  Timer? _noted;
  void tell(String why) {
    _note = why;
    _noted?.cancel();
    _noted = Timer(const Duration(seconds: 6), () {
      if (now.value.queue.isEmpty) return;
      _note = null;
      _broadcast();
    });
    _broadcast();
  }

  /// Whether the songs for the car are still being looked for.
  var _finding = false;
  void finding(bool on) {
    _finding = on;
    if (on) _note = null;
    _broadcast();
  }

  /// Tells Android anew, after something changed that this player does not know of.
  void refresh() => _broadcast();

  void _broadcast() {
    final playing = this.playing.value, deck = _deck;
    final t = now.value.track, like = t == null ? null : car?.likes(t);
    playbackState.add(PlaybackState(
      controls: [
        MediaControl.skipToPrevious,
        playing ? MediaControl.pause : MediaControl.play,
        MediaControl.skipToNext,
        if (t != null)
          MediaControl.custom(
            androidIcon: now.value.shuffled ? 'drawable/ic_car_shuffle_on' : 'drawable/ic_car_shuffle',
            label: now.value.shuffled ? 'Shuffle off' : 'Shuffle',
            name: 'shuffle',
          ),
        if (like != null)
          MediaControl.custom(
            androidIcon: like ? 'drawable/ic_car_heart' : 'drawable/ic_car_heart_off',
            label: like ? 'Remove from Favourites' : 'Add to Favourites',
            name: 'like',
          ),
      ],
      systemActions: const {MediaAction.seek, MediaAction.seekForward, MediaAction.seekBackward},
      androidCompactActionIndices: const [0, 1, 2],
      processingState: _note != null && t == null
          ? AudioProcessingState.error
          : _finding && !playing
          ? AudioProcessingState.loading
          : deck != null
          ? (deck.busy ? AudioProcessingState.buffering : AudioProcessingState.ready)
          : switch (audio.processingState) {
        ProcessingState.idle => now.value.queue.isEmpty ? AudioProcessingState.idle : AudioProcessingState.ready,
        ProcessingState.loading => AudioProcessingState.loading,
        ProcessingState.buffering => AudioProcessingState.buffering,
        ProcessingState.ready => AudioProcessingState.ready,
        ProcessingState.completed => AudioProcessingState.completed,
      },
      playing: playing,
      updatePosition: position,
      bufferedPosition: deck != null ? position : audio.bufferedPosition,
      speed: audio.speed,
      queueIndex: now.value.index,
      errorCode: _note == null ? null : 1,
      errorMessage: _note,
    ));
  }

  static LoopMode _loop(Repeat r) =>
      switch (r) { Repeat.off => LoopMode.off, Repeat.all => LoopMode.all, Repeat.one => LoopMode.one };

  // --- When things go wrong -------------------------------------------------

  Future<void> _ended() async {
    _plays.begin(null);
    if (atEndOfSong.value) cancelSleep();
    _journal.add('Reached the end of the queue');
    if (_deck != null) {
      _arrive(0);
      _plays.begin(null);
      _deck?.rest(Duration.zero, now.value.track?.duration);
      return _remember();
    }
    await audio.pause();
    await audio.seek(Duration.zero, index: 0);
    _remember();
  }

  Future<void> _failed(PlayerException e) async {
    if (_deck == null) await _trouble(e.index ?? now.value.index, e.message ?? '${e.code}');
  }

  Future<void> _trouble(int at, String why) async {
    if (_recovering || now.value.track == null) return;
    _recovering = true;
    try {
      final t = at < now.value.queue.length ? now.value.queue[at].track : now.value.track!;
      final wanted = _deck?.playing ?? audio.playing;
      final position = this.position;
      _journal.add('Error on "${t.title}" (${t.type})${_deck == null ? '' : ' on the speaker'}: $why');
      final source = _deck == null && at < audio.audioSources.length ? audio.audioSources[at] : null;
      final better = source == null ? null : _sourceOf(now.value.queue[at]);
      if (source is UriAudioSource && better is UriAudioSource && source.uri != better.uri &&
          (source.uri.isScheme('file') || better.uri.isScheme('file'))) {
        // Its file has come since it began, or has gone. Goes on where it stopped.
        return await _restart(at, at == now.value.index ? position : Duration.zero, play: wanted);
      }
      if (_deck == null && !t.onPhone && _downloads.fileFor(t.id) == null && (_shelf.has(t.id) || _ahead.has(t.id))) {
        await (_shelf.has(t.id) ? _shelf.spoiled(t.id) : _ahead.spoiled(t.id));
        if (await _api.ping()) return await _restart(at, at == now.value.index ? position : Duration.zero, play: wanted);
      }
      final local = _here(t);
      final reachable = local || await _api.ping();
      if (!reachable) {
        // Away from home: carry on with the next song that is on the phone, or else with the last ones again.
        final ahead = _nextSaved(at) ?? (wanted ? _more() : null), next = ahead ?? _lastSaved(at);
        problem.value = next == null
            ? 'Can\'t reach your server. Songs on this phone still play.'
            : ahead == null
                ? 'Can\'t reach your server. Playing the last songs again.'
                : 'Can\'t reach your server. Playing songs on this phone.';
        await _restart(next ?? at, next == null ? position : Duration.zero, play: wanted && next != null);
        return;
      }
      _failures++;
      final place = _deck == null ? '' : ' on ${_deck!.speaker.name}';
      problem.value = 'Can\'t play "${t.title}"${t.type.isEmpty ? '' : ' (${t.type.toUpperCase()})'}$place';
      final more = at + 1 < now.value.queue.length;
      await _restart(more ? at + 1 : at, Duration.zero, play: wanted && more && _failures < 4);
    } finally {
      _recovering = false;
    }
  }

  int? _nextSaved(int from) {
    for (var i = from + 1; i < now.value.queue.length; i++) {
      if (_here(now.value.queue[i].track)) return i;
    }
    return null;
  }

  /// Adds songs that are kept automatically to the end of the queue, and gives the place of the
  /// first. Null when there are none that are not in the queue already.
  int? _more() {
    if (_deck != null) return null;
    final n = now.value, there = {for (final e in n.queue) e.track.id};
    final more = [for (final k in _shelf.value.songs.values) if (!there.contains(k.track.id)) k.track]..shuffle();
    if (more.isEmpty) return null;
    final entries = [for (final t in more.take(25)) Entry(_nextId++, t)];
    _original = [..._original, for (final e in entries) e.id];
    now.value = n.copyWith(queue: [...n.queue, ...entries]);
    _remember(soon: true);
    return n.queue.length;
  }

  /// Where to go back to when nothing after [from] can play: up to ten songs that can.
  int? _lastSaved(int from) {
    int? first;
    for (var i = from - 1, n = 0; i >= 0 && n < Ahead.past; i--) {
      if (!_here(now.value.queue[i].track)) continue;
      first = i;
      n++;
    }
    return first;
  }

  /// After an error the player is idle and ignores seeking, so the queue is loaded again.
  Future<void> _restart(int index, Duration position, {required bool play}) async {
    if (_deck != null) {
      _arrive(index);
      return play ? _send(position) : _deck?.rest(position, now.value.track?.duration);
    }
    if (!play) await audio.pause();
    await _edit(() => _load(index, position, preload: play));
    _arrive(index);
    if (play) _start();
  }

  /// Points queued songs to where they are now: a file that has come, or the server when it went.
  Future<void> _freshen(Set<String> ids) async {
    // Not while one song hands over to the next.
    final length = audio.duration, edge = Duration(seconds: 5 + (_settings.value.fade ? _settings.value.fadeSeconds : 0));
    if (_deck == null && audio.playing && length != null) {
      final left = length - audio.position;
      if (left < edge && left > Duration.zero) await Future<void>.delayed(left + const Duration(seconds: 1));
    }
    await _edit(() async {
      if (_deck != null) return;
      for (final (i, e) in now.value.queue.indexed) {
        if (!ids.contains(e.track.id) || i == now.value.index || i == audio.currentIndex || i >= audio.audioSources.length) continue;
        final have = audio.audioSources[i], want = _sourceOf(e);
        if (have is UriAudioSource && want is UriAudioSource && have.uri == want.uri) continue;
        await audio.insertAudioSource(i + 1, want);
        await audio.removeAudioSourceAt(i);
      }
    });
  }

  /// Queued songs carry the old token, so everything but the current song is replaced.
  Future<void> signInChanged() => _edit(() async {
        if (now.value.queue.isEmpty || _deck != null) return;
        if (audio.playing) {
          await _replaceOthers(now.value.queue, now.value.index);
        } else {
          await _load(now.value.index, position, preload: false);
        }
      });

  /// Puts [next] in the player around the current song, which keeps playing.
  Future<void> _replaceOthers(List<Entry> next, int index) async {
    if (_deck != null) return;
    final at = now.value.index, count = audio.audioSources.length;
    if (at + 1 < count) await audio.removeAudioSourceRange(at + 1, count);
    if (at > 0) await audio.removeAudioSourceRange(0, at);
    if (index > 0) await audio.insertAudioSources(0, [for (final e in next.take(index)) _sourceOf(e)]);
    if (index + 1 < next.length) await audio.addAudioSources([for (final e in next.skip(index + 1)) _sourceOf(e)]);
  }

  // --- Commands -------------------------------------------------------------

  Future<void> playAll(List<Track> tracks, PlaySource source, {int start = 0, bool shuffle = false}) async {
    if (tracks.isEmpty) return;
    if (tracks.length > most) {
      if (shuffle) {
        tracks = _mix(tracks, (t) => t).take(most).toList();
      } else {
        // The songs around the chosen one, mostly those after it.
        final from = (start - 200).clamp(0, tracks.length - most);
        tracks = tracks.sublist(from, from + most);
        start -= from;
      }
    }
    var entries = [for (final t in tracks) Entry(_nextId++, t)];
    _original = [for (final e in entries) e.id];
    var index = start.clamp(0, entries.length - 1);
    if (shuffle) {
      entries = _mix(entries, (e) => e.track);
      index = 0;
    }
    problem.value = null;
    _note = null;
    _failures = 0;
    now.value = NowPlaying(queue: entries, index: index, source: source.startingWith(entries[index].track), shuffled: shuffle, repeat: now.value.repeat);
    _count();
    _announce();
    _journal.add('Play ${plural(entries.length, 'song')} from ${source.name.isEmpty ? 'a list' : source.name}');
    // Loading waits for play(), so a paused older song is never heard in between.
    if (_deck != null) {
      _send(Duration.zero);
    } else {
      await _edit(() => _load(index, sound.headOf(now.value.track), preload: false));
      _start();
    }
    _remember(soon: true);
  }

  Future<void> playNext(Track t) => _insert(t, now.value.index + 1);
  Future<void> addToQueue(Track t) => _insert(t, now.value.queue.length);

  Future<void> _insert(Track t, int at) async {
    if (now.value.queue.isEmpty) return playAll([t], PlaySource('', '', t.title));
    await _edit(() async {
      final e = Entry(_nextId++, t, via: t.id);
      final spot = min(at, now.value.queue.length);
      final before = spot > 0 ? _original.indexOf(now.value.queue[spot - 1].id) + 1 : 0;
      _original = [..._original]..insert(before, e.id);
      if (_deck == null) await audio.insertAudioSource(spot, _sourceOf(e));
      now.value = now.value.copyWith(queue: [...now.value.queue]..insert(spot, e));
    });
    _announce();
    _remember(soon: true);
  }

  Future<void> removeEntry(int id) async {
    await _edit(() async {
      final n = now.value;
      final i = n.queue.indexWhere((e) => e.id == id);
      if (i < 0 || i == n.index) return;
      now.value = n.copyWith(queue: [...n.queue]..removeAt(i), index: i < n.index ? n.index - 1 : n.index);
      _original = [..._original]..remove(id);
      if (_deck == null) await audio.removeAudioSourceAt(i);
    });
    _announce();
    _remember(soon: true);
  }

  /// Moves a song. Both positions are places in the whole queue, after removal.
  Future<void> move(int from, int to) async {
    await _edit(() async {
      final n = now.value;
      if (from == to || from < 0 || from >= n.queue.length || to < 0 || to >= n.queue.length) return;
      final current = n.entry?.id;
      final q = [...n.queue];
      q.insert(to, q.removeAt(from));
      now.value = n.copyWith(queue: q, index: q.indexWhere((e) => e.id == current));
      if (!n.shuffled) _original = [for (final e in q) e.id];
      if (_deck == null) await audio.moveAudioSource(from, to);
    });
    _announce();
    _remember(soon: true);
  }

  Future<void> toggleShuffle() async {
    await _edit(() async {
      final n = now.value;
      final current = n.entry;
      if (current == null) return;
      final List<Entry> next;
      final int index;
      if (n.shuffled) {
        final byId = {for (final e in n.queue) e.id: e};
        next = [for (final id in _original) ?byId[id]];
        index = next.indexWhere((e) => e.id == current.id);
      } else {
        next = [current, ..._mix([...n.queue]..remove(current), (e) => e.track, last: _who(current.track))];
        index = 0;
      }
      if (index < 0) return;
      await _replaceOthers(next, index);
      now.value = n.copyWith(queue: next, index: index, shuffled: !n.shuffled);
    });
    _announce();
    _remember(soon: true);
  }

  static String _who(Track t) => t.artists.isEmpty ? '' : t.artists.first.id.isEmpty ? t.artists.first.name : t.artists.first.id;

  /// Shuffled, with songs of one artist apart when the listener likes that.
  List<T> _mix<T>(List<T> all, Track Function(T) track, {String last = ''}) => _settings.value.apart
      ? player_apart.apart(all, (e) => _who(track(e)), last: last)
      : ([...all]..shuffle(Random()));

  Future<void> cycleRepeat() async {
    final next = Repeat.values[(now.value.repeat.index + 1) % Repeat.values.length];
    now.value = now.value.copyWith(repeat: next);
    await audio.setLoopMode(_loop(next));
    _remember(soon: true);
  }

  Future<void> jumpTo(int id) async {
    final i = now.value.queue.indexWhere((e) => e.id == id);
    if (i >= 0) await _go(i);
  }

  Future<void> _go(int i) async {
    // The queue may be about to change, and the place of the song with it.
    final id = now.value.queue[i].id;
    if (_changes > 0) await _tail;
    i = now.value.queue.indexWhere((e) => e.id == id);
    if (i < 0) return;
    sound.settle();
    if (_deck != null) {
      _arrive(i);
      _send(Duration.zero);
    } else if (audio.processingState == ProcessingState.idle) {
      await _restart(i, Duration.zero, play: true);
    } else {
      final move = audio.seek(sound.headOf(now.value.queue[i].track), index: i).then((_) {
        final at = audio.currentIndex;
        if (_editing > 0 || at == null || at == now.value.index) return;
        _arrive(at);
        sound.arrived();
      });
      // A queue change that comes now, as when Wi-Fi ends, has to know the new song.
      final before = _tail;
      _tail = move.catchError((Object _) {}).then((_) => before);
      await move;
      _start();
    }
  }

  /// Updates the heart everywhere the song is queued.
  void setFavorite(String id, bool on) {
    now.value = now.value.copyWith(queue: [
      for (final e in now.value.queue)
        e.track.id == id ? Entry(e.id, Track.of({...e.track.toJson(), 'liked': on}), via: e.via) : e,
    ]);
    _broadcast();
    _remember(soon: true);
  }

  /// Songs were renamed. The music goes on; the lock screen shows the new names.
  Future<void> learn(Map<String, Track> names) async {
    if (!now.value.queue.any((e) => names.containsKey(e.track.id))) return;
    await _edit(() async {
      final n = now.value;
      final next = [for (final e in n.queue) if (names[e.track.id] case final t?) Entry(e.id, e.track.named(t), via: e.via) else e];
      // An album that is played may have a new name, or be another album now.
      final of = {for (final (i, e) in n.queue.indexed) if ('album:${e.track.albumId}' == n.source.code) next[i].track.albumId: next[i].track.album};
      now.value = n.copyWith(
        queue: next,
        source: of.length == 1 ? PlaySource('album:${of.keys.first}', n.source.kind, of.values.first, first: n.source.first) : null,
      );
    });
    _announce();
    _remember(soon: true);
  }

  /// Length of the timer that was chosen, to show it as chosen.
  Duration? sleepLength;

  /// The music fades out over this long before the timer ends.
  static const _drift = Duration(seconds: 20);

  void sleepAfter(Duration d) {
    cancelSleep();
    sleepLength = d;
    final end = DateTime.now().add(d);
    sleepAt.value = end;
    void step() {
      final left = end.difference(DateTime.now());
      if (left > _drift) {
        _sleep = Timer(left - _drift, step);
      } else if (left > Duration.zero) {
        sound.night(left.inMilliseconds / _drift.inMilliseconds);
        _sleep = Timer(const Duration(milliseconds: 200), step);
      } else {
        _journal.add('Sleep timer paused playback');
        // Paused first, so the end of the fade is not heard as a jump back.
        unawaited(pause().whenComplete(cancelSleep));
      }
    }

    step();
  }

  void sleepLonger(Duration d) {
    final at = sleepAt.value, chosen = sleepLength;
    if (at == null) return;
    sleepAfter(at.difference(DateTime.now()) + d);
    sleepLength = chosen;
  }

  void sleepAtEnd() {
    cancelSleep();
    atEndOfSong.value = true;
  }

  void cancelSleep() {
    _sleep?.cancel();
    _sleep = null;
    sleepLength = null;
    sound.night(1);
    sleepAt.value = null;
    atEndOfSong.value = false;
  }

  Future<void> forget() async {
    cancelSleep();
    sound.settle();
    await stopCasting(quiet: true);
    await audio.stop();
    await _edit(audio.clearAudioSources);
    _original = const [];
    now.value = const NowPlaying();
    problem.value = null;
    _announce();
    await _disk.write('queue.json', null);
  }

  // --- Speakers -------------------------------------------------------------

  /// Resolves on the phone, even when casting began in the meantime.
  void _start() {
    if (_deck == null) unawaited(audio.play());
  }

  /// Plays the current song on the speaker.
  void _send(Duration position) {
    final t = now.value.track;
    if (t != null) unawaited(_deck?.load(t, position));
  }

  late final _relay = CastRelay(
    kind: (t) => _downloads.kindOf(t.id) ?? t.type,
    song: (t) {
      if (t.onPhone) return RelaySource.file(File(t.filepath));
      final file = _downloads.fileFor(t.id), s = _api.session;
      if (file != null) return RelaySource.file(file);
      return s == null ? null : RelaySource.web(_api.fileUri(t), s.headers);
    },
    cover: (t) {
      final file = t.onPhone ? _phone.coverFor(t.image) : _downloads.coverFor(t.albumId);
      if (file != null) return RelaySource.file(file);
      final url = t.onPhone ? null : _api.coverUrl(t.image, 'large');
      return url == null ? null : RelaySource.web(Uri.parse(url), _api.session?.headers ?? const {});
    },
  );

  /// Moves the music to [speaker]. It plays here until the speaker is ready, and keeps
  /// playing here when this fails. The answer says why it failed, or is null.
  Future<String?> castTo(Speaker speaker) async {
    if (_deck?.speaker.id == speaker.id) return null;
    final again = playing.value;
    await stopCasting(quiet: true);
    late final CastDeck d;
    d = CastDeck(
      speaker,
      _relay,
      onChange: () => _castChanged(d),
      onFinished: () => _castFinished(d),
      onFailed: (why) {
        if (identical(d, _deck)) unawaited(_trouble(now.value.index, why));
      },
      onGone: (lost) {
        if (identical(d, _deck)) unawaited(_castGone(d, lost));
      },
    );
    _calling = d;
    cast.value = CastState(CastStep.connecting, speaker);
    _journal.add('Connecting to ${speaker.name} (${speaker.model})');
    try {
      await d.open();
    } on Object catch (e) {
      await d.close();
      _journal.add('Could not connect to ${speaker.name}: $e');
      if (!identical(d, _calling)) return null;
      _calling = null;
      cast.value = const CastState();
      return 'Could not connect to ${speaker.name}. Check that it is on and on the same Wi-Fi';
    }
    if (!identical(d, _calling)) {
      await d.close();
      return null;
    }
    // Queue changes under way finish first, so the phone is not touched afterwards.
    await _edit(() async {
      if (!identical(d, _calling)) return;
      _calling = null;
      final at = position, length = audio.duration;
      final go = again || audio.playing;
      _deck = d;
      await audio.stop();
      d.rest(at, length);
      if (go) _send(at);
      unawaited(holdWifi(true));
      _castChanged(d);
      _journal.add('Playing on ${speaker.name}');
    });
    if (!identical(d, _deck)) {
      await d.close();
    } else if (d.over) {
      // It hung up in the same moment.
      await _castGone(d, true);
    }
    return null;
  }

  void _castChanged(CastDeck d) {
    if (!identical(d, _deck)) return;
    final before = cast.value;
    cast.value = CastState(CastStep.on, d.speaker, d.volume, d.fixed);
    _sync();
    _broadcast();
    if (before != cast.value) {
      // The volume buttons now belong to the speaker, also with the screen off.
      androidPlaybackInfo.add(RemoteAndroidPlaybackInfo(
        volumeControlType: d.fixed ? AndroidVolumeControlType.fixed : AndroidVolumeControlType.absolute,
        maxVolume: _steps,
        volume: (d.volume * _steps).round(),
      ));
    }
  }

  void _castFinished(CastDeck d) {
    if (!identical(d, _deck)) return;
    final n = now.value, sleep = atEndOfSong.value;
    if (n.repeat == Repeat.one) {
      _count();
    } else if (n.index + 1 < n.queue.length) {
      _arrive(n.index + 1);
    } else if (n.repeat == Repeat.all) {
      _arrive(0);
      if (n.queue.length == 1) _count();
    } else {
      unawaited(_ended());
      return;
    }
    if (sleep) {
      cancelSleep();
      _journal.add('Sleep timer paused playback');
      d.rest(Duration.zero, now.value.track?.duration);
    } else {
      _send(Duration.zero);
    }
  }

  Future<void> _castGone(CastDeck d, bool lost) async {
    _journal.add(lost ? 'Lost ${d.speaker.name}' : '${d.speaker.name} stopped');
    await _home(d);
    _castNews.add(lost
        ? 'Lost contact with ${d.speaker.name}. Press play to continue here'
        : '${d.speaker.name} stopped. Press play to continue here');
  }

  /// Ends casting and leaves the song paused on the phone, so nothing plays by surprise.
  Future<void> stopCasting({bool quiet = false}) async {
    final calling = _calling, d = _deck;
    if (calling != null) {
      _calling = null;
      cast.value = const CastState();
      unawaited(calling.close());
    }
    if (d == null) return;
    _journal.add('Stopped playing on ${d.speaker.name}');
    await _home(d);
    if (!quiet) _castNews.add('Paused on this phone');
  }

  Future<void> _home(CastDeck d) async {
    final at = d.position;
    unawaited(d.close());
    unawaited(holdWifi(false));
    await _edit(() async {
      if (!identical(d, _deck)) return;
      _deck = null;
      cast.value = const CastState();
      androidPlaybackInfo.add(LocalAndroidPlaybackInfo());
      if (now.value.queue.isNotEmpty) {
        await audio.setLoopMode(_loop(now.value.repeat));
        await _load(now.value.index, at, preload: false);
      }
    });
    _sync();
    _broadcast();
    _remember();
  }

  static const _steps = 20;
  Future<void> setSpeakerVolume(double v) async => _deck?.setVolume(v);

  @override
  Future<void> androidSetRemoteVolume(int volumeIndex) => setSpeakerVolume(volumeIndex / _steps);

  @override
  Future<void> androidAdjustRemoteVolume(AndroidVolumeDirection direction) async {
    final d = _deck;
    if (d != null && direction.index != 0) await d.setVolume(d.volume + direction.index / _steps);
  }

  // --- Lock screen, headset and Now Playing -----------------------------------

  @override
  Future<void> play() async {
    if (now.value.queue.isEmpty) return;
    // Who presses play in a car wants to hear it there, and not on a speaker at home.
    if (_deck != null && await inCar()) await stopCasting(quiet: true);
    if (_plays.idle) _count();
    final d = _deck;
    if (d != null) return d.loaded ? d.play() : _send(d.position);
    if (audio.processingState == ProcessingState.idle) {
      // Restored after a restart, or stopped by an error. The song may be on the phone by now.
      await _edit(() => _load(now.value.index, position, preload: false));
    }
    _start();
  }

  @override
  Future<void> pause() async {
    sound.settle();
    _deck != null ? _deck!.pause() : await audio.pause();
    _remember();
  }

  @override
  Future<void> stop() async {
    _remember();
    _plays.begin(null);
    await stopCasting(quiet: true);
    await audio.stop();
    _broadcast();
    await super.stop();
  }

  @override
  Future<void> onTaskRemoved() async {
    // Swiping the app away keeps the music going, unless it is paused. A car still shows it then.
    if (!playing.value && !(car?.near ?? false)) await stop();
  }

  @override
  Future<void> seek(Duration position) async {
    sound.settle();
    if (_deck != null) {
      _deck!.seek(position);
      _broadcast();
    } else if (audio.processingState == ProcessingState.idle) {
      await _edit(() => _load(now.value.index, position, preload: false));
      _broadcast();
    } else {
      await audio.seek(position);
    }
    _remember(soon: true);
  }

  @override
  Future<void> skipToNext() async {
    final n = now.value;
    if (n.index + 1 < n.queue.length) return _go(n.index + 1);
    if (n.repeat == Repeat.all && n.queue.isNotEmpty) return _go(0);
  }

  @override
  Future<void> skipToPrevious() async {
    final n = now.value;
    if (position > const Duration(seconds: 3) || n.index == 0) return seek(Duration.zero);
    return _go(n.index - 1);
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    if (index >= 0 && index < now.value.queue.length) await _go(index);
  }

  // --- Android Auto -------------------------------------------------------------

  @override
  Future<List<MediaItem>> getChildren(String parentMediaId, [Map<String, dynamic>? options]) async =>
      await car?.children(parentMediaId) ?? const [];

  @override
  ValueStream<Map<String, dynamic>> subscribeToChildren(String parentMediaId) =>
      car?.watch(parentMediaId) ?? super.subscribeToChildren(parentMediaId);

  @override
  Future<List<MediaItem>> search(String query, [Map<String, dynamic>? extras]) async => await car?.search(query) ?? const [];

  @override
  Future<void> playFromMediaId(String mediaId, [Map<String, dynamic>? extras]) async => car?.play(mediaId);

  @override
  Future<void> playFromSearch(String query, [Map<String, dynamic>? extras]) async => car?.say(query, extras ?? const {});

  @override
  Future<dynamic> customAction(String name, [Map<String, dynamic>? extras]) async => switch (name) {
        'shuffle' => await toggleShuffle(),
        'like' => await car?.like(),
        _ => await super.customAction(name, extras),
      };
}
