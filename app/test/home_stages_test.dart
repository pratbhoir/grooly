// The home page of each kind of listener, on a pretend server. Pictures go to build/screens.
import 'package:flutter_test/flutter_test.dart';
import 'package:grooly/core/app.dart';
import 'package:grooly/core/models.dart';
import 'package:grooly/core/session.dart';
import 'package:grooly/main.dart';
import 'package:grooly/player/player.dart';
import 'package:grooly/widgets/bars.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'harness.dart';

void main() {
  final h = Harness(2005)..hooks();
  testWidgets(
    'the home page of each kind of listener',
    (tester) => h.run(tester, () async {
      await h.demo('/demo/mixes?on=1');
      await tester.pumpWidget(RepaintBoundary(key: h.key, child: const Starter()));
      await h.signIn();
      await h.size(390, 844);
      final page = find.byType(Scrollable).hitTestable().first;
      double y(String t) => tester.getTopLeft(find.text(t, skipOffstage: false).first).dy;
      Future<void> stage(int n) async {
        await h.demo('/demo/home?on=$n');
        h.app.library.value++;
        await h.wait(1200);
      }

      Future<void> top() async {
        await tester.drag(page, const Offset(0, 5000));
        await h.wait(700);
      }

      Future<void> see(Finder f) async {
        for (var i = 0; i < 30 && f.hitTestable().evaluate().isEmpty; i++) {
          await tester.drag(page, const Offset(0, -220));
          await h.wait(350);
        }
      }

      // New: a welcome, no history, and artists to choose.
      await stage(1);
      await h.until(find.text('5,200 songs, ready to play'), 'the welcome');
      expect(find.text('Recently played'), findsNothing);
      expect(find.text('Jump back in'), findsNothing);
      await h.shot('s1-new');
      await h.press(find.text('Choose artists you like'), 'the chooser');
      await h.until(find.text('None chosen yet'), 'the chooser');
      final faces = find.byWidgetPredicate((w) => w is Semantics && w.properties.selected != null && w.properties.button == true && w.properties.label != null);
      await h.until(faces, 'artists');
      await h.wait(900);
      await tester.tap(faces.at(0));
      await tester.tap(faces.at(1));
      await h.wait(300);
      expect(find.text('2 chosen'), findsOneWidget);
      await h.shot('s2-choose');
      await tester.enterText(find.byType(TextField).last, 'zzzz');
      await h.until(find.text('No artist here has that name.'), 'nothing found');
      await h.size(360, 640, text: 2);
      await h.wait(400);
      await tester.enterText(find.byType(TextField).last, '');
      await h.wait(900);
      await h.shot('s2-choose-large');
      await h.size(390, 844);
      await h.press(find.text('Save'), 'Save');
      await h.until(find.text('Saved. 2 artists in your favourites.'), 'what was saved');
      await h.until(find.text('Change artists (2)'), 'the page knows');
      expect(await h.app.api.likedArtists(), hasLength(2));
      await h.wait(500);
      await h.press(find.text('Undo'), 'Undo');
      await h.until(find.text('Choose artists you like'), 'as before');

      // The card goes away, also on the server, and comes back.
      await see(find.byTooltip('Close: Bring a playlist'));
      await h.shot('s3-card');
      await h.press(find.byTooltip('Close: Bring a playlist'), 'close');
      await h.until(find.text('Undo'), 'Undo');
      await h.wait(500);
      expect(find.text('Bring a playlist'), findsNothing);
      expect((await h.app.api.homeInfo())!.closed, {'bring'});
      await h.wait(500);
      await h.press(find.text('Undo'), 'Undo');
      await h.wait(900);
      expect((await h.app.api.homeInfo())!.closed, isEmpty);
      await top();

      // Just started: the last song, the way to the mixes, then what was played.
      await stage(2);
      await h.until(find.text('Play again'), 'the last song');
      await h.shot('s4-start');
      expect(find.text('Last played today'), findsOneWidget);
      expect(find.text('14 of 100'), findsOneWidget);
      expect(y('Your own mixes are on the way'), lessThan(y('Recently played')));
      expect(find.text('From a newer server'), findsNothing);

      // Regular: mixes first, as bars.
      // The first mix is there after a play: it takes the place of the card without anybody asking.
      await h.demo('/demo/mixes?on=2');
      await h.demo('/demo/home?on=3');
      h.app.plays.counted.value++;
      await h.until(find.text('Made for you'), 'the mixes');
      expect(y('Made for you'), lessThan(y('Recently played')));
      expect(find.byType(BarsArt), findsWidgets);
      expect(find.text('Your own mixes are on the way'), findsNothing);
      await h.shot('s5-regular');
      await see(find.text('New in your library'));
      await h.shot('s6-regular-lower');
      await top();

      // The song goes to the player at the bottom, and leaves the top of the page.
      await h.press(find.text('Play again'), 'Play again');
      await h.wait(600);
      expect(find.text('Play again'), findsNothing);
      expect(h.app.player.now.value.queue, hasLength(1));
      await h.shot('s7-playing');
      await h.press(find.text('Shuffle all'), 'Shuffle all');
      await h.wait(900);
      final n = h.app.player.now.value;
      expect(n.shuffled, isTrue);
      expect(n.queue.length, greaterThan(20));
      expect(n.source.told, {'kind': 'song', 'id': n.queue.first.track.id});

      // A song put in the queue keeps its own name, also after the queue is saved.
      final extra = n.queue[3].track;
      await h.app.player.playNext(extra);
      expect(h.app.player.now.value.queue[1].via, extra.id);
      h.app.player.setFavorite(extra.id, true);
      expect(h.app.player.now.value.queue[1].via, extra.id);

      // A mix opens from the row, and its plays name it.
      await tester.tap(find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Mix 1, Made by Grooly'));
      await h.until(find.byTooltip('Shuffle'), 'the mix');
      await h.wait(900);
      await h.shot('s8-mix');
      await tester.pageBack();
      await h.wait(700);
      await h.app.player.playAll([extra], const PlaySource('playlist:auto:mix1', 'playlist', 'Mix 1'));
      await h.wait(5600);
      await h.app.player.playAll([extra], PlaySource.none);
      await h.wait(900);
      final plays = (await h.demo('/demo/log') as Map)['plays'] as List;
      expect((plays.last as Map)['from'], {'kind': 'mix', 'id': 'mix1'});

      // Favourites from the row open the favourites page.
      final hearts = find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Favourites, Playlist');
      await see(hearts);
      await h.press(hearts, 'favourites');
      await h.wait(900);
      expect(find.text('Recently played').hitTestable(), findsNothing);
      await tester.pageBack();
      await h.wait(700);

      await h.size(360, 640, text: 2);
      await h.shot('s9-large');
      await h.size(800, 1200);
      await h.shot('s10-tablet');
      await h.size(390, 844);

      // Out of reach: nothing that would not work.
      await top();
      final signedIn = h.app.api.session!;
      h.app.api.session = Session(base: 'http://127.0.0.1:9', token: 'x', user: signedIn.user, server: signedIn.server);
      h.app.library.value++;
      await h.until(find.textContaining('Can\'t reach your server'), 'the note');
      await h.wait(900);
      expect(find.text('Shuffle all'), findsNothing);
      expect(find.text('Recently played', skipOffstage: false), findsWidgets);
      await h.shot('s11-away');
      h.app.api.session = signedIn;
      await h.app.api.ping();
      await h.until(find.text('Shuffle all'), 'the server is back');
      await h.app.player.forget();
      await h.wait(900);

      for (final (i, t) in [(4, 'Find your way back in'), (5, '5,200 songs, ready to play'), (6, 'Pick something below, or let Grooly choose.'), (7, 'No music yet')]) {
        await stage(i);
        await h.until(find.text(t), t);
        await h.shot('s1$i-stage');
        if (i == 6) {
          expect(find.textContaining('hoose artists'), findsNothing);
          expect(find.text('Bring a playlist', skipOffstage: false), findsNothing);
        }
      }
      // An older server keeps the page it had.
      await h.demo('/demo/home?on=0');
      h.app.library.value++;
      await h.until(find.text('Jump back in'), 'the page for older servers');
      // The rows from before stay until the new ones are here.
      for (var i = 0; i < 40 && find.byType(BarsArt).evaluate().isNotEmpty; i++) {
        await h.wait(100);
      }
      expect(find.byType(BarsArt), findsNothing);
      expect(ProviderScope.containerOf(tester.element(find.text('Jump back in'))).read(homeProvider).value, isA<List<HomeRow>>());
    }),
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
