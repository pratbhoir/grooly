// The owner corrects what songs and albums are called, and everything that shows them follows.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:grooly/downloads/downloads.dart';
import 'package:grooly/main.dart';
import 'package:grooly/player/history.dart';
import 'package:grooly/player/player.dart';
import 'package:grooly/screens/edit_songs.dart';

import 'harness.dart';

void main() {
  final h = Harness(1985)..hooks();
  testWidgets(
    'correcting details',
    (tester) => h.run(tester, () async {
      await tester.pumpWidget(RepaintBoundary(key: h.key, child: const Starter()));
      await h.until(find.text('Scan code'), 'Connect');
      final app = await h.signIn(), api = app.api;
      final go = GoRouter.of(tester.element(find.text('Jump back in')));
      Finder field(String k) => find.byKey(ValueKey(k));
      Future<void> type(String k, String v) async {
        await tester.ensureVisible(field(k));
        await tester.enterText(field(k), v);
        await h.wait(200);
      }

      bool canSave() => tester.widget<FilledButton>(find.ancestor(of: find.text('Save'), matching: find.byType(FilledButton))).onPressed != null;
      String path() => go.state.uri.path;
      final all = (await api.albums(0, sort: 'name')).items;
      final low = all.firstWhere((a) => a.title == 'Low Tide');
      final tracks = (await api.album(low.id)).tracks;
      final salt = tracks.firstWhere((t) => t.title == 'Salt');

      // Songs that are queued, downloaded and in the history.
      await app.player.playAll(tracks, PlaySource('album:${low.id}', 'album', 'Low Tide'));
      app.history.set([Heard(salt, DateTime.now())]);
      app.downloads.value = SavedState(
        {for (final t in tracks) t.id: Saved(track: t, state: SaveState.done, groups: {'album:${low.id}'}, at: 1)},
        {'album:${low.id}': SavedGroup('album:${low.id}', 'Low Tide', 'Mara Voss', low.image, [for (final t in tracks) t.id])},
      );

      // One song, from its menu.
      go.go('/home/album/${low.id}');
      await h.until(find.text('Salt'), 'the album');
      await h.press(find.byTooltip('More options for Salt'), 'its menu');
      await h.shot('e01-menu');
      await h.press(find.text('Edit details'), 'edit');
      await h.until(field('title'), 'the form');
      await h.wait(500);
      await h.shot('e02-song');
      expect(canSave(), isFalse);
      await type('title', '');
      expect(find.text('This can’t be empty'), findsOneWidget);
      expect(canSave(), isFalse);
      await type('title', 'Salt Water');
      await type('no', '7a');
      expect(tester.widget<TextField>(field('no')).controller!.text, '7');
      await type('year', '9999');
      await h.press(find.text('Save'), 'save');
      await h.until(find.textContaining('not a number'), 'what the server says');
      await h.shot('e03-refused');
      await type('year', '2024');

      // Leaving asks first.
      await tester.binding.handlePopRoute();
      await h.until(find.text('Discard your changes?'), 'the question');
      await h.shot('e04-leave');
      await h.press(find.text('Back'), 'stay');
      expect(tester.widget<TextField>(field('title')).controller!.text, 'Salt Water');
      await h.press(find.text('Save'), 'save');
      await h.until(find.text('Changed 1 song'), 'the message');
      await h.until(find.text('Salt Water'), 'the new name on the page');
      await h.shot('e05-saved');
      String queued() => app.player.now.value.queue.firstWhere((e) => e.track.id == salt.id).track.title;
      expect((queued(), app.history.value.firstWhere((x) => x.track.id == salt.id).track.title, app.downloads.value.songs[salt.id]!.track.title), ('Salt Water', 'Salt Water', 'Salt Water'));
      expect(app.player.now.value.queue.length, tracks.length);
      await h.press(find.text('Undo'), 'undo');
      await h.until(find.text('Undone'), 'undone');
      expect((queued(), (await api.album(low.id)).tracks.any((t) => t.title == 'Salt')), ('Salt', true));
      await h.wait(600);
      expect(find.text('Salt Water'), findsNothing);

      // A whole album keeps its page, and what plays from it has the new name.
      await h.press(find.byTooltip('Album options'), 'options');
      await h.shot('e06-options');
      await h.press(find.text('Edit details'), 'edit');
      await h.until(find.text('Edit album'), 'the form');
      await h.until(field('album'), 'its fields');
      expect((field('title').evaluate().length, field('no').evaluate().length), (0, 0));
      await type('album', 'High Tide');
      await h.wait(300);
      await h.shot('e07-album');
      await h.press(find.text('Save'), 'save');
      await h.until(find.text('Changed ${tracks.length} songs'), 'the message');
      await h.wait(600);
      expect(path(), '/home/album/${low.id}');
      expect(find.text('High Tide').hitTestable(), findsWidgets);
      expect((app.player.now.value.source.name, app.downloads.value.groups.values.single.title), ('High Tide', 'High Tide'));

      // Into an album that is already there: the page follows, and so do the downloads.
      final moon = all.firstWhere((a) => a.title == 'Half Moon Hotel');
      await h.press(find.byTooltip('Album options'), 'options');
      await h.press(find.text('Edit details'), 'edit');
      await h.until(field('album'), 'its fields');
      await type('album', 'Half Moon Hotel');
      await h.press(find.text('Save'), 'save');
      await h.until(find.text('Album, 2019, 10 songs, 27 min'), 'the other album');
      expect(path(), '/home/album/${moon.id}');
      expect(app.player.now.value.source.code, 'album:${moon.id}');
      final d = app.downloads.value;
      expect((d.groups.keys.single, d.groups.values.single.ids.length), ('album:${moon.id}', tracks.length));
      expect(d.songs.values.every((s) => s.groups.single == 'album:${moon.id}'), isTrue);
      await h.wait(400);
      await h.shot('e08-joined');
      await h.press(find.text('Undo'), 'undo');
      await h.until(find.text('Undone'), 'undone');
      await h.wait(600);
      expect((await api.album(low.id)).album.title, 'High Tide');
      expect(app.downloads.value.groups.keys.single, 'album:${low.id}');

      // The details page has a button; it shows what was changed.
      go.go('/home/details/${salt.id}');
      await h.press(find.text('Edit details'), 'edit');
      await h.until(field('genre'), 'the form');
      await type('genre', 'Folk');
      await h.press(find.text('Save'), 'save');
      await h.until(find.text('Folk'), 'the new genre');
      await h.shot('e09-details');

      // From the player, and back to it.
      await h.press(find.text('Harbour Lights').last, 'mini player');
      await h.until(find.byTooltip('Close player'), 'the player');
      await h.press(find.byTooltip('More options'), 'menu');
      await h.press(find.text('Edit details'), 'edit');
      await h.until(field('title'), 'the form');
      await type('title', 'Harbour Lights (Live)');
      await h.press(find.text('Save'), 'save');
      await h.until(find.text('Harbour Lights (Live)').hitTestable(), 'the new name in the player');
      await h.shot('e10-player');

      // Large text, a small phone and a long name.
      await h.press(find.byTooltip('Close player'), 'close');
      await h.size(360, 640, text: 2);
      final star = all.firstWhere((a) => a.title.startsWith('Star Atlas'));
      go.go('/home/album/${star.id}');
      await h.press(find.byTooltip('Album options'), 'options');
      await h.press(find.text('Edit details'), 'edit');
      await h.until(field('album'), 'its fields');
      await h.wait(400);
      await h.shot('e11-large');
      await tester.ensureVisible(field('lang'));
      await h.wait(300);
      await h.shot('e12-large-end');
      await h.press(find.byTooltip('Close'), 'close');
      expect(find.byType(EditSongsScreen), findsNothing, reason: 'nothing was typed, so nothing is asked');
      await h.size(412, 915);

      // Nobody but the owner is offered any of it.
      await h.demo('/demo/owner?on=0');
      app.reachable.value = false;
      await h.wait(300);
      app.reachable.value = true;
      await h.wait(900);
      expect(find.byTooltip('Album options'), findsNothing);
      await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    }),
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
