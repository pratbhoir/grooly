// Makes, fills, sorts, renames, downloads and deletes playlists as a listener would.
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:grooly/core/models.dart';
import 'package:grooly/main.dart';

import 'harness.dart';

void main() {
  final h = Harness(1988)..hooks();
  testWidgets(
    'playlists',
    (tester) => h.run(tester, () async {
      await tester.pumpWidget(RepaintBoundary(key: h.key, child: const Starter()));
      await h.until(find.text('Scan code'), 'Connect');
      final app = await h.signIn();
      Future<List<String>> titles(String id) async =>
          [for (final t in (await app.api.playlist(id)).tracks) t.title];
      Future<Playlist> named(String n) async => (await app.api.playlists()).firstWhere((p) => p.name == n);

      await h.press(find.text('Playlists'), 'Playlists');
      await h.until(find.text('Sunday morning').hitTestable(), 'the list');
      // The pinned one is on top.
      expect(tester.getTopLeft(find.text('Late drive home').hitTestable()).dy,
          lessThan(tester.getTopLeft(find.text('Sunday morning').hitTestable()).dy));
      await h.shot('30-playlists');

      // A name the server refuses keeps the box open, a good one makes the playlist.
      await h.press(find.text('New playlist').hitTestable(), 'new');
      await tester.enterText(find.byType(TextField).last, 'x' * 101);
      await h.wait(200);
      await h.press(find.text('Create'), 'Create');
      await h.until(find.text('Give the playlist a name of up to 100 letters.'), 'the reason');
      await h.shot('31-name-refused');
      await tester.enterText(find.byType(TextField).last, 'Road trip');
      await h.press(find.text('Create'), 'Create');
      await h.until(find.text('Nothing in here yet').hitTestable(), 'the empty playlist');
      await h.shot('32-empty');
      final road = (await named('Road trip')).id;
      await h.press(find.byTooltip('Back').hitTestable(), 'back');

      // Open one, and take a song out through its menu.
      await h.press(find.text('Sunday morning').hitTestable(), 'Sunday morning');
      await h.until(find.byTooltip('Edit songs').hitTestable(), 'the page');
      await h.wait(1200);
      await h.shot('33-playlist');
      final before = await titles('1');
      expect(before.length, 6);
      await tester.longPress(find.text(before[1]).hitTestable().first);
      await h.wait(600);
      await h.shot('34-song-menu');
      await h.press(find.text('Remove from this playlist'), 'remove');
      await h.wait(700);
      expect(await titles('1'), [...before]..removeAt(1));
      await h.press(find.text('Undo'), 'Undo');
      await h.wait(900);
      expect(await titles('1'), before);

      // Reading the playlist again must not make the page blink.
      app.lists.value++;
      for (var i = 0; i < 25; i++) {
        await h.wait(16);
        expect(find.text(before[0]).hitTestable(), findsWidgets, reason: 'frame $i');
      }
      // Add a song to another playlist, twice.
      for (final said in ['Added to "Road trip"', 'Already in "Road trip"']) {
        // Live tests drop the cancel that ends a long press, so a row answers to only one.
        await h.press(find.byTooltip('More options for ${before[0]}').hitTestable(), 'menu');
        await h.press(find.text('Add to playlist').hitTestable(), 'add');
        await h.until(find.text('Road trip').hitTestable(), 'the choice');
        await h.shot('35-choose');
        await h.press(find.text('Road trip').hitTestable(), 'Road trip');
        await h.until(find.text(said), said);
      }
      expect(await titles(road), [before[0]]);

      // Edit: drag the first song down two places, then remove one.
      await h.press(find.byTooltip('Edit songs').hitTestable(), 'edit');
      await h.shot('36-edit');
      final grip = find.byIcon(Icons.drag_handle_rounded);
      final g = await tester.startGesture(tester.getCenter(grip.first));
      for (var i = 0; i < 15; i++) {
        await g.moveBy(const Offset(0, 10));
        await h.wait(30);
      }
      await h.shot('37-dragging');
      await g.up();
      await h.wait(1200);
      final moved = [before[1], before[2], before[0], ...before.skip(3)];
      expect(await titles('1'), moved);
      await h.press(find.byTooltip('Remove ${moved[1]}').hitTestable(), 'remove');
      await h.wait(900);
      moved.removeAt(1);
      expect(await titles('1'), moved);
      expect(find.byTooltip('Remove ${moved[0]}').hitTestable(), findsOneWidget);
      // Back leaves editing first, and the page second.
      await h.press(find.byTooltip('Back').hitTestable(), 'back');
      expect(find.byTooltip('Edit songs').hitTestable(), findsOneWidget);

      // Rename and pin.
      await h.press(find.byTooltip('More options for Sunday morning').hitTestable().first, 'menu');
      await h.shot('38-menu');
      await h.press(find.text('Rename'), 'Rename');
      await tester.enterText(find.byType(TextField).last, 'रविवार & "slow" mornings');
      await h.wait(200);
      await h.press(find.text('Save'), 'Save');
      await h.wait(900);
      expect((await app.api.playlist('1')).info.name, 'रविवार & "slow" mornings');
      await h.press(find.byTooltip('More options for रविवार & "slow" mornings').hitTestable().first, 'menu');
      await h.press(find.text('Pin to the top'), 'pin');
      await h.wait(700);
      expect((await app.api.playlist('1')).info.pinned, isTrue);

      // Play it.
      await h.press(find.byIcon(Icons.play_arrow_rounded).hitTestable(), 'play');
      await h.wait(800);
      expect(app.player.now.value.source.code, 'playlist:1');
      expect([for (final e in app.player.now.value.queue) e.track.title], moved);

      // An added album follows into a downloaded playlist, and a removed song leaves it.
      final p = await app.api.playlist(road);
      app.downloads.addGroup('playlist:$road', p.info.name, 'Playlist', '', p.tracks).ignore();
      final albums = await app.api.albums(0, sort: 'name');
      final low = await app.api.album(albums.items.firstWhere((a) => a.title == 'Dune Letters').id);
      await app.api.addToPlaylist(road, [for (final t in low.tracks) t.id]);
      await app.savePlaylistAgain(road);
      expect(app.downloads.value.groups['playlist:$road']!.ids.length, 5);
      await app.api.removeFromPlaylist(road, p.tracks.first);
      await app.savePlaylistAgain(road);
      expect(app.downloads.value.songs.keys.toSet(), {for (final t in low.tracks) t.id});
      await h.press(find.byTooltip('Back').hitTestable(), 'back');
      app.lists.value++;
      await h.until(find.text('0 of 4 on this phone').hitTestable(), 'download count');
      await h.shot('39-list-after');

      // Delete one, which takes its download along.
      await h.press(find.byTooltip('More options for Road trip').hitTestable(), 'menu');
      await h.press(find.text('Delete playlist'), 'delete');
      await h.shot('40-delete');
      await h.press(find.text('Delete'), 'yes');
      await h.wait(900);
      expect((await app.api.playlists()).map((p) => p.name), isNot(contains('Road trip')));
      expect(app.downloads.value.songs, isEmpty);

      // Deleting from the playlist's own page closes the page.
      await h.press(find.text('Late drive home').hitTestable(), 'Late drive home');
      await h.until(find.byTooltip('Edit songs').hitTestable(), 'the page');
      await h.press(find.byTooltip('More options for Late drive home').hitTestable().first, 'menu');
      await h.press(find.text('Delete playlist'), 'delete');
      await h.press(find.text('Delete'), 'yes');
      await h.until(find.text('New playlist').hitTestable(), 'the list again');
      for (var i = 0; i < 20 && find.text('Late drive home').hitTestable().evaluate().isNotEmpty; i++) {
        await h.wait(150);
      }
      expect(find.text('Late drive home').hitTestable(), findsNothing);

      // An album goes in whole, into a playlist made on the way.
      final context = tester.element(find.text('New playlist').hitTestable());
      GoRouterHelper(context).push('/library/album/${low.album.id}');
      await h.press(find.byTooltip('Add to playlist').hitTestable(), 'add album');
      await h.press(find.text('New playlist').hitTestable().last, 'new');
      await tester.enterText(find.byType(TextField).last, 'Dunes');
      await h.wait(200);
      await h.press(find.text('Create'), 'Create');
      await h.until(find.text('Added to "Dunes"'), 'message');
      expect(await titles((await named('Dunes')).id), [for (final t in low.tracks) t.title]);
      await h.shot('41-album');

      // Large text, then with the server gone.
      GoRouterHelper(context).push('/library/playlist/1');
      await h.until(find.byTooltip('Edit songs').hitTestable(), 'the page');
      await h.size(360, 740, text: 2);
      await h.press(find.byTooltip('Edit songs').hitTestable(), 'edit');
      await h.shot('42-large');
      await h.size(412, 915);
      h.server.kill();
      await app.api.ping();
      await h.wait(1500);
      expect(find.byTooltip('Edit songs').hitTestable(), findsNothing);
      expect(find.text(moved[0]), findsWidgets);
      await h.shot('43-away');
    }),
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
