import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'disk.dart';
import 'models.dart';

/// Whether Android lets the app read music files. [blocked] means Android no longer
/// asks, so only its settings can change it. [unknown] is a start without the app's page.
enum PhoneAccess { unknown, ask, blocked, granted }

@immutable
class PhoneState {
  const PhoneState({this.access = PhoneAccess.unknown, this.songs = const [], this.albumArtists = const {}, this.read = false, this.error});
  final PhoneAccess access;

  /// Newest first.
  final List<Track> songs;

  /// Named in the files, by album id.
  final Map<String, String> albumArtists;

  /// True once the songs have been read.
  final bool read;
  final String? error;
}

/// Music files that are on the phone anyway, outside this app. They are only read:
/// never changed, never sent to the server, and not counted by it.
class PhoneMusic extends ValueNotifier<PhoneState> {
  PhoneMusic(this._disk) : super(const PhoneState());
  final Disk _disk;
  static const _channel = MethodChannel('app.grooly/phone_music');

  Future<void> open() async {
    final dir = Directory(p.join(_disk.root.path, 'phone_covers'));
    try {
      if (await dir.exists()) {
        await for (final f in dir.list()) {
          if (f is File && p.extension(f.path) == '.jpg') _covers.add(p.basenameWithoutExtension(f.path));
        }
      }
    } on FileSystemException {
      // Covers are read from the songs again.
    }
    unawaited(refresh());
  }

  Future<void>? _busy;

  /// Reads the songs again. Runs whenever the app is opened, so new files appear.
  Future<void> refresh() => _busy ??= _refresh().whenComplete(() => _busy = null);

  Future<void> _refresh() async {
    try {
      if (await _channel.invokeMethod<String>('access') != 'granted') {
        value = PhoneState(access: value.access == PhoneAccess.blocked ? PhoneAccess.blocked : PhoneAccess.ask);
        return;
      }
      if (value.access != PhoneAccess.granted) value = const PhoneState(access: PhoneAccess.granted);
      final rows = await _channel.invokeListMethod<List<Object?>>('songs') ?? const [];
      final (songs, artists) = await compute(readPhoneSongs, rows);
      value = PhoneState(access: PhoneAccess.granted, songs: songs, albumArtists: artists, read: true);
      if (songs.isNotEmpty) await _tidy({for (final t in songs) t.image});
    } on MissingPluginException {
      // Started by a headset button, without the page that reads music.
    } on PlatformException catch (e) {
      value = PhoneState(
          access: value.access, songs: value.songs, albumArtists: value.albumArtists, read: true, error: e.message ?? e.code);
    }
  }

  /// Shows Android's question, or its settings page when it no longer asks.
  Future<void> allow() async {
    if (value.access == PhoneAccess.blocked) {
      await _channel.invokeMethod<bool>('settings');
      return;
    }
    final answer = await _channel.invokeMethod<String>('ask');
    if (answer == 'granted') return refresh();
    value = PhoneState(access: answer == 'blocked' ? PhoneAccess.blocked : PhoneAccess.ask);
  }

  // --- Covers ---------------------------------------------------------------

  final _covers = <String>{}, _bare = <String>{};
  final _reading = <String, Future<File?>>{};
  File _file(String image) => _disk.file(p.join('phone_covers', '$image.jpg'));

  /// The cover if it has been read from the song before.
  File? coverFor(String image) => _covers.contains(image) ? _file(image) : null;

  /// Reads the cover out of the song and keeps a copy. Null when it has none.
  Future<File?> cover(String image) async {
    if (_covers.contains(image)) return _file(image);
    if (_bare.contains(image)) return null;
    return _reading[image] ??= _read(image).whenComplete(() {
      // Not an arrow: that would hand back this very future and wait for itself.
      _reading.remove(image);
    });
  }

  Future<File?> _read(String image) async {
    final id = int.tryParse(image.substring(phoneMark.length).split('_').first);
    if (id == null) return null;
    final file = _file(image);
    try {
      if (await _channel.invokeMethod<bool>('cover', {'id': id, 'path': file.path}) ?? false) {
        _covers.add(image);
        return file;
      }
      _bare.add(image);
    } on PlatformException {
      _bare.add(image);
    } on MissingPluginException {
      // Asked again once the app is open.
    }
    return null;
  }

  /// Removes covers of songs that are gone or have changed.
  Future<void> _tidy(Set<String> used) async {
    for (final c in _covers.difference(used)) {
      _covers.remove(c);
      try {
        await _file(c).delete();
      } on FileSystemException {
        // Gone already, or still showing.
      }
    }
  }
}

/// Recorders, calls and messages also store sound, and nobody wants to shuffle into it.
final _notMusic = RegExp(
  r'/(whatsapp voice notes|voice ?notes?|voice recorder|(sound |call |voice )?recordings?|callrecord\w*|ringtones|notifications|alarms)/',
  caseSensitive: false,
);

/// Turns Android's rows into songs, with the album artists named in the files.
(List<Track>, Map<String, String>) readPhoneSongs(List<List<Object?>> rows) {
  final songs = <Track>[], artists = <String, String>{}, covers = <String, String>{};
  for (final r in rows) {
    String text(int i) => i < r.length && r[i] is String ? (r[i]! as String).trim() : '';
    int number(int i) => i < r.length && r[i] is int ? r[i]! as int : 0;
    final path = text(7);
    if (_notMusic.hasMatch(path)) continue;
    String known(int i) => text(i) == '<unknown>' ? '' : text(i);

    final file = path.split('/').last;
    final folder = parentFolder(path).split('/').last;
    final album = '$phoneMark${number(4)}', own = '$phoneMark${number(0)}_${number(8)}';
    // Without an album in the file Android uses the folder's name, and songs that merely
    // share a folder must not share a cover.
    final loose = known(3).isEmpty || known(3) == folder;
    final artist = known(2), ms = number(5), track = number(6);
    if (known(10).isNotEmpty) artists[album] ??= known(10);
    songs.add(Track(
      id: '$phoneMark${number(0)}',
      title: text(1).isNotEmpty ? text(1) : file.contains('.') ? file.substring(0, file.lastIndexOf('.')) : file,
      album: known(3).isEmpty ? 'Unknown album' : known(3),
      albumId: album,
      artists: artist.isEmpty ? const [] : [ArtistRef(artist, '$phoneMark${artist.toLowerCase()}')],
      seconds: (ms / 1000).round(),
      filepath: path,
      image: loose ? own : covers[album] ??= own,
      bitrate: ms > 0 ? (number(9) * 8 / ms).round() : 0,
      // Android stores disc 2, song 5 as 2005.
      disc: track >= 1000 ? track ~/ 1000 : 1,
      number: track % 1000,
    ));
  }
  return (songs, artists);
}

String parentFolder(String path) {
  final cut = path.lastIndexOf('/');
  return cut <= 0 ? '' : path.substring(0, cut);
}

List<Track> searchPhone(List<Track> songs, String q) {
  final words = q.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
  final found = [
    for (final t in songs)
      if (words.every('${t.title} ${t.artistLine} ${t.album}'.toLowerCase().contains)) t,
  ];
  // Titles first, in the order they were in.
  bool named(Track t) => words.every(t.title.toLowerCase().contains);
  return [...found.where(named), ...found.where((t) => !named(t))];
}

List<Album> phoneAlbums(List<Track> songs, Map<String, String> albumArtists) {
  final groups = <String, List<Track>>{};
  for (final t in songs) {
    (groups[t.albumId] ??= []).add(t);
  }
  return [
    for (final MapEntry(key: id, value: tracks) in groups.entries)
      Album(
        id: id,
        title: tracks.first.album,
        artists: _artistsOf(tracks, albumArtists[id]),
        image: tracks.first.image,
        seconds: tracks.fold(0, (n, t) => n + t.seconds),
        trackCount: tracks.length,
      ),
  ]..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
}

List<ArtistRef> _artistsOf(List<Track> tracks, String? named) {
  if (named != null) return [ArtistRef(named, '$phoneMark${named.toLowerCase()}')];
  final all = {for (final t in tracks) t.artistLine: t.artists};
  return all.length == 1 ? all.values.first : const [ArtistRef('Various artists', '')];
}

List<Artist> phoneArtists(List<Track> songs) {
  final count = <String, int>{}, names = <String, String>{};
  for (final a in songs.expand((t) => t.artists)) {
    names[a.id] ??= a.name;
    count[a.id] = (count[a.id] ?? 0) + 1;
  }
  return [for (final e in names.entries) Artist(id: e.key, name: e.value, image: '', trackCount: count[e.key]!)]
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

List<Folder> phoneFolders(List<Track> songs) {
  final count = <String, int>{};
  for (final t in songs) {
    count.update(parentFolder(t.filepath), (n) => n + 1, ifAbsent: () => 1);
  }
  return [for (final e in count.entries) Folder(e.key.split('/').last, e.key, e.value)]
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

/// The same recording among [others], so a song on the phone can use its lyrics.
Track? twinOf(Track t, Iterable<Track> others) {
  String plain(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), '')
      .replaceAll(RegExp(r'[^\p{L}\p{M}\p{N}]', unicode: true), '');
  final title = plain(t.title), artist = plain(t.artistLine);
  if (title.isEmpty) return null;
  for (final o in others) {
    if (o.onPhone || plain(o.title) != title || (o.seconds - t.seconds).abs() > 3) continue;
    if (t.artists.isEmpty || o.artists.any((a) => plain(a.name).isNotEmpty && (artist.contains(plain(a.name)) || plain(a.name).contains(artist)))) {
      return o;
    }
  }
  return null;
}
