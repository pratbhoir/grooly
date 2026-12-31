import 'package:flutter_test/flutter_test.dart' hide same;
import 'package:grooly/core/song_edit.dart';

SongEdit song({Map<String, EditField> fields = const {}, bool lacks = false, bool covers = true}) => SongEdit(
      fields: {
        for (final k in songFields.keys) k: const EditField(),
        'title': const EditField(value: 'salt 320', from: 'name', file: 'salt 320', base: 'salt 320', plain: 'salt 320'),
        'artist': const EditField(value: 'Mara Voss', from: 'file', file: 'Mara Voss', base: 'Mara Voss', plain: 'Mara Voss'),
        'album': const EditField(value: 'Low Tide', from: 'file', file: 'Low Tide', base: 'Low Tide', plain: 'Low Tide'),
        'genre': const EditField(value: 'Folk', from: 'you', file: 'Pop', base: 'Pop', plain: 'Pop'),
        ...fields,
      },
      lacks: lacks,
      covers: covers,
    );
Hit hit({Map<String, String>? to, bool far = false}) => Hit(
      title: 'Salt',
      group: 'g',
      far: far,
      to: to ?? const {'title': 'Salt', 'artist': 'Mara Voss', 'albumArtist': 'Mara Voss', 'year': '2024', 'genre': 'Indie'},
    );

void main() {
  test('spellings that differ only in case, accents or signs are the same', () {
    expect(same('Beyoncé & Friends', 'beyonce and friends'), isTrue);
    expect(same('Don’t Stop', "Don't stop"), isTrue);
    expect(same('पहली बूंद', 'पहली बूँद'), isFalse);
    expect(same('', '?'), isFalse);
  });

  test('empty and wrong details are ticked, never what a person typed', () {
    final e = song(), l = pairs(e, e.values, const {}, hit(), hasCover: false);
    expect({for (final r in l) r.k: r.note}, {'title': 'only a guess', 'albumArtist': '', 'year': '', 'genre': 'you typed this', 'cover': ''});
    expect(tickedAtFirst(l, hit()), {'title', 'albumArtist', 'year', 'cover'});
    expect(tickedAtFirst(l, hit(far: true)), isEmpty);
  });

  test('a cover of another album is not ticked, and moving a song is said', () {
    final e = song(), other = hit(to: const {'album': 'Rainy Day Mix', 'title': 'Salt'});
    final l = pairs(e, e.values, const {}, other, hasCover: false), t = tickedAtFirst(l, other);
    expect(t, {'title'});
    expect((movesWith(l, t), movesWith(l, {'album'}), coverFits(l, t), coverFits(l, {'album'})), (false, true, false, true));
  });

  test('the box names exactly what goes into the file', () {
    final e = song();
    Map<String, String> now(Map<String, String> m) => {...e.values, ...m};
    expect(toWrite(e, e.values, null), ['genre']);
    expect(toWrite(e, now({'year': '2023', 'lang': 'Hindi'}), const Pic.found('g')), ['year', 'genre', 'lang', 'cover']);
    expect(toWrite(e, now({'genre': 'Pop'}), null), isEmpty);
    expect(toWrite(e, now({'genre': 'Pop'}), const Pic.file()), isEmpty);
    expect(toWrite(song(lacks: true), now({'genre': 'Pop'}), null), ['cover']);
    expect(toWrite(song(lacks: true), now({'genre': 'Pop', 'album': 'Rainy Day Mix'}), null, moved: true), ['album']);
  });

  test('a value that is there anyway takes the correction away', () {
    final e = song();
    expect(toSend(e, {...e.values, 'genre': 'Pop', 'year': '2024'}, {'year'}), {
      'set': {'year': {'value': '2024', 'online': true}},
      'back': ['genre'],
      'all': false,
    });
    expect(toSend(e, {for (final x in e.fields.entries) x.key: x.value.plain}, {}, all: true), {'set': <String, Object>{}, 'back': <String>[], 'all': true});
  });

  test('an album is told by its name and its artist', () {
    final e = song();
    expect(movedTo(e, {...e.values, 'albumArtist': 'mara voss'}), isFalse);
    expect(movedTo(e, {...e.values, 'albumArtist': 'Various Artists'}), isTrue);
    expect(movedTo(e, {...e.values, 'album': 'Rainy Day Mix'}), isTrue);
  });

  test('lengths and lists read well', () {
    expect((lengthNote(1500), lengthNote(-41000), lengthNote(81000)), ('Same length', '41 s shorter', '1 min 21 s longer'));
    expect(inWords(['title', 'year', 'cover']), 'title, year and cover');
    expect(undoneText(const [r'D:\Music\a.mp3']), contains('“a.mp3”'));
  });

  test('an answer with nothing in it is still a form', () {
    final e = SongEdit.of(const {});
    expect((e.values.length, e.waiting.length, e.files.length, toWrite(e, e.values, null).length), (9, 0, 0, 0));
  });
}
