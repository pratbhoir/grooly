// Walks through the whole app, takes a picture of each screen, and checks playing.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:grooly/main.dart';

import 'harness.dart';

void main() {
  final h = Harness(1986)..hooks();
  testWidgets(
    'walk through the app',
    (tester) => h.run(tester, () async {
      await tester.pumpWidget(RepaintBoundary(key: h.key, child: const Starter()));
      await h.until(find.text('Scan code'), 'Connect');
      await h.shot('01-connect');

      await h.press(find.text('Type the address'), 'address');
      await tester.enterText(find.byType(TextField).at(0), 'http://127.0.0.1:${h.port}');
      await tester.enterText(find.byType(TextField).at(1), 'demo');
      await tester.enterText(find.byType(TextField).at(2), 'wrong');
      await h.press(find.text('Connect'), 'button');
      await h.until(find.text('The name or password is not right.'), 'password message');
      await h.shot('02-wrong-password');
      await tester.enterText(find.byType(TextField).at(2), 'demo');
      await h.press(find.text('Connect'), 'button');
      await h.until(find.text('Jump back in'), 'Home');
      await h.wait(1500);
      await h.shot('03-home');

      final app = h.app;
      await h.press(find.text('Night Drive'), 'a song');
      await h.until(find.byTooltip('Pause'), 'mini player');
      expect(app.player.now.value.track!.title, 'Night Drive');
      await h.wait(1200);
      await h.shot('04-home-playing');

      await h.press(find.byTooltip('Next song'), 'next');
      expect(app.player.now.value.index, greaterThan(0));
      // The first albums have the most colour, so the player is shown with one of them.
      final album = await app.api.albums(0, sort: 'name');
      final low = await app.api.album(album.items.firstWhere((a) => a.title == 'Low Tide').id);
      await h.press(find.text('Library'), 'Library tab');
      await h.shot('05-library');
      await h.press(find.text('Albums'), 'Albums');
      await h.wait(1200);
      await h.shot('06-albums');
      await tester.scrollUntilVisible(find.text('Ember Season'), 300, scrollable: find.byType(Scrollable).last);
      await h.press(find.text('Ember Season'), 'album');
      await h.until(find.byTooltip('Download album'), 'album page');
      await h.wait(1200);
      await h.shot('07-album');
      await h.press(find.text('Slow Fire'), 'song');
      expect(app.player.now.value.source.code, startsWith('album:'));
      await h.press(find.byTooltip('More options for Clay'), 'menu');
      await h.shot('08-menu');
      await h.press(find.text('Play next'), 'play next');
      expect(app.player.now.value.upNext.first.track.title, 'Clay');
      expect(app.player.now.value.track!.title, 'Slow Fire');
      await h.wait(3500);

      await h.press(find.text('Slow Fire').last, 'mini player');
      await h.until(find.byTooltip('Close player'), 'Now Playing');
      await h.wait(1200);
      await h.shot('09-playing');
      await h.press(find.byTooltip('Shuffle is off'), 'shuffle');
      expect(app.player.now.value.shuffled, isTrue);
      expect(app.player.now.value.track!.title, 'Slow Fire');
      await h.press(find.byTooltip('Shuffle is on'), 'shuffle');
      expect(app.player.now.value.track!.title, 'Slow Fire');
      await tester.tap(find.textContaining('Up next', findRichText: true).hitTestable().first);
      await h.until(find.byTooltip('Close queue'), 'queue');
      await h.shot('10-queue');
      final last = app.player.now.value.queue.length - 1;
      final title = app.player.now.value.queue[last].track.title;
      await app.player.move(last, app.player.now.value.index + 1);
      expect(app.player.now.value.upNext.first.track.title, title);
      await h.press(find.byTooltip('Close queue'), 'close');

      await app.player.playAll(low.tracks, app.player.now.value.source, start: 0);
      await h.wait(1000);
      await h.shot('11-playing-blue');
      await h.press(find.text('Lyrics'), 'Lyrics');
      await h.until(find.byTooltip('Close lyrics'), 'lyrics page');
      await app.player.seek(const Duration(seconds: 31));
      await h.wait(1200);
      await h.shot('12-lyrics');
      await h.press(find.byTooltip('Close lyrics'), 'close');
      // Leaves the player and opens a page under it.
      await h.press(find.byTooltip('More options'), 'menu');
      await h.press(find.text('Go to artist'), 'artist');
      await h.until(find.text('Top songs'), 'artist page');
      expect(find.byTooltip('Close player'), findsNothing);
      await h.wait(1200);
      await h.shot('13-artist');
      await h.press(find.byTooltip('Back'), 'back');
      await h.until(find.byTooltip('Download album'), 'album page again');

      await h.press(find.text('Search').last, 'Search tab');
      await h.shot('15-search');
      // The keyboard stays open when the first results come, and when the text is cleared.
      await tester.showKeyboard(find.byType(TextField));
      final box = tester.state(find.byType(EditableText));
      void typing(String when) {
        expect(tester.state(find.byType(EditableText)), same(box), reason: 'the text box was made anew $when');
        expect(tester.testTextInput.isVisible, isTrue, reason: 'the keyboard closed $when');
      }

      tester.testTextInput.enterText('m');
      await h.until(find.text('Songs'), 'results for one letter');
      await h.wait(400);
      typing('after the first letter');
      await tester.tap(find.byTooltip('Clear'));
      await h.wait(400);
      typing('after clearing');
      await tester.enterText(find.byType(TextField), 'mara');
      await h.until(find.text('Songs'), 'results');
      await h.wait(1200);
      await h.shot('16-results');
      FocusManager.instance.primaryFocus?.unfocus();

      await h.press(find.text('Home').last, 'Home tab');
      await h.press(find.byTooltip('Settings'), 'Settings');
      await h.shot('17-settings');
      await tester.drag(find.byType(CustomScrollView).last, const Offset(0, -900));
      await h.wait(500);
      await h.press(find.text('Playback checks'), 'checks');
      await h.press(find.text('Look through my library'), 'look');
      await h.until(find.textContaining('WAV,'), 'file types');
      await h.shot('18-checks');
      await h.press(find.byTooltip('Back'), 'back');
      await h.press(find.byTooltip('Back'), 'back');

      // Large text on a small phone.
      await h.size(360, 640, text: 2);
      await h.shot('19-large-home');
      await tester.tap(find.text('Harbour Lights').hitTestable().last);
      await h.until(find.byTooltip('Close player'), 'Now Playing');
      await h.shot('20-large-playing');
      await h.press(find.byTooltip('Close player'), 'close');
      await h.size(412, 915);

      // The server goes away.
      h.server.kill();
      await app.api.ping();
      await h.wait(1000);
      expect(app.reachable.value, isFalse);
      await h.shot('21-away');
      expect(app.player.now.value.queue, isNotEmpty);
    }),
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
