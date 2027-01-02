// Android Auto: its lists with and without the server, playing from them, buttons, search and voice.
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grooly/car/car.dart';
import 'package:grooly/car/letters.dart';
import 'package:grooly/downloads/downloads.dart';
import 'package:grooly/main.dart';
import 'package:material_ui/material_ui.dart';

import 'harness.dart';

const _heading = 'android.media.browse.CONTENT_STYLE_GROUP_TITLE_HINT';

void main() {
  String count(int n) => '$n albums';

  test('every name is in exactly one part, in order', () {
    for (final n in [61, 400, 2500, 12000, 40000]) {
      final names = [
        for (var i = 0; i < n ~/ 50; i++) '${i}th',
        for (var c = 0; c < 26; c++)
          for (var i = 0; i < (c == 19 ? n ~/ 3 : n ~/ 45); i++) '${String.fromCharCode(c.isEven ? 65 + c : 97 + c)}name $i',
        for (var i = 0; i < n ~/ 30; i++) 'बारिश $i',
      ];
      final parts = lettersOf(names, count);
      var at = 0;
      for (final p in parts) {
        expect(p.from, at);
        expect(p.to, greaterThan(p.from));
        expect(p.to - p.from, lessThanOrEqualTo(mostRows));
        at = p.to;
      }
      expect(at, names.length);
      expect({for (final p in parts) p.name}.length, parts.length, reason: 'two parts with one name');
      expect(parts.length, lessThanOrEqualTo(mostRows));
    }
    expect(lettersOf(const [], count), isEmpty);
    final few = lettersOf([for (final c in 'AABCDE'.split('')) for (var i = 0; i < 20; i++) '$c$i'], count);
    expect(few.map((p) => (p.name, p.note)), [('A', '40 albums'), ('B to C', '40 albums'), ('D to E', '40 albums')]);
  });

  final h = Harness(2009)..hooks();
  testWidgets(
    'music in the car',
    (tester) => h.run(tester, () async {
      await tester.pumpWidget(RepaintBoundary(key: h.key, child: const Starter()));
      await h.signIn();
      await h.demo('/demo/home?on=3');
      await h.demo('/demo/mixes?on=2');
      final app = h.app, player = app.player;

      Future<List<MediaItem>> open(String id) async {
        late List<MediaItem> l;
        await tester.runAsync(() async => l = await player.getChildren(id));
        for (final i in l) {
          // The one thing that reads no address of a server.
          expect(i.artUri?.scheme, isIn(['content', 'android.resource']), reason: '${i.id} ${i.artUri}');
          expect('${i.artUri}', isNot(contains('127.0.0.1')));
        }
        expect({for (final i in l) i.id}.length, l.length, reason: 'twice the same in $id');
        // Headings must not come back after another one.
        final heads = [for (final i in l) '${i.extras?[_heading] ?? ''}'];
        final order = [for (final (n, x) in heads.indexed) if (n == 0 || heads[n - 1] != x) x];
        expect(order.toSet().length, order.length, reason: 'headings of $id: $order');
        return l;
      }

      List<String> names(List<MediaItem> l) => [for (final i in l) i.title];
      MediaItem named(List<MediaItem> l, String title) => l.firstWhere((i) => i.title == title, orElse: () => fail('$title is not in ${names(l)}'));
      Future<void> until(bool Function() ok, String what) async {
        for (var i = 0; i < 300; i++) {
          if (ok()) return;
          await h.wait(100);
        }
        fail('$what. Error: ${player.playbackState.value.errorMessage}');
      }

      String code() => player.now.value.source.code;
      List<String> queue() => [for (final e in player.now.value.queue) e.track.id];

      // Four tabs.
      final tabs = await open(AudioService.browsableRootId);
      expect(names(tabs), ['Home', 'Playlists', 'Library', 'Downloads']);
      expect(tabs.every((t) => t.playable == false), isTrue);
      expect(await player.getChildren(AudioService.recentRootId), isEmpty);

      // Home: a mix plays with one tap and keeps its name.
      final home = await open('home');
      final mix = home.firstWhere((i) => i.id.startsWith('play|playlist:auto:'));
      expect(mix.playable, isTrue);
      expect(home.any((i) => i.extras?[_heading] == 'Recently played'), isTrue);
      await player.playFromMediaId(mix.id);
      await until(() => player.playing.value, 'the mix');
      expect('play|${code()}', mix.id);
      expect(player.playbackState.value.errorMessage, isNull);

      // A picture is named, and is found only by that name.
      final key = mix.artUri!.pathSegments.last;
      final plan = await app.car.pictures.plan(key);
      expect(plan!['bars'], isNotEmpty);
      expect((plan['covers']! as List).whereType<String>().every((f) => File(f).existsSync()), isTrue);
      expect(await app.car.pictures.plan('0000000000000000'), isNull);

      // Library: an album, one of its songs, and shuffle.
      final lib = await open('lib');
      expect(names(lib), ['Shuffle all', 'New in your library', 'Albums', 'Artists']);
      expect(await open('fresh'), isNotEmpty);
      final albums = await open('albums');
      final tide = await open(named(albums, 'Low Tide').id);
      expect(names(tide), ['Shuffle', 'Harbour Lights', 'Salt', 'Low Tide', 'The Long Pier', 'Gulls', 'Undertow']);
      await player.playFromMediaId(named(tide, 'Gulls').id);
      await until(() => player.now.value.track?.title == 'Gulls', 'the song');
      expect(player.now.value.index, 4);
      expect(queue().length, 6);
      expect(player.mediaItem.value!.id, named(tide, 'Gulls').id, reason: 'the playing song is not marked in its list');
      expect(player.queue.value.every((i) => i.artUri?.scheme == 'content'), isTrue);
      await player.playFromMediaId(tide.first.id);
      await until(() => player.now.value.shuffled, 'shuffle');
      final artists = await open('artists');
      expect(names(await open(named(artists, 'Mara Voss').id)).length, greaterThan(6));

      // The buttons.
      List<String> buttons() => [for (final c in player.playbackState.value.controls) c.label];
      expect(buttons(), contains('Shuffle off'));
      await player.customAction('shuffle');
      await h.wait();
      expect(buttons(), contains('Shuffle'));
      expect(buttons(), contains('Add to Favourites'));
      await player.customAction('like');
      await h.wait();
      expect(buttons(), contains('Remove from Favourites'));
      final liked = player.now.value.track!;

      // Playlists, with an empty one.
      final lists = await open('lists');
      expect(lists.first.title, 'Favourites');
      expect(names(lists), containsAllInOrder(['Favourites', 'Late drive home', 'Sunday morning']));
      expect(names(await open('favourites')), contains(liked.title));
      for (final p in lists.skip(1)) {
        expect(await open(p.id), isNotEmpty);
      }

      // Search and voice.
      final found = await player.search('low tide');
      expect(found.map((i) => i.extras?[_heading]).toSet(), containsAll(['Songs', 'Albums']));
      Future<void> say(String words, String want, [Map<String, dynamic> about = const {}]) async {
        await player.playFromSearch(words, about);
        await until(() => code() == want, '"$words" plays ${code()} and not $want');
        expect(player.playing.value, isTrue);
      }

      final tideId = named(albums, 'Low Tide').id;
      await say('Night Drive on Grooly', named(albums, 'Night Drive').id);
      await say('mara voss', named(artists, 'Mara Voss').id);
      await say('low tide by mara voss', tideId);
      await say('my favourites', 'favourites');
      await say('Salt', tideId);
      expect(player.now.value.track!.title, 'Salt');
      await say('Umbrella Shop', named(albums, 'Rain Tape').id,
          {'android.intent.extra.focus': 'vnd.android.cursor.item/audio', 'android.intent.extra.title': 'Umbrella Shop', 'android.intent.extra.artist': 'Neon Harbour'});
      await player.pause();
      final before = queue();
      await player.playFromSearch('');
      await until(() => player.playing.value, 'going on');
      expect(queue(), before);
      await player.playFromSearch('zzqx nothing');
      await until(() => player.playbackState.value.errorMessage != null, 'the message');
      expect(player.playbackState.value.errorMessage, 'Nothing found for "zzqx nothing".');
      expect(queue(), before);

      // Three songs on the phone, two of one album. Then the server goes away.
      final all = await app.api.album(tideId.split(':').last);
      final other = await app.api.album(named(albums, 'Night Drive').id.split(':').last);
      final here = [all.tracks[1], all.tracks[3], other.tracks[0]];
      final group = SavedGroup(tideId, 'Low Tide', 'Mara Voss', all.album.image, [for (final t in all.tracks) t.id]);
      app.downloads.value = SavedState(
        {for (final t in here) t.id: Saved(track: t, state: SaveState.done, groups: {if (t.albumId == all.album.id) tideId}, size: 1, at: 1)},
        {tideId: group},
      );
      final down = await open('down');
      expect(named(down, 'Shuffle downloads').displaySubtitle, '3 songs on this phone');
      expect(named(down, 'Single songs').displaySubtitle, '1 song');
      expect(names(await open('down:$tideId')), ['Shuffle', here[0].title, here[1].title]);

      await h.demo('/demo/down?on=1');
      await app.api.ping();
      await until(() => !app.reachable.value, 'noticing that the server is away');
      final ids = {for (final t in here) t.id};
      Future<void> onlyHere(String id, [int depth = 0]) async {
        for (final i in await open(id)) {
          final parts = i.id.split('|');
          if (parts.first == 'song') expect(ids, contains(parts[1]), reason: '${i.title} in $id is not on the phone');
          if (!(i.playable ?? true) && depth < 3) await onlyHere(i.id, depth + 1);
        }
      }

      for (final t in tabs) {
        await onlyHere(t.id);
      }
      for (final t in ['home', 'lib']) {
        expect((await open(t)).first.extras?[_heading], Car.offline);
      }
      expect(names(await open('lib')), containsAll(['Low Tide', 'Night Drive', 'Mara Voss', 'Neon Harbour']));
      await player.playFromMediaId(tideId);
      await until(() => code() == tideId && queue().length == 2, 'what is here of the album');
      await player.playFromMediaId('shuffle|any');
      await until(() => queue().length == 3, 'everything here');
      await player.playFromSearch('night drive');
      await until(() => code() == named(albums, 'Night Drive').id, 'an album on the phone by voice');
      expect(queue(), [here[2].id]);

      // It comes back by itself, and the car hears of it. What it is told while the server is still away does not count.
      final some = app.downloads.value;
      app.downloads.value = SavedState({for (final e in some.songs.entries.skip(1)) e.key: e.value}, some.groups);
      app.downloads.value = some;
      final news = <String>[];
      player.subscribeToChildren('lib').listen((_) => app.reachable.value ? news.add('lib') : null);
      await h.demo('/demo/down?on=0');
      final clock = Stopwatch()..start();
      await until(() => news.isNotEmpty, 'the full lists');
      expect(clock.elapsed.inSeconds, lessThan(30));
      expect(names(await open('lib')), contains('Shuffle all'));

      // New, guest and empty libraries each have something to choose.
      for (final n in [1, 6, 7]) {
        await h.demo('/demo/home?on=$n');
        for (final t in tabs) {
          expect(await open(t.id), isNotEmpty, reason: 'stage $n, ${t.title}');
        }
        final first = (await open('home')).first;
        expect(first.playable, isTrue);
        expect(first.title, n == 7 ? 'No music yet' : 'Shuffle all');
        if (n == 6) expect(names(await open('lists')), isNot(contains('Favourites')));
      }
      expect(player.playbackState.value.errorMessage, isNull);
      await player.playFromMediaId('word|No music yet. Add songs to your server first.');
      expect(player.playbackState.value.errorMessage, 'No music yet. Add songs to your server first.');

      // Signed out: downloads still play, and the rest says why it is not there.
      await h.demo('/demo/home?on=3');
      app.session.value = null;
      await h.wait(300);
      expect((await open('home')).first.extras?[_heading], Car.signIn);
      await player.playFromMediaId('shuffle|saved');
      await until(() => player.now.value.source.code == 'saved', 'downloads, signed out');
      app.downloads.value = const SavedState({}, {});
      for (final t in tabs) {
        expect((await open(t.id)).single.title, 'Sign in to Grooly');
      }
      await player.stop();
    }),
    timeout: const Timeout(Duration(minutes: 6)),
  );
}
