/// The rules behind the form for one song: what differs, what is ticked, and what goes into the
/// file. The web page has the same ones in editing.ts.
library;

import 'dart:typed_data';

import 'answers.dart';
import 'models.dart';

const songFields = {
  'title': 'Title',
  'artist': 'Artists',
  'album': 'Album',
  'albumArtist': 'Album artist',
  'year': 'Year',
  'no': 'Track',
  'disc': 'Disc',
  'genre': 'Genre',
  'lang': 'Language',
};

/// Made up by Grooly, not in the file.
const guessedFrom = {'name', 'artist', 'folder', 'script'};

String listed(List<String> l) => l.length < 2 ? l.join() : '${l.sublist(0, l.length - 1).join(', ')} and ${l.last}';

/// Fields in the middle of a sentence.
String inWords(Iterable<String> keys) => listed([for (final k in keys) (songFields[k] ?? 'Cover').toLowerCase()]);

String fileName(String path) => path.split(RegExp(r'[\\/]')).last;

class EditField {
  const EditField({this.value = '', this.from = '', this.file = '', this.base = '', this.plain = ''});
  EditField.of(Map<String, dynamic> j)
      : this(value: text(j['value']), from: text(j['from']), file: text(j['file']), base: text(j['base']), plain: text(j['plain']));

  /// [file] is what the file says, [base] what is shown without the correction, and [plain] what
  /// the file or its name gives by itself.
  final String value, from, file, base, plain;
}

class EditFile {
  const EditFile({required this.path, this.problem = '', this.locked = false, this.width = 0, this.height = 0});
  EditFile.of(Map<String, dynamic> j)
      : this(path: text(j['path']), problem: text(j['problem']), locked: j['locked'] == true, width: whole(j['width']), height: whole(j['height']));
  final String path;

  /// Why Grooly cannot write to it, or nothing. [locked] means that the folder can be opened up.
  final String problem;
  final bool locked;
  final int width, height;
}

/// How writing to one file went.
class FileResult {
  const FileResult(this.path, this.saved, this.problem);
  FileResult.of(Map<String, dynamic> j) : this(text(j['path']), j['saved'] == true, text(j['problem']));
  final String path, problem;
  final bool saved;
}

class SongEdit {
  const SongEdit({
    required this.fields,
    this.version = '',
    this.albumId = '',
    this.albumSongs = 1,
    this.last = '',
    this.files = const [],
    this.cover = '',
    this.lacks = false,
    this.query = '',
    this.online = false,
    this.covers = false,
    this.apple = false,
  });

  factory SongEdit.of(Map<String, dynamic> j) {
    final fields = j['fields'] is Map ? j['fields'] as Map : const {};
    return SongEdit(
      fields: {
        for (final k in songFields.keys)
          k: fields[k] is Map ? EditField.of(Map<String, dynamic>.from(fields[k] as Map)) : const EditField(),
      },
      version: text(j['version']),
      albumId: text(j['albumId']),
      albumSongs: whole(j['albumSongs']),
      last: j['last'] is Map ? text((j['last'] as Map)['id']) : '',
      files: maps(j['files']).map(EditFile.of).toList(),
      cover: text(j['cover']),
      lacks: j['lacks'] == true,
      query: text(j['query']),
      online: j['online'] == true,
      covers: j['covers'] == true,
      apple: j['apple'] == true,
    );
  }

  final Map<String, EditField> fields;
  final String version, albumId, query;
  final int albumSongs;

  /// The newest change to this song alone, which can be undone.
  final String last;
  final List<EditFile> files;

  /// Where the cover is from: file, online, chosen or nothing.
  final String cover;

  /// Grooly shows a cover that the file does not have. [online] and [covers] say what may be looked up.
  final bool lacks, online, covers, apple;

  SongEdit copyWith({List<EditFile>? files, bool? online, bool? covers}) => SongEdit(
        fields: fields,
        version: version,
        albumId: albumId,
        albumSongs: albumSongs,
        last: last,
        files: files ?? this.files,
        cover: cover,
        lacks: lacks,
        query: query,
        online: online ?? this.online,
        covers: covers ?? this.covers,
        apple: apple,
      );

  Map<String, String> get values => {for (final MapEntry(:key, :value) in fields.entries) key: value.value};

  /// What Grooly shows and the file does not say yet.
  List<String> get waiting => [
        for (final MapEntry(:key, value: f) in fields.entries)
          if ((f.from == 'you' || f.from == 'online') && f.value != f.file) key,
        if (lacks) 'cover',
      ];
}

/// A song found online that could be this one.
class Hit {
  const Hit({
    required this.title,
    this.artists = const [],
    this.album = '',
    this.year = 0,
    this.group = '',
    this.kind = '',
    this.sources = const [],
    this.off = 0,
    this.to = const {},
    this.far = false,
  });
  Hit.of(Map<String, dynamic> j)
      : this(
          title: text(j['title']),
          artists: _texts(j['artists']),
          album: text(j['album']),
          year: whole(j['year']),
          group: text(j['group']),
          kind: text(j['kind']),
          sources: _texts(j['sources']),
          off: whole(j['off']),
          to: j['to'] is Map ? {for (final MapEntry(:key, :value) in (j['to'] as Map).entries) '$key': text(value)} : const {},
          far: j['far'] == true,
        );
  final String title, album, kind;

  /// Names its cover, where there may be one.
  final String group;
  final List<String> artists, sources;
  final int year;

  /// How much longer it is, in milliseconds. [far] is too much to be the same recording.
  final int off;
  final bool far;

  /// What it would put into each field.
  final Map<String, String> to;
}

List<String> _texts(Object? v) => v is List ? [for (final x in v) text(x)] : const [];

class CoverHit {
  const CoverHit(this.id, this.title, this.artist, this.year);
  CoverHit.of(Map<String, dynamic> j) : this(text(j['id']), text(j['title']), text(j['artist']), whole(j['year']));
  final String id, title, artist;
  final int year;
}

/// A cover that was chosen but not saved.
class Pic {
  const Pic.found(this.from) : picture = '', bytes = null;
  const Pic.sent(this.picture, this.bytes) : from = '';

  /// The file's own cover again, or none.
  const Pic.file() : from = '', picture = '', bytes = null;
  final String from, picture;
  final Uint8List? bytes;
  bool get ofFile => from.isEmpty && picture.isEmpty;
}

/// What came of saving. It is shown on the page with the details.
class SaveNote {
  const SaveNote(this.song, this.text, this.change, this.failed);
  final String song, text, change;
  final List<FileResult> failed;
}

// Two spellings that differ only in case, accents or signs are the same.
const _marked = 'àáâãäåāăąçćĉċčďèéêëēĕėęěĝğġģĥìíîïĩīĭįıĵķĺļľñńņňòóôõöōŏőŕŗřśŝşšţťùúûüũūŭůűųŵýÿŷźżž';
const _bare = 'aaaaaaaaacccccdeeeeeeeeegggghiiiiiiiiijklllnnnnoooooooorrrssssttuuuuuuuuuuwyyyzzz';
String _plain(String s) => s
    .toLowerCase()
    .replaceAll('&', ' and ')
    .replaceAll(RegExp('[\u0300-\u036f]'), '')
    .split('')
    .map((c) => switch (_marked.indexOf(c)) { -1 => c, final i => _bare[i] })
    .join()
    .replaceAll(RegExp(r'[^\p{L}\p{N}\p{M}]', unicode: true), '');
bool same(String a, String b) => a.trim() == b.trim() || (_plain(a).isNotEmpty && _plain(a) == _plain(b));

String _at(Map<String, String> now, String k) => (now[k] ?? '').trim();

List<String> changedIn(SongEdit e, Map<String, String> now) =>
    [for (final k in songFields.keys) if (_at(now, k) != e.fields[k]!.value) k];

String inFile(SongEdit e, String k) => e.fields[k]!.from == 'name' ? '' : e.fields[k]!.file;

/// What a save into the file writes: what was typed or taken, now or earlier, and is not there yet.
/// With [all] the form was put back to what the file says. A song that [moved] has the cover of its new album.
List<String> toWrite(SongEdit e, Map<String, String> now, Pic? cover, {bool all = false, bool moved = false}) => [
      for (final k in songFields.keys)
        if (_at(now, k) != inFile(e, k) &&
            switch (e.fields[k]!) {
              final f when all => _at(now, k) != f.plain,
              final f when _at(now, k) != f.value => _at(now, k) != f.base,
              final f => f.from == 'you' || f.from == 'online',
            })
          k,
      if (cover != null ? !cover.ofFile : e.lacks && !moved) 'cover',
    ];

/// What is sent. A value that is shown without a correction anyway takes the correction away.
Map<String, Object> toSend(SongEdit e, Map<String, String> now, Set<String> online, {bool all = false}) {
  final set = <String, Object>{}, back = <String>[];
  for (final k in songFields.keys) {
    final v = _at(now, k), f = e.fields[k]!;
    final value = {'value': v, 'online': online.contains(k) && v.isNotEmpty};
    if (all) {
      if (v != f.plain) set[k] = value;
    } else if (v == f.value) {
      continue;
    } else if (v == f.base && (f.from == 'you' || f.from == 'online')) {
      back.add(k);
    } else {
      set[k] = value;
    }
  }
  return {'set': set, 'back': back, 'all': all};
}

/// One detail, as it is and as it was found.
class Pair {
  const Pair(this.k, {this.was = '', this.to = '', this.blank = false, this.note = ''});
  final String k, was, to, note;

  /// There is nothing yet, or only a guess.
  final bool blank;
}

/// [before] is the form without anything found online, [how] says where changed values came from.
List<Pair> pairs(SongEdit e, Map<String, String> before, Map<String, String> how, Hit hit, {required bool hasCover}) => [
      for (final k in songFields.keys)
        if ((_at(hit.to, k), _at(before, k), e.fields[k]!) case (final to, final was, final f) when to.isNotEmpty && !same(to, was))
          () {
            final kept = was == f.value;
            final blank = was.isEmpty ||
                (kept && (f.from == 'name' || (k == 'genre' && f.from == 'artist'))) ||
                (k == 'artist' && was == 'Unknown artist');
            return Pair(k, was: was, to: to, blank: blank, note: kept ? (f.from == 'you' ? 'you typed this' : blank && was.isNotEmpty ? 'only a guess' : '') : how[k] ?? '');
          }(),
      if (hit.group.isNotEmpty && e.covers)
        Pair('cover', was: hasCover ? 'your cover' : '', to: 'new', blank: !hasCover, note: how['cover'] ?? (hasCover && e.cover == 'chosen' ? 'chosen by you' : '')),
    ];

/// An album is told by its name and its artist. An album artist that was empty and is now the singer moves nothing.
bool movedTo(SongEdit e, Map<String, String> now) {
  String by(String artist, String singer) => artist.trim().isEmpty ? singer.split(';').first.trim() : artist.trim();
  return _at(now, 'album') != e.fields['album']!.value ||
      !same(by(_at(now, 'albumArtist'), _at(now, 'artist')), by(e.fields['albumArtist']!.value, e.fields['artist']!.value));
}

/// The cover belongs to the album that the song will show.
bool coverFits(List<Pair> l, Set<String> ticks) => !l.any((r) => r.k == 'album') || ticks.contains('album');

/// What is ticked at first: what is empty, and what is usually right. Never what a person typed.
Set<String> tickedAtFirst(List<Pair> l, Hit hit) {
  if (hit.far) return {};
  final t = {
    for (final r in l)
      if (r.blank || (r.note.isEmpty && const {'title', 'artist', 'year', 'genre'}.contains(r.k))) r.k,
  };
  if (!coverFits(l, t)) t.remove('cover');
  return t;
}

/// Whether these ticks put the song on another album.
bool movesWith(List<Pair> l, Set<String> ticks) =>
    l.any((r) => (r.k == 'album' || r.k == 'albumArtist') && ticks.contains(r.k) && r.was.isNotEmpty);

/// What another window changed while this one was open.
List<String> newsIn(SongEdit old, SongEdit e) =>
    [for (final k in songFields.keys) if (old.fields[k]!.value != e.fields[k]!.value) k];

String lengthNote(int off) {
  final s = (off.abs() / 1000).round();
  return s <= 2 ? 'Same length' : '${s >= 60 ? '${s ~/ 60} min ${s % 60}' : s} s ${off > 0 ? 'longer' : 'shorter'}';
}

/// What is said after Undo. [left] are files that another program changed since.
String undoneText(List<String> left) => left.isEmpty
    ? 'Undone'
    : 'Undone, but another program changed ${left.length == 1 ? '“${fileName(left.first)}”' : '${left.length} files'} since, so what it changed was left as it is';
