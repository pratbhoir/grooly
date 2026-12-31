/// The shapes the app works with. `answers.dart` makes them from what the server says.
library;

String _s(Object? v) => v == null ? '' : '$v';
int _i(Object? v) => v is num ? v.round() : int.tryParse('$v') ?? 0;
List<Map<String, dynamic>> maps(Object? v) =>
    v is List ? [for (final e in v) if (e is Map) Map<String, dynamic>.from(e)] : [];

class ArtistRef {
  const ArtistRef(this.name, this.id);
  final String name;
  final String id;

  factory ArtistRef.of(Map<String, dynamic> j) => ArtistRef(_s(j['name']), _s(j['id']));
  Map<String, dynamic> toJson() => {'name': name, 'id': id};
}

String joinArtists(List<ArtistRef> a) => a.map((e) => e.name).where((e) => e.isNotEmpty).join(', ');

/// Starts the name of everything that is on the phone and did not come from the server.
const phoneMark = 'phone-';

class Track {
  const Track({
    required this.id,
    required this.title,
    required this.album,
    required this.albumId,
    required this.artists,
    required this.seconds,
    required this.filepath,
    required this.image,
    this.bitrate = 0,
    this.favorite = false,
    this.why = '',
    this.disc = 1,
    this.number = 0,
    this.item = '',
  });

  final String id, title, album, albumId, filepath, image, why;
  final List<ArtistRef> artists;
  final int seconds, bitrate, disc, number;
  final bool favorite;

  /// Its place in the playlist it was read from.
  final String item;

  /// A file on the phone that did not come from the server.
  bool get onPhone => id.startsWith(phoneMark);

  String get artistLine => artists.isEmpty ? 'Unknown artist' : joinArtists(artists);
  Duration get duration => Duration(seconds: seconds);

  /// File type in lower case, such as "flac".
  String get type {
    final name = filepath.split('/').last;
    final dot = name.lastIndexOf('.');
    return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  }

  /// Reads what [toJson] wrote to the phone.
  factory Track.of(Map<String, dynamic> j) => Track(
        id: _s(j['id']),
        title: _s(j['title']),
        album: _s(j['album']),
        albumId: _s(j['albumId']),
        artists: maps(j['artists']).map(ArtistRef.of).toList(),
        seconds: _i(j['seconds']),
        filepath: _s(j['path']),
        image: _s(j['cover']),
        bitrate: _i(j['kbps']),
        favorite: j['liked'] == true,
        disc: j['disc'] == null ? 1 : _i(j['disc']),
        number: _i(j['no']),
      );

  /// This song with the names and numbers of [n]. What belongs to this copy stays: its file, its
  /// place in a list and whether it is a favourite.
  Track named(Track n) => Track(
        id: id,
        title: n.title,
        album: n.album,
        albumId: n.albumId,
        artists: n.artists,
        seconds: seconds,
        filepath: filepath,
        image: n.image,
        bitrate: bitrate,
        favorite: favorite,
        why: why,
        disc: n.disc,
        number: n.number,
        item: item,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'album': album,
        'albumId': albumId,
        'artists': [for (final a in artists) a.toJson()],
        'seconds': seconds,
        'path': filepath,
        'cover': image,
        'kbps': bitrate,
        'liked': favorite,
        'disc': disc,
        'no': number,
      };
}

/// The details of one song or of an album's songs, ready to be changed.
class Editing {
  const Editing(this.ids, this.values, {this.files = const {}, this.mixed = const {}});
  final List<String> ids;
  final Map<String, String> values;

  /// What the file says, where that is known.
  final Map<String, String> files;

  /// The fields in which the songs differ.
  final Set<String> mixed;
}

class Album {
  const Album({
    required this.id,
    required this.title,
    required this.artists,
    required this.image,
    this.year,
    this.seconds = 0,
    this.trackCount = 0,
    this.favorite = false,
  });

  final String id, title, image;
  final List<ArtistRef> artists;
  final int? year;
  final int seconds, trackCount;
  final bool favorite;

  String get artistLine => artists.isEmpty ? 'Unknown artist' : joinArtists(artists);
}

class Artist {
  const Artist({
    required this.id,
    required this.name,
    required this.image,
    this.trackCount = 0,
    this.favorite = false,
  });

  final String id, name, image;
  final int trackCount;
  final bool favorite;
}

class Folder {
  const Folder(this.name, this.path, this.trackCount);
  final String name, path;
  final int trackCount;
}

class Playlist {
  const Playlist({
    required this.id,
    required this.name,
    this.count = 0,
    this.images = const [],
    this.pinned = false,
    this.note = '',
    this.color,
  });

  /// A number, or a name such as "recentlyadded" for lists the server makes by itself.
  final String id;
  final String name;
  final int count;

  /// What a list made by the server is about.
  final String note;

  /// Which colour goes with a list made by the server. Null for all others, and on older servers.
  final int? color;

  /// Up to four album covers.
  final List<String> images;

  final bool pinned;

  bool get editable => int.tryParse(id) != null;
}

class PlaylistPage {
  const PlaylistPage(this.info, this.tracks, {this.waiting = 0});
  final Playlist info;
  final List<Track> tracks;

  /// Songs that were asked for and are not in the library yet.
  final int waiting;
}

/// One row on Home.
class HomeRow {
  const HomeRow(this.id, this.title, this.items);
  final String id, title;

  /// Each is a [Track], [Album], [Artist] or [Playlist].
  final List<Object> items;
}

class AlbumPage {
  const AlbumPage(this.album, this.tracks);
  final Album album;
  final List<Track> tracks;
}

class ArtistPage {
  const ArtistPage(this.artist, this.tracks, this.sections, {this.near = const [], this.photo = ''});
  final Artist artist;
  final List<Track> tracks;
  final Map<String, List<Album>> sections;

  /// Artists often played in the same sitting.
  final List<Artist> near;

  /// Who took the picture, and its licence.
  final String photo;
}

/// Folder paths come with and without a closing slash. This is the form without.
String cleanPath(String p) => p.length > 1 && p.endsWith('/') ? p.substring(0, p.length - 1) : p;

/// What the search for a song's words came to.
class LyricsFind {
  const LyricsFind(this.lyrics, {this.online = false, this.stranger = false, this.music = false});
  final Lyrics? lyrics;

  /// True for a song that has no words.
  final bool music;

  /// True when the server also looked online.
  final bool online;

  /// True for music on the phone that the server does not have.
  final bool stranger;
}

class FolderPage {
  const FolderPage(this.path, this.folders, this.tracks);
  final String path;
  final List<Folder> folders;
  final List<Track> tracks;
}

class TopResults {
  const TopResults(this.top, this.tracks, this.albums, this.artists, {this.instead = ''});

  /// The words the server searched for because it knew nothing by the ones typed.
  final String instead;
  final Object? top;
  final List<Track> tracks;
  final List<Album> albums;
  final List<Artist> artists;
  bool get isEmpty => top == null && tracks.isEmpty && albums.isEmpty && artists.isEmpty;
}

class LyricWord {
  const LyricWord(this.at, this.text);
  final Duration at;
  final String text;
}

class LyricLine {
  const LyricLine(this.at, this.text, [this.words = const []]);
  final Duration at;
  final String text;
  final List<LyricWord> words;
}

class Lyrics {
  const Lyrics(this.lines, {required this.synced, this.letters});
  final List<LyricLine> lines;
  final bool synced;

  /// The same words in English letters, as the server wrote or found them. A version typed
  /// by a person can have other lines at other times.
  final Lyrics? letters;

  bool get isEmpty => lines.every((l) => l.text.trim().isEmpty);

  static Duration _ms(Object? v) => Duration(milliseconds: v is num ? v.round() : 0);

  /// Reads what `readLrc` made. Returns null when there are no words.
  static Lyrics? of(Map<String, dynamic> j) {
    final latin = j['letters'];
    final letters = latin is Map ? of(Map<String, dynamic>.from(latin)) : null;
    final raw = j['lyrics'];
    if (raw is! List || raw.isEmpty) return null;
    final synced = j['synced'] == true;
    if (!synced) {
      final l = Lyrics([for (final e in raw) LyricLine(Duration.zero, _s(e))], synced: false, letters: letters);
      return l.isEmpty ? null : l;
    }
    final lines = [
      for (final e in maps(raw))
        LyricLine(_ms(e['time']), _s(e['text']), [
          for (final w in maps(e['words'])) LyricWord(_ms(w['time']), _s(w['text'])),
        ]),
    ]..sort((a, b) => a.at.compareTo(b.at));
    final l = Lyrics(lines, synced: true, letters: letters);
    return l.isEmpty ? null : l;
  }

  /// Index of the line being sung at [position], or -1 before the first one.
  int lineAt(Duration position) {
    var low = 0, high = lines.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (lines[mid].at <= position) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low - 1;
  }
}

/// "4:12", or "1:02:33" for an hour or more.
String clock(Duration d) {
  final s = d.inSeconds < 0 ? 0 : d.inSeconds;
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, r = (s % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$r' : '$m:$r';
}

/// "34 min", or "1 hr 12 min".
String length(int seconds) {
  final m = (seconds / 60).round();
  if (m < 60) return '$m min';
  return m % 60 == 0 ? '${m ~/ 60} hr' : '${m ~/ 60} hr ${m % 60} min';
}

String plural(int n, String one) => '${_grouped(n)} $one${n == 1 ? '' : 's'}';
String _grouped(int n) => n.toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');

String bytes(int n) {
  if (n >= 1 << 30) return '${(n / (1 << 30)).toStringAsFixed(1)} GB';
  if (n >= 1 << 20) return '${(n / (1 << 20)).round()} MB';
  return '${(n / 1024).ceil()} KB';
}

/// One song of a link or list, compared with the library.
class Wanted {
  Wanted(this.title, this.artist, this.ms, this.song, this.found, {required this.sure, this.album = '', this.video = ''});
  final String title, artist;
  final int ms;

  /// What the link says besides. It helps the server to find the right recording.
  final String album, video;

  /// Left out by the person who asks.
  bool off = false;

  /// Songs in the library that could be it.
  final List<Track> found;

  /// The chosen one, or "0" when it is not in the library.
  String song;

  /// False while several songs fit and nobody has chosen.
  bool sure;

  bool get here => song != '0';

  factory Wanted.of(Map<String, dynamic> j, List<Track> Function(Object?) songs) => Wanted(
        _s(j['title']),
        _s(j['artist']),
        _i(j['ms']),
        _s(j['song']).isEmpty ? '0' : _s(j['song']),
        songs(j['found']),
        sure: j['state'] != 'choose',
        album: _s(j['album']),
        video: _s(j['video']),
      );
  Map<String, dynamic> toJson() => {
        'title': title,
        'artist': artist,
        'ms': ms,
        'song': off ? '0' : song,
        if (album.isNotEmpty) 'album': album,
        if (video.isNotEmpty) 'video': video,
      };
}

/// An album or single of an artist whose link was read. Its own link opens it.
class Release {
  const Release(this.title, this.kind, this.year, this.picture, this.link);

  /// [kind] is Album, Single or EP. [year] may be empty.
  final String title, kind, year, picture, link;
  bool get album => kind == 'Album';

  factory Release.of(Map<String, dynamic> j) =>
      Release(_s(j['title']), _s(j['kind']), _s(j['year']), _s(j['picture']), _s(j['link']));
}

/// What the server read from a link or a list of songs.
class Look {
  const Look(this.name, this.source, this.link, this.songs, this.notes,
      {required this.many, this.artist = false, this.by = '', this.picture = '', this.releases = const [], this.fetches = false, this.follow = false, this.modern = false});
  final String name, source, link;
  final bool many;
  final List<Wanted> songs;
  final List<String> notes;

  /// An artist: the songs are the most played ones, and [releases] holds the albums and singles.
  final bool artist;

  /// Who made the album.
  final String by;

  /// A picture elsewhere, which the server fetches.
  final String picture;
  final List<Release> releases;

  /// The server passes a message on to its owner. Older ones do not.
  final bool modern;

  /// The server downloads songs that are approved.
  final bool fetches;

  /// The server can notice songs added to this playlist later.
  final bool follow;

  factory Look.of(Map<String, dynamic> j, List<Track> Function(Object?) songs) => Look(
        _s(j['name']),
        _s(j['source']),
        _s(j['link']),
        [for (final s in maps(j['songs'])) Wanted.of(s, songs)],
        j['notes'] is List ? [for (final n in j['notes'] as List) _s(n)] : const [],
        many: j['many'] == true,
        artist: _s(j['kind']) == 'artist',
        by: _s(j['by']),
        picture: _s(j['picture']),
        releases: [for (final r in maps(j['releases'])) Release.of(r)],
        fetches: j['fetches'] == true,
        modern: j.containsKey('fetches'),
        follow: j['follow'] == true,
      );
}

/// Music somebody asked the owner of the server for.
class Wish {
  const Wish({
    required this.id,
    required this.by,
    required this.name,
    required this.source,
    required this.state,
    required this.reason,
    required this.playlist,
    required this.at,
    required this.total,
    required this.here,
    required this.covers,
    required this.missing,
    this.full = false,
    this.note = '',
    this.picture = '',
    this.follow = '',
    this.wanted = false,
    this.stopped = false,
    this.tracks = false,
    this.trouble = '',
    this.held = false,
    this.archived = false,
    this.long = false,
    this.checked,
    this.waiting = 0,
    this.files = 0,
    this.look = 0,
    this.left = 0,
    this.fresh = 0,
    this.reported = 0,
  });
  final String id, by, name, source, reason;

  /// The server tells how far each song is. Older servers only say what is missing.
  final bool full;

  /// What the person who asked wrote, and the picture of the link.
  final String note, picture;

  /// auto, ask, or nothing when the playlist is not tracked.
  final String follow;

  /// The person who asked would like it tracked and waits for the owner's answer; the owner switched
  /// tracking off; the server lets the owner decide about it.
  final bool wanted, stopped, tracks;

  /// Why the last look at the playlist did not work.
  final String trouble;

  /// The owner paused it; it was put away; the playlist may go on after what can be read.
  final bool held, archived, long;
  final DateTime? checked;

  /// Songs in the queue, without a file, that a person should decide on, left out, added to the
  /// playlist later, and reported as the wrong ones.
  final int waiting, files, look, left, fresh, reported;

  /// asked, approved, declined or ready.
  final String state;

  /// The playlist made for it, or nothing.
  final String playlist;
  final DateTime at;
  final int total, here;
  final List<String> covers, missing;

  factory Wish.of(Map<String, dynamic> j) => Wish(
        id: _s(j['id']),
        by: _s(j['by']),
        name: _s(j['name']),
        source: _s(j['source']),
        state: _s(j['state']),
        reason: _s(j['reason']),
        playlist: _s(j['playlist']) == '0' ? '' : _s(j['playlist']),
        at: DateTime.fromMillisecondsSinceEpoch(_i(j['created'])),
        total: _i(j['total']),
        here: _i(j['here']),
        covers: j['covers'] is List ? [for (final c in j['covers'] as List) _s(c)] : const [],
        missing: [for (final m in maps(j['missing'])) [_s(m['title']), _s(m['artist'])].where((e) => e.isNotEmpty).join(', ')],
        full: j.containsKey('archived'),
        note: _s(j['note']),
        picture: _s(j['picture']),
        follow: _s(j['follow']),
        wanted: j['wanted'] == true,
        stopped: j['stopped'] == true,
        tracks: j.containsKey('wanted'),
        trouble: _s(j['trouble']),
        held: j['held'] == true,
        archived: _i(j['archived']) > 0,
        long: j['long'] == true,
        checked: _i(j['checked']) > 0 ? DateTime.fromMillisecondsSinceEpoch(_i(j['checked'])) : null,
        waiting: _i(j['waiting']),
        files: _i(j['files']),
        look: _i(j['look']),
        left: _i(j['left']),
        fresh: _i(j['new']),
        reported: _i(j['reported']),
      );
}

/// One line of a "most played" list. [was] is its place in the period before, or 0.
class MostPlayed {
  const MostPlayed(this.id, this.name, this.by, this.cover, this.plays, this.time, this.was);
  final String id, name, by, cover;
  final int plays, was;
  final Duration time;
  factory MostPlayed.of(Map<String, dynamic> j) => MostPlayed(_s(j['id']), _s(j['name']), _s(j['sub']),
      _s(j['cover']) == '0' ? '' : _s(j['cover']), _i(j['plays']), Duration(milliseconds: _i(j['ms'])), _i(j['was']));
}

/// What the listener played in a week, a month, a year or ever.
class Listening {
  const Listening({
    required this.time,
    required this.before,
    required this.compare,
    required this.plays,
    required this.songs,
    required this.fresh,
    required this.unit,
    required this.parts,
    required this.topSongs,
    required this.topArtists,
    required this.topAlbums,
  });
  final Duration time, before;

  /// Whether anything was played in the period before.
  final bool compare;
  final int plays, songs, fresh;

  /// What one bar stands for: day, month or year.
  final String unit;
  final List<({DateTime at, Duration time})> parts;
  final List<MostPlayed> topSongs, topArtists, topAlbums;

  factory Listening.of(Map<String, dynamic> j) {
    List<MostPlayed> top(String k) => maps(j[k]).map(MostPlayed.of).toList();
    return Listening(
      time: Duration(milliseconds: _i(j['ms'])),
      before: Duration(milliseconds: _i(j['before'])),
      compare: j['compare'] == true,
      plays: _i(j['plays']),
      songs: _i(j['songs']),
      fresh: _i(j['new']),
      unit: _s(j['unit']),
      parts: [
        for (final b in maps(j['buckets']))
          (at: DateTime.fromMillisecondsSinceEpoch(_i(b['at'])), time: Duration(milliseconds: _i(b['ms']))),
      ],
      topSongs: top('topSongs'),
      topArtists: top('topArtists'),
      topAlbums: top('topAlbums'),
    );
  }
}
