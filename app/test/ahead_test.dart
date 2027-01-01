// The next songs of the queue and the last ones stay on the phone, so music goes on without a network.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:just_audio/just_audio.dart' show UriAudioSource;
import 'package:material_ui/material_ui.dart';
import 'package:grooly/core/models.dart';
import 'package:grooly/core/quality.dart';
import 'package:grooly/main.dart';
import 'package:grooly/player/ahead.dart';
import 'package:grooly/player/player.dart';

import 'harness.dart';

Track _song(String id, {int kbps = 320, int seconds = 200, String type = 'mp3'}) => Track(
    id: id, title: id, album: '', albumId: '', artists: const [], seconds: seconds, filepath: '/m/$id.$type', image: '', bitrate: kbps);

void main() {
  test('which songs come next', () {
    final q = [for (final (i, id) in ['a', 'b', 'c', 'b', 'd'].indexed) Entry(i, _song(id))];
    List<String> ids(int index, int count, {Repeat repeat = Repeat.off}) =>
        [for (final t in Ahead.next(NowPlaying(queue: q, index: index, repeat: repeat), count)) t.id];
    expect(ids(0, 3), ['b', 'c', 'd']); // a song that comes twice is one file
    expect(ids(0, 2), ['b', 'c']);
    expect(ids(4, 3), isEmpty);
    expect(ids(4, 3, repeat: Repeat.all), ['a', 'b', 'c']);
    expect(ids(3, 10, repeat: Repeat.all), ['d', 'a', 'c']);
    expect(Ahead.next(const NowPlaying(), 3), isEmpty);
  });

  test('leaves room on the phone', () {
    const gb = 1 << 30, mb = 1 << 20;
    expect(Ahead.room(null, 0), gb); // Android did not say
    expect(Ahead.room(20 * gb, 0), gb);
    expect(Ahead.room(gb, 0), 524 * mb);
    expect(Ahead.room(700 * mb, 324 * mb), 524 * mb); // what is kept already counts as room
    expect(Ahead.room(400 * mb, 60 * mb), 0);
    expect(Ahead.guess(_song('a', kbps: 0), Quality.original), 240 * 320 * 125);
    expect(Ahead.guess(_song('a'), Quality.normal), 200 * 128 * 125);
  });

  final h = Harness(2006)..hooks();
  testWidgets(
    'the queue plays on without a network',
    (tester) => h.run(tester, () async {
      Ahead.patience = const Duration(milliseconds: 600);
      int? space; // of the phone, without what is kept
      await tester.pumpWidget(RepaintBoundary(key: h.key, child: const Starter()));
      await h.signIn();
      final app = h.app, ahead = app.ahead, player = app.player;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('app.grooly/storage'), (_) async => space == null ? null : space - ahead.used);
      final songs = [for (final t in await app.api.folderTracks('/music')) if (!t.filepath.endsWith('.flac')) t];
      expect(songs.length, greaterThan(18));
      final all = songs.take(18).toList();
      const source = PlaySource('folder:/music', 'folder', 'music');

      Future<void> until(bool Function() ok, String what) async {
        for (var i = 0; i < 120; i++) {
          if (ok()) return;
          await h.wait(100);
        }
        fail('$what. Kept: ${ahead.value.keys.toList()}, playing ${player.now.value.index}');
      }

      Future<List<String>> asked() async => [
            for (final l in ((await h.demo('/demo/log'))! as Map)['requests'] as List)
              if ('$l'.contains('/audio')) RegExp(r'songs/(\d+)/audio').firstMatch('$l')!.group(1)!,
          ];
      Set<String> ids(int from, int to) => {for (final t in all.sublist(from, to)) t.id};
      Uri at(int i) => (player.audio.audioSources[i] as UriAudioSource).uri;
      void right() {
        // Every file is there, whole, and nothing else is.
        final dir = Directory('${h.dir.path}/ahead');
        final names = {
          for (final f in dir.listSync()) if (!f.path.contains('cover-') && !f.path.endsWith('part')) f.uri.pathSegments.last,
        };
        expect(names, {for (final k in ahead.value.values) k.name});
        for (final k in ahead.value.values) {
          expect(ahead.fileFor(k.track.id)!.lengthSync(), k.size);
        }
        // The queue points to the files, but for the song that plays.
        expect(player.audio.audioSources.length, player.now.value.queue.length);
        for (final (i, e) in player.now.value.queue.indexed) {
          if (i != player.now.value.index) expect(at(i).isScheme('file'), ahead.has(e.track.id), reason: 'song $i');
        }
      }

      // Skipping through songs fetches nothing.
      await player.playAll(all, source);
      for (var i = 0; i < 4; i++) {
        await h.wait(250);
        await player.skipToNext();
      }
      expect(ahead.value, isEmpty);
      expect(await asked(), isEmpty);
      await player.pause();
      await h.wait(1200);
      expect(await asked(), isEmpty);

      // On Wi-Fi: the song that plays and ten more, each fetched once.
      await player.playAll(all, source);
      await until(() => ahead.value.length == 11, 'eleven songs on Wi-Fi');
      await h.wait(600);
      expect(ahead.value.keys.toSet(), ids(0, 11));
      expect(await asked(), [for (final t in all.take(11)) t.id]);
      expect(at(0).isScheme('http'), isTrue); // the song that plays is not touched
      expect(player.now.value.index, 0);
      right();
      GoRouter.of(tester.element(find.byType(Navigator).last)).push('/playing/queue');
      await h.until(find.textContaining('The next 10 play without a network'), 'the line about it');
      await h.shot('30-queue-ready');
      await h.press(find.byTooltip('Close queue'), 'close');

      // Moving on: the first song is a file now, and one more has come.
      await player.skipToNext();
      await until(() => ahead.has(all[11].id), 'one more');
      await h.wait(400);
      expect(at(0).isScheme('file'), isTrue);
      right();

      // On mobile data three are fetched, and what is here already stays.
      app.network.value = true;
      await h.wait(1200);
      expect(ahead.value.length, 12);
      await player.jumpTo(player.now.value.queue[11].id);
      await until(() => ahead.value.keys.toSet().containsAll(ids(12, 15)), 'three on mobile data');
      await h.wait(1500);
      expect(ahead.has(all[15].id), isFalse);
      // Ten played ones stay, the oldest have gone.
      expect(ahead.value.length, 1 + 3 + Ahead.past);
      expect(ahead.value[all[12].id]!.quality, Quality.normal);
      right();

      // Back on Wi-Fi the coming songs are fetched as they should be there.
      app.network.value = false;
      await until(() => ahead.value[all[12].id]!.quality == Quality.original && ahead.has(all[17].id), 'better copies');
      await h.wait(600);
      right();

      // The transfer breaks. Nothing half is kept, and it goes on later.
      await ahead.clear();
      await h.demo('/demo/cut?after=20');
      await player.playAll(all, source);
      await h.wait(2500);
      expect(ahead.value, isEmpty);
      final tries = (await asked()).length;
      await h.wait(1500);
      expect((await asked()).length, tries, reason: 'it waits before the next try');
      await h.demo('/demo/cut?after=0');
      app.network.value = true; // another network is a reason to try at once
      app.network.value = false;
      await until(() => ahead.value.length == 11, 'songs after the break');

      // The phone fills up: the coming songs matter most, and the one that plays stays.
      await player.jumpTo(player.now.value.queue[5].id);
      await until(() => ahead.has(all[15].id), 'songs around the sixth');
      await h.wait(400);
      final each = ahead.value.values.first.size;
      space = Ahead.spare + each * 4 + each ~/ 2;
      ahead.look();
      await until(() => ahead.value.length <= 5, 'songs let go');
      await h.wait(500);
      expect(ahead.value.keys.toSet().containsAll(ids(5, 7)), isTrue);
      expect(ahead.used, lessThanOrEqualTo(each * 4 + each ~/ 2));
      expect(ahead.value.keys.toSet().intersection(ids(0, 5)), isEmpty);
      right();
      space = null;
      ahead.look();
      await until(() => ahead.value.keys.toSet().containsAll(ids(5, 16)), 'songs come back');

      // Shuffled, the songs that come next now are the ones that count.
      await player.toggleShuffle();
      await until(() {
        final n = player.now.value;
        return Ahead.next(n, 10).every((t) => ahead.has(t.id));
      }, 'the shuffled order');
      await h.wait(600);
      right();

      // The song that plays loses its connection. Its file has come since, so it goes on there.
      await player.playAll(all.sublist(0, 6), source);
      await until(() => ahead.value.keys.toSet().containsAll(ids(0, 6)), 'all six');
      await ahead.spoiled(all[0].id);
      await player.playAll(all.sublist(0, 6), source);
      await h.wait(300);
      expect(at(0).isScheme('http'), isTrue);
      app.network.value = true;
      app.network.value = false;
      PretendPlayer main() => PretendPlayer.all.lastWhere((p) => p.count > 1);
      // A file that does not play is dropped, and the song streamed.
      await player.jumpTo(player.now.value.queue[1].id);
      await h.wait(500);
      main().fail();
      await until(() => !ahead.has(all[1].id), 'the bad file goes');
      await h.wait(800);
      expect((player.now.value.index, at(1).scheme, player.playing.value), (1, 'http', true));

      // Settings: off lets go of everything.
      await h.press(find.text('Home').last, 'Home tab');
      await h.press(find.byTooltip('Settings'), 'Settings');
      await tester.scrollUntilVisible(find.text('Keep the queue ready'), 200, scrollable: find.byType(Scrollable).last);
      await Scrollable.ensureVisible(tester.element(find.text('Keep the queue ready')), alignment: .5);
      await h.wait(400);
      await h.shot('31-setting');
      await h.press(find.text('Keep the queue ready'), 'switch');
      await until(() => ahead.value.isEmpty, 'nothing kept');
      await h.press(find.text('Keep the queue ready'), 'switch');
      await h.press(find.byTooltip('Back'), 'back');

      // The server goes away in the middle of a song. Songs 0, 1 and 3 are not here.
      await player.playAll(all.sublist(4, 7), source);
      await until(() => ahead.value.keys.toSet().containsAll(ids(4, 7)), 'three songs');
      await player.playAll([all[4], all[5], all[0], all[6], all[1]], source, start: 2);
      await player.audio.seek(const Duration(seconds: 20));
      h.server.kill();
      await h.wait(200);
      main().fail();
      await until(() => player.now.value.index == 3, 'on to the next song that is here');
      await until(() => player.playing.value, 'music');
      expect(app.reachable.value, isFalse);
      expect(at(3).isScheme('file'), isTrue);
      await h.shot('32-away-home');
      // Nothing after it is here: the last ones play again instead of silence.
      await player.skipToNext();
      await h.wait(300);
      main().fail();
      await until(() => player.now.value.index == 0 && player.playing.value, 'the last songs again');
      expect(player.now.value.queue.length, 5);

      // Signing out leaves nothing behind.
      await app.signOut();
      await h.wait(800);
      expect(ahead.value, isEmpty);
      expect(Directory('${h.dir.path}/ahead').existsSync(), isFalse);
    }),
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
