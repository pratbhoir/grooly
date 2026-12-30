// Old copies of lyrics give way to the server's, and words typed by a person are shown.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:grooly/core/kept_lyrics.dart';
import 'package:grooly/core/models.dart';
import 'package:grooly/main.dart';
import 'package:grooly/player/player.dart';

import 'harness.dart';

Map<String, dynamic> _plain(List<String> lines, [Map<String, dynamic> more = const {}]) =>
    {'lyrics': lines, 'synced': false, ...more};

void main() {
  group('what is kept', () {
    final advert = _plain(['www.example', 'www.example']);
    final long = _plain(['a', 'b', 'c', 'd']);
    const nothing = {'v': 2};
    test('new words and "no words" replace any copy', () {
      final words = _plain(['x'], {'v': 2});
      expect(keptLyrics(words, long), words);
      expect(keptLyrics({'music': true, 'v': 2}, long), {'music': true, 'v': 2});
    });
    test('when nothing is found, only a copy worth having stays', () {
      expect(keptLyrics(nothing, advert), isEmpty);
      expect(keptLyrics(nothing, long), long);
      final timed = {'lyrics': [{'time': 1, 'text': 'a'}], 'synced': true};
      expect(keptLyrics(nothing, timed), timed);
      final short = _plain(['a'], {'v': 2});
      expect(keptLyrics(nothing, short), short);
    });
    test('a song the server no longer has changes nothing', () => expect(keptLyrics(const {}, advert), advert));
  });

  final h = Harness(1993)..hooks();
  testWidgets(
    'words from the server',
    (tester) => h.run(tester, () async {
      await tester.pumpWidget(RepaintBoundary(key: h.key, child: const Starter()));
      await h.until(find.text('Scan code'), 'Connect');
      final app = await h.signIn();
      final orion = (await app.api.searchType('Orion', 'tracks')).whereType<Track>().first;
      final kept = 'cache/lyrics_${orion.id}.json';
      await app.disk.write(kept, _plain(['www.example', 'www.example']));
      // The copy comes first, the server's words after it.
      final given = await app.findLyrics(orion).toList();
      expect(given.length, 2);
      expect(given.last.lyrics!.synced, isTrue);
      expect(given.last.lyrics!.letters!.lines.length, given.last.lyrics!.lines.length + 1);
      // Nothing new the next time, so nothing is swapped.
      expect((await app.findLyrics(orion).toList()).length, 1);

      // An advert is dropped when the server has nothing for the song.
      final pole = (await app.api.searchType('Pole Star', 'tracks')).whereType<Track>().first;
      await app.disk.write('cache/lyrics_${pole.id}.json', _plain(['www.example', 'www.example']));
      final none = (await app.findLyrics(pole).toList()).last;
      expect(none.lyrics, isNull);
      expect(none.music, isTrue);

      app.settings.change((s) => s.copyWith(letters: false));
      await app.player.playAll([orion], const PlaySource('', 'Songs', 'Songs'));
      await h.until(find.byTooltip('Pause'), 'mini player');
      await h.press(find.text('Orion').last, 'player');
      await h.press(find.text('Lyrics').hitTestable(), 'Lyrics');
      await h.until(find.text('دریا کے پار ایک گھر ہے'), 'Urdu');
      expect(tester.widget<Text>(find.text('دریا کے پار ایک گھر ہے')).textDirection, TextDirection.rtl);
      await h.shot('90-urdu');
      // Four lines in place of three must not upset the list.
      await h.press(find.text('Abc'), 'Abc');
      await h.until(find.text('Raat bhar charaagh jalta hai'), 'typed letters');
      expect(tester.widget<Text>(find.text('(Intro)')).textDirection, TextDirection.ltr);
      await h.shot('91-urdu-letters');
      await h.press(find.text('Abc'), 'Abc');
      await h.until(find.text('رات بھر چراغ جلتا ہے'), 'Urdu again');

      await app.player.playAll([pole], const PlaySource('', 'Songs', 'Songs'));
      await h.until(find.text('This song has no words'), 'music');
      await h.shot('92-no-words');
    }),
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
