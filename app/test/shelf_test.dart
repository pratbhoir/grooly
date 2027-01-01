// Automatic downloads: what is kept, how much of the phone it may use, and when it is fetched.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:grooly/downloads/shelf.dart';
import 'package:grooly/main.dart';
import 'package:grooly/player/player.dart';
import 'package:grooly/widgets/common.dart';
import 'package:just_audio/just_audio.dart' show UriAudioSource;
import 'package:material_ui/material_ui.dart';

import 'harness.dart';

const _gb = 1 << 30, _mb = 1 << 20;

void main() {
  test('how much is kept', () {
    int n(ShelfKind k, int gb) => Shelf.count(k, gb);
    expect([for (final k in ShelfKind.values) n(k, 1)], [25, 50, 25]);
    expect([for (final k in ShelfKind.values) n(k, 2)], [50, 100, 50]);
    expect([for (final k in ShelfKind.values) n(k, 5)], [100, 200, 50]); // a mix has no more
    expect([for (final gb in Shelf.sizes) Shelf.songsIn(gb)], [140, 280, 450]);
  });

  test('two GB always stay free', () {
    expect(Shelf.room(null, 0, 1), _gb); // Android did not say
    expect(Shelf.room(20 * _gb, 0, 1), _gb);
    expect(Shelf.room(3 * _gb, 0, 1), _gb);
    expect(Shelf.room(2 * _gb + 512 * _mb, 0, 1), 512 * _mb);
    expect(Shelf.room(2 * _gb, 0, 5), 0);
    expect(Shelf.room(_gb, 0, 1), 0);
    expect(Shelf.room(2 * _gb, 300 * _mb, 1), 300 * _mb); // what is kept already counts as room
    expect(Shelf.room(_gb + 900 * _mb, 300 * _mb, 1), 176 * _mb);
  });

  final h = Harness(2007)..hooks();
  testWidgets(
    'music is kept by itself',
    (tester) => h.run(tester, () async {
      Shelf.patience = const Duration(milliseconds: 100);
      int? space; // of the phone, without what is kept
      var battery = 80, charging = false;
      await h.demo('/demo/mixes?on=2');
      await tester.pumpWidget(RepaintBoundary(key: h.key, child: const Starter()));
      await h.signIn();
      final app = h.app, shelf = app.shelf, player = app.player;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('app.grooly/storage'),
        (c) async => c.method == 'battery'
            ? {'level': battery, 'charging': charging}
            : space == null ? null : space - shelf.value.used,
      );
      app.settings.change((s) => s.copyWith(ready: false)); // the queue has a test of its own
      final all = await app.api.folderTracks('/music');
      for (final t in all.skip(20).take(3)) {
        await app.api.setFavorite('track', t.id, true);
      }

      Future<void> until(bool Function() ok, String what) async {
        for (var i = 0; i < 450; i++) {
          if (ok()) return;
          await h.wait(100);
        }
        fail('$what. ${shelf.value.step}, missing ${shelf.value.missing}, kept ${shelf.value.songs.keys.toList()}');
      }

      Future<int> asked() async => [
            for (final l in ((await h.demo('/demo/log'))! as Map)['requests'] as List) if ('$l'.contains('/audio')) l,
          ].length;
      Set<String> want([Set<ShelfKind> kinds = const {...ShelfKind.values}]) =>
          {for (final l in shelf.value.lists) if (kinds.contains(l.kind)) for (final t in l.tracks) t.id};
      Set<String> onDisk() {
        final dir = Directory('${h.dir.path}/shelf');
        return {
          if (dir.existsSync())
            for (final f in dir.listSync()) if (!f.path.contains('cover-') && !f.path.endsWith('part')) f.uri.pathSegments.last,
        };
      }
      Future<void> right() async {
        // Files go one after another, a moment after the list. In the end nothing else is there.
        Set<String> names() => {for (final k in shelf.value.songs.values) k.name};
        for (var i = 0; i < 100 && onDisk().difference(names()).isNotEmpty; i++) {
          await h.wait(100);
        }
        expect(onDisk(), names());
        for (final k in shelf.value.songs.values) {
          expect(shelf.fileFor(k.track.id)!.lengthSync(), k.size);
        }
      }

      // Nothing happens before somebody wants it.
      await h.wait(800);
      expect(await asked(), 0);
      await h.press(find.text('Library').last, 'Library tab');
      await tester.ensureVisible(find.widgetWithText(Pill, 'Downloads'));
      await h.press(find.widgetWithText(Pill, 'Downloads'), 'Downloads');
      await h.until(find.text('Always have music with you'), 'the offer');
      await h.shot('40-auto-offer');

      // On mobile data it waits.
      app.network.value = true;
      await h.press(find.text('Turn on'), 'Turn on');
      await until(() => shelf.value.step == ShelfStep.wifi, 'waiting for Wi-Fi');
      expect(await asked(), 0);
      await h.until(find.textContaining('Waiting for Wi-Fi'), 'the line about Wi-Fi');
      await h.shot('41-auto-wifi');

      // With a low battery too, unless it charges.
      battery = 10;
      app.network.value = false;
      await until(() => shelf.value.step == ShelfStep.battery, 'waiting for the battery');
      expect(await asked(), 0);
      charging = true;
      shelf.look();
      await until(() => shelf.value.step == ShelfStep.ready, 'everything here');
      battery = 80;
      charging = false;

      // Everything once, most played first.
      expect(shelf.value.lists.map((l) => l.key), ['top', 'liked', 'mix1', 'mix2', 'mix3']);
      expect(shelf.value.lists[1].tracks.length, 3);
      expect(shelf.value.songs.keys.toList(), [...{for (final l in shelf.value.lists) for (final t in l.tracks) t.id}]);
      final total = shelf.value.songs.length;
      expect(await asked(), total);
      await right();
      expect(app.downloads.value.songs, isEmpty); // not counted there
      await h.until(find.text('Mixes made for you'), 'the kept lists');
      await h.shot('42-auto-downloads');

      // The same day it does not ask again. The next day it does.
      final day = shelf.value.renewed!;
      shelf.look();
      await h.wait(900);
      expect(shelf.value.renewed, day);
      Shelf.clock = () => DateTime.now().add(const Duration(days: 1));
      final gone = shelf.value.lists[1].tracks.first;
      await app.api.setFavorite('track', gone.id, false);
      final alone = !want({ShelfKind.top, ShelfKind.mix}).contains(gone.id);
      shelf.look();
      await until(() => shelf.value.renewed!.isAfter(day.add(const Duration(hours: 20))), 'renewed the next day');
      await h.wait(600);
      expect(shelf.has(gone.id), !alone);
      expect(await asked(), total, reason: 'songs that are here are not fetched again');
      await right();

      // The menu of a kept song.
      await h.press(find.text('Most played'), 'Most played');
      await h.until(find.textContaining('kept automatically'), 'the kept songs');
      await h.shot('43-auto-list');
      final first = shelf.value.lists.first.tracks.first;
      await h.press(find.byTooltip('More options for ${first.title}'), 'menu');
      await h.until(find.text('Kept: one of your most played'), 'why it is here');
      await h.shot('44-auto-menu');
      await h.press(find.text('Don\'t keep this song'), 'not this one');
      await until(() => !shelf.has(first.id), 'it goes');
      shelf.look();
      await h.wait(800);
      expect(shelf.has(first.id), isFalse, reason: 'it does not come back');
      await right();
      await h.press(find.text('Undo'), 'Undo');
      await until(() => shelf.has(first.id), 'it comes back');
      await shelf.setNever(first, true);
      await h.press(find.byTooltip('Back'), 'back');

      // The page in Settings, also with large text on a small phone.
      GoRouter.of(tester.element(find.byType(Navigator).last)).push('/settings/automatic');
      await h.until(find.text('Keep music ready'), 'the page');
      await h.shot('45-auto-settings');
      await h.size(320, 640, text: 1.6);
      await h.wait(600);
      await h.shot('46-auto-small');
      await h.size(412, 915);
      await h.wait(600);
      await tester.ensureVisible(find.text('Allow again'));
      await h.press(find.text('Allow again'), 'allow again');
      await until(() => shelf.has(first.id), 'allowed again');

      // One kind less, and back.
      app.settings.change((s) => s.copyWith(autoMixes: false));
      await until(() => shelf.value.step == ShelfStep.ready && shelf.value.lists.length == 2, 'without mixes');
      await h.wait(500);
      expect(shelf.value.songs.keys.toSet(), want());
      await right();
      app.settings.change((s) => s.copyWith(autoMixes: true));
      await until(() => shelf.value.lists.length == 5 && shelf.value.step == ShelfStep.ready, 'with mixes');

      // The phone fills up: mixes go first, most played last, and the song that plays stays.
      final top = want({ShelfKind.top}), last = shelf.value.songs.values.last.track;
      await player.playAll([last, all.first], const PlaySource('', '', 'Test'));
      await h.wait(500);
      final need = shelf.value.songs.values.where((k) => top.contains(k.track.id)).fold(0, (n, k) => n + k.size);
      space = Shelf.spare + need;
      shelf.look();
      await until(() => shelf.value.songs.length <= top.length + 1, 'room given back');
      expect(shelf.value.songs.keys.toSet(), {...top, last.id});
      await until(() => shelf.value.tight, 'the note about little space');
      await h.wait(400);
      expect(shelf.fileFor(last.id)!.existsSync(), isTrue);
      await player.skipToNext();
      await until(() => !shelf.has(last.id), 'gone after it played');
      await right();

      // Only 1 GB free: nothing is kept, and the page says why.
      space = _gb;
      shelf.look();
      await until(() => shelf.value.step == ShelfStep.space && shelf.value.songs.isEmpty, 'paused');
      final before = await asked();
      await h.until(find.textContaining('1.0 GB is free'), 'why it is paused');
      await h.shot('47-auto-space');
      expect(await asked(), before);
      await right();
      space = null;
      shelf.look();
      await until(() => shelf.value.step == ShelfStep.ready && shelf.value.songs.length >= total - 1, 'all back');

      // The connection goes. After the queue, kept songs play on.
      final away = [for (final t in all) if (!shelf.has(t.id)) t].take(2).toList();
      expect(away.length, 2);
      await player.playAll(away, const PlaySource('', '', 'Test'));
      await h.wait(400);
      h.server.kill();
      await h.wait(200);
      PretendPlayer.all.lastWhere((p) => p.count > 1).fail();
      await until(() => player.now.value.index == 2 && player.playing.value, 'kept songs after the queue');
      expect(player.now.value.queue.length, greaterThan(10));
      expect(shelf.has(player.now.value.track!.id), isTrue);
      expect((player.audio.audioSources[2] as UriAudioSource).uri.isScheme('file'), isTrue);
      expect(shelf.value.songs, isNotEmpty);

      // A mix without the server.
      await h.press(find.byTooltip('Back'), 'back');
      app.shelf.look();
      GoRouter.of(tester.element(find.byType(Navigator).last)).push('/library/playlist/auto%3Amix1');
      await h.until(find.textContaining('Can\'t reach your server'), 'what still plays');
      await h.shot('48-auto-mix-away');

      // Turned off, everything goes.
      GoRouter.of(tester.element(find.byType(Navigator).last)).push('/settings/automatic');
      await h.press(find.text('Keep music ready'), 'switch');
      await h.until(find.text('Turn off automatic downloads?'), 'the question');
      await h.shot('49-auto-off-ask');
      await h.press(find.text('Turn off'), 'yes');
      await player.pause();
      await until(() => shelf.value.songs.length <= 1, 'nothing kept but the song that plays');
      await right();
      await h.shot('50-auto-off');
      await app.signOut();
      await h.wait(600);
      expect(shelf.value.songs, isEmpty);
      expect(Directory('${h.dir.path}/shelf').existsSync(), isFalse);
    }),
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
