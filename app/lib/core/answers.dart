/// Turns the server's answers into the shapes the app uses.
library;

import 'models.dart';

/// Lists the server makes by itself, such as "Top 50", are shown as playlists with this
/// in front of their name.
const autoMark = 'auto:';

/// Folder names with "/" between them, also from a Windows server. It takes them back like this.
String slashes(String p) => p.startsWith(RegExp(r'[A-Za-z]:\\|\\\\')) ? p.replaceAll('\\', '/') : p;

/// "D:" alone means something else to Windows than "D:/".
String folderQuery(String p) => RegExp(r'^[A-Za-z]:$').hasMatch(p) ? '$p/' : p;

/// "0" stands for nothing.
String coverId(Object? v) => text(v) == '0' ? '' : text(v);

List<ArtistRef> readBy(Map<String, dynamic> j) =>
    text(j['artist']).isEmpty ? const [] : [ArtistRef(text(j['artist']), coverId(j['artistId']))];

Track readSong(Map<String, dynamic> j, {String item = ''}) => Track(
      id: text(j['id']),
      title: text(j['title']),
      album: text(j['album']),
      albumId: text(j['albumId']),
      artists: readBy(j),
      seconds: (whole(j['ms']) / 1000).round(),
      filepath: slashes(text(j['path'])),
      image: coverId(j['albumId']),
      bitrate: whole(j['kbps']),
      favorite: j['liked'] == true,
      why: text(j['why']),
      disc: whole(j['disc']),
      number: whole(j['no']),
      item: item,
    );

/// Songs whose file is gone right now cannot play, so they are left out.
List<Track> readSongs(Object? v) => [for (final j in maps(v)) if (j['playable'] != false) readSong(j)];

Album readAlbum(Map<String, dynamic> j, {int seconds = 0}) => Album(
      id: text(j['id']),
      title: text(j['name']),
      artists: readBy(j),
      image: coverId(j['id']),
      year: whole(j['year']) > 0 ? whole(j['year']) : null,
      seconds: seconds,
      trackCount: whole(j['songs']),
      favorite: j['liked'] == true,
    );

Artist readArtist(Map<String, dynamic> j) =>
    Artist(id: text(j['id']), name: text(j['name']), image: whole(j['picture']) > 0 ? 'artists/${text(j['id'])}?v=${whole(j['picture'])}' : coverId(j['cover']), trackCount: whole(j['songs']), favorite: j['liked'] == true);

/// The covers named in an answer.
List<String> coversOf(Map<String, dynamic> j) =>
    j['covers'] is List ? [for (final c in j['covers'] as List) if (coverId(c).isNotEmpty) text(c)] : const [];

Playlist readList(Map<String, dynamic> j) => Playlist(
      id: text(j['id']),
      name: text(j['name']),
      count: whole(j['songs']),
      images: coversOf(j),
      pinned: j['pinned'] == true,
    );

Playlist readAuto(Map<String, dynamic> j) => Playlist(
      id: '$autoMark${text(j['key'])}',
      name: text(j['title']),
      note: text(j['sub']),
      count: whole(j['count']),
      images: coversOf(j),
      color: j['color'] is num ? whole(j['color']) : null,
    );

/// Turns the text of an .lrc file into the lines the lyrics page shows, in the shape in
/// which lyrics are kept on the phone.
Map<String, dynamic> readLrc(String lrc, {required bool timed}) {
  if (lrc.trim().isEmpty) return const {};
  if (!timed) return {'lyrics': [for (final l in lrc.trim().split('\n')) l.trim()], 'synced': false};
  final stamp = RegExp(r'\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]');
  final word = RegExp(r'<(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?>([^<]*)');
  final shift = int.tryParse(RegExp(r'\[offset:\s*([+-]?\d+)\s*\]', caseSensitive: false).firstMatch(lrc)?[1] ?? '') ?? 0;
  int ms(Match m) {
    final t = int.parse(m[1]!) * 60000 + int.parse(m[2]!) * 1000 + int.parse((m[3] ?? '').padRight(3, '0')) - shift;
    return t < 0 ? 0 : t;
  }

  final lines = <Map<String, dynamic>>[];
  for (final l in lrc.split('\n')) {
    final times = stamp.allMatches(l).toList();
    if (times.isEmpty) continue;
    final rest = l.replaceAll(RegExp(r'\[[^\]]*\]'), '');
    // Words with their own times only make sense where the line is sung once.
    final words = times.length == 1 ? word.allMatches(rest).toList() : const <RegExpMatch>[];
    for (final t in times) {
      lines.add({
        'time': ms(t),
        'text': rest.replaceAll(RegExp(r'<\d{1,3}:\d{2}(?:[.:]\d{1,3})?>'), '').replaceAll(RegExp(r'\s+'), ' ').trim(),
        if (words.isNotEmpty) 'words': [for (final w in words) if (w[4]!.trim().isNotEmpty) {'time': ms(w), 'text': w[4]}],
      });
    }
  }
  return {'lyrics': lines, 'synced': true};
}

/// Anything as text, and nothing as "".
String text(Object? v) => v == null ? '' : '$v';

/// Anything as a whole number, and what is none as 0.
int whole(Object? v) => v is num ? v.round() : int.tryParse('$v') ?? 0;
