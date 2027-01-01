// Music on the phone, the history and the lyrics size, with a pretend Android.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' show UriAudioSource;
import 'package:material_ui/material_ui.dart';
import 'package:grooly/core/models.dart';
import 'package:grooly/main.dart';
import 'package:grooly/player/player.dart';
import 'package:grooly/widgets/cover.dart';

import 'harness.dart';

const music = '/storage/emulated/0/Music';
List<Object?> row(int id, String title, String artist, String album, int albumId, int track, String path, {String? by}) =>
    [id, title, artist, album, albumId, 214000, track, path, 1700000000 + id, 6848000, by];

final rows = [
  row(1, 'River Road', 'Nila Verma', 'Long Summer', 10, 1, '$music/Long Summer/01.mp3'),
  row(2, 'Paper Boats', 'Nila Verma', 'Long Summer', 10, 2, '$music/Long Summer/02.mp3'),
  row(3, 'Clay', 'The Quiet Kilns', 'Ember Season', 11, 2, '$music/Kilns/Clay.flac'),
  row(4, 'wedding dance mix', '<unknown>', 'Download', 12, 0, '/storage/emulated/0/Download/wedding dance mix.mp3'),
  row(5, 'PTT-2026', '<unknown>', 'v', 13, 0, '/storage/emulated/0/WhatsApp/Media/WhatsApp Voice Notes/PTT-2026.opus'),
];

void main() {
  final h = Harness(1990)..hooks();
  var access = 'ask', answer = 'ask', settingsOpened = 0;

  testWidgets(
    'phone music, history and lyrics size',
    (tester) => h.run(tester, () async {
      final r = ui.PictureRecorder();
      Canvas(r)
        ..drawPaint(Paint()..color = const Color(0xFF1F7A6B))
        ..drawCircle(const Offset(200, 90), 70, Paint()..color = const Color(0xFFF2B84B));
      final art = (await (await r.endRecording().toImage(256, 256)).toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      h.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('app.grooly/phone_music'), (c) async {
        switch (c.method) {
          case 'access':
            return access;
          case 'ask':
            if (answer == 'granted') access = answer;
            return answer;
          case 'settings':
            settingsOpened++;
            return true;
          case 'songs':
            return rows;
          case 'cover':
            if (c.arguments['id'] == 4) return false;
            final f = File(c.arguments['path'] as String);
            await f.parent.create(recursive: true);
            await f.writeAsBytes(art);
            return true;
        }
        return null;
      });

      await tester.pumpWidget(RepaintBoundary(key: h.key, child: const Starter()));
      await h.until(find.text('Scan code'), 'Connect');
      final app = await h.signIn();
      await h.press(find.text('Library'), 'Library');
      await h.shot('70-library');
      await h.press(find.text('Phone music'), 'Phone music');
      await h.shot('71-ask');
      answer = 'blocked';
      await h.press(find.text('Allow'), 'Allow');
      await h.press(find.text('Open settings'), 'Open settings');
      expect(settingsOpened, 1);
      // Allowed in Android's settings: coming back to the app is enough.
      access = 'granted';
      app.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await h.until(find.text('River Road'), 'songs');
      expect(find.text('PTT-2026'), findsNothing);
      await h.wait(600);
      expect(find.byType(DrawnCover), findsOneWidget, reason: 'only the file without a cover');
      expect(find.byType(Image), findsNWidgets(3));
      await h.shot('72-songs');
      await h.press(find.text('Albums').hitTestable(), 'Albums');
      await h.shot('73-albums');
      await h.press(find.text('Long Summer'), 'album');
      await h.shot('74-album');
      await h.press(find.text('Paper Boats'), 'song');
      await h.wait(6000);
      final source = app.player.audio.audioSources[app.player.now.value.index] as UriAudioSource;
      expect('${source.uri}', 'content://media/external/audio/media/2');
      expect(app.plays.waiting.value, 0);
      expect(app.history.value.single.track.title, 'Paper Boats');
      await h.press(find.text('Paper Boats').last, 'player');
      expect(find.text('Download'), findsNothing);
      await h.shot('75-playing');
      await h.press(find.text('Lyrics').hitTestable(), 'Lyrics');
      await h.until(find.textContaining('it doesn\'t have this song'), 'no lyrics');
      await h.press(find.byTooltip('Close lyrics'), 'close');
      await h.press(find.byTooltip('More options').last, 'menu');
      await h.shot('76-menu');
      expect(find.text('Add to playlist'), findsNothing);
      await h.press(find.text('Show in folder'), 'folder');
      await h.until(find.textContaining('on this phone'), 'folder page');

      // The server has Clay too, so its lyrics are used.
      final theirs = (await app.api.searchType('Clay', 'tracks')).whereType<Track>().firstWhere((t) => t.title == 'Clay');
      rows[2][5] = theirs.seconds * 1000;
      await app.phone.refresh();
      final clay = app.phone.value.songs.firstWhere((t) => t.title == 'Clay');
      await app.player.playAll([clay], const PlaySource('', 'S', 'S'));
      await app.player.playNext(app.phone.value.songs.first);
      await h.wait(600);
      await h.press(find.text('Clay').last, 'player');
      await h.press(find.text('Lyrics').hitTestable(), 'Lyrics');
      await h.wait(1500);
      await h.shot('77-clay');
      await h.press(find.byTooltip('Lyrics size'), 'size');
      await tester.tapAt(tester.getCenter(find.byType(Slider).last) + const Offset(130, 0));
      await h.wait(500);
      expect(app.settings.value.lyricSize, 40);
      await h.shot('78-size');
      await tester.tapAt(const Offset(200, 200));
      await h.wait(500);
      await h.size(360, 740, text: 1.6);
      await h.shot('79-size-large');
      await h.size(412, 915);
      app.settings.change((s) => s.copyWith(lyricSize: 27));
      await h.press(find.byTooltip('Close lyrics'), 'close');
      await h.press(find.byTooltip('Close player'), 'close');

      // Search finds phone music, with and without the server.
      await h.press(find.text('Search').last, 'Search');
      await tester.enterText(find.byType(TextField), 'nila');
      await h.until(find.text('River Road'), 'phone result');
      await h.shot('80-search');
      app.reachable.value = false;
      await h.wait(900);
      expect(find.text('River Road'), findsOneWidget);
      app.reachable.value = true;

      await h.press(find.text('Library').last, 'Library');
      // The tab comes back on the page it was left at; a second tap goes to its start, without the list.
      await h.press(find.text('Library').last, 'Library');
      expect(find.byTooltip('Clear filter'), findsNothing);
      await h.press(find.text('Home').last, 'Home');

      expect(app.history.value, isNotEmpty);
      final server = (await app.api.albums(0, sort: 'name')).items.first;
      final songs = (await app.api.album(server.id)).tracks;
      final now = DateTime.now();
      app.history.set(const []);
      app.history.add(songs[0], now.subtract(const Duration(days: 30)));
      app.history.add(app.phone.value.songs[3], now.subtract(const Duration(days: 1)));
      app.history.add(songs[1], now.subtract(const Duration(days: 1)));
      app.history.add(app.phone.value.songs[0], now);
      app.history.add(app.phone.value.songs[0], now);
      expect(app.history.value.length, 4);
      await h.press(find.byTooltip('History').hitTestable(), 'History');
      await h.until(find.text('Yesterday'), 'days');
      expect(find.text('Today'), findsOneWidget);
      await h.shot('81-history');
      await h.press(find.byTooltip('More options for River Road').hitTestable(), 'menu');
      await h.press(find.text('Remove from history'), 'remove');
      expect(app.history.value.length, 3);
      await h.press(find.text('Undo'), 'Undo');
      expect(app.history.value.length, 4);
      await h.press(find.byTooltip('History options'), 'options');
      await h.press(find.text('Pause history'), 'pause');
      await h.until(find.text('History is paused'), 'note');
      await h.press(find.text('Resume'), 'resume');
      expect(app.settings.value.history, isTrue);
      await h.press(find.byTooltip('History options'), 'options');
      await h.press(find.text('Clear history'), 'clear');
      await h.press(find.text('Clear'), 'yes');
      expect(app.history.value, isEmpty);
      await h.shot('82-cleared');
      await h.press(find.byTooltip('Back').hitTestable(), 'back');

      await h.press(find.text('Library').last, 'Library');
      await h.press(find.text('Phone music').hitTestable(), 'Phone music');
      await h.press(find.text('Folders').hitTestable(), 'Folders');
      await h.press(find.byTooltip('More options for Download'), 'folder menu');
      await h.shot('83-folder-menu');
      await h.press(find.text('Hide this folder'), 'hide');
      await h.press(find.text('Show 1 hidden folder'), 'show');
      await h.shot('84-folders');
      await h.press(find.text('Songs').hitTestable(), 'Songs');
      expect(find.text('wedding dance mix'), findsNothing);
      await h.press(find.text('Folders').hitTestable(), 'Folders');
      await h.press(find.text('Unhide'), 'unhide');
      expect(app.settings.value.hidden, isEmpty);
    }),
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
