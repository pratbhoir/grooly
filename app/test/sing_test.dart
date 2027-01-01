// Switches Punjabi lyrics to English letters and back while the song plays.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:grooly/main.dart';
import 'package:grooly/player/player.dart';

import 'harness.dart';

void main() {
  final h = Harness(1989)..hooks();
  testWidgets(
    'English letters',
    (tester) => h.run(tester, () async {
      await tester.pumpWidget(RepaintBoundary(key: h.key, child: const Starter()));
      await h.until(find.text('Scan code'), 'Connect');
      final app = await h.signIn();
      final albums = await app.api.albums(0, sort: 'name');
      final ember = await app.api.album(albums.items.firstWhere((a) => a.title == 'Ember Season').id);
      final clay = ember.tracks.firstWhere((t) => t.title == 'Clay');
      await app.player.playAll([clay], const PlaySource('', 'Songs', 'Songs'));
      await h.until(find.byTooltip('Pause'), 'mini player');
      await h.press(find.text('Clay').last, 'player');
      await h.press(find.text('Lyrics').hitTestable(), 'Lyrics');
      await h.until(find.text('ਅੱਜ ਮੌਸਮ ਬਹੁਤ ਸੋਹਣਾ ਹੈ'), 'Punjabi');
      await h.shot('60-original');
      await h.press(find.text('Abc'), 'Abc');
      await h.until(find.text('Ajj mausam bahut sohna hai'), 'English letters');
      expect(find.text('ਅੱਜ ਮੌਸਮ ਬਹੁਤ ਸੋਹਣਾ ਹੈ'), findsNothing);
      await app.player.seek(const Duration(seconds: 11));
      await h.wait(900);
      await h.shot('61-letters');
      // Tapping a line still jumps to it.
      await h.press(find.text('Daily da routine aa').hitTestable(), 'line');
      expect(app.player.audio.position.inSeconds, inInclusiveRange(16, 18));
      await h.size(360, 740, text: 1.6);
      await h.shot('62-large');
      await h.size(412, 915);
      await h.press(find.text('Abc'), 'Abc');
      await h.until(find.text('ਅੱਜ ਮੌਸਮ ਬਹੁਤ ਸੋਹਣਾ ਹੈ'), 'Punjabi again');
      await h.press(find.text('Abc'), 'Abc');
      // With the server gone, lyrics seen before still open, and quickly. The server would take 5 seconds,
      // and drawing the page again takes up to one on a slow computer.
      await h.demo('/demo/lyrics?hang=1');
      var clock = Stopwatch()..start();
      expect((await app.findLyrics(clay).first).lyrics!.lines.length, 18);
      expect(clock.elapsedMilliseconds, lessThan(2000), reason: 'slow server');
      await h.demo('/demo/lyrics?hang=0');
      app.reachable.value = false;
      clock = Stopwatch()..start();
      expect((await app.findLyrics(clay).last).lyrics!.lines.length, 18);
      expect(clock.elapsedMilliseconds, lessThan(2000), reason: 'no server');
      app.reachable.value = true;
      // English lyrics have nothing to switch.
      await app.player.playAll([ember.tracks.firstWhere((t) => t.title == 'Slow Fire')], const PlaySource('', 'S', 'S'));
      await h.wait(1500);
      expect(find.text('Abc'), findsNothing);
      await h.press(find.byTooltip('Close lyrics'), 'close');
      await h.press(find.byTooltip('Close player'), 'close');
      await h.press(find.text('Home'), 'Home');
      await h.press(find.byTooltip('Settings').hitTestable(), 'Settings');
      await h.shot('63-settings');
      // Nothing answers at all: the page itself still shows the words.
      await h.press(find.byTooltip('Back').hitTestable(), 'back');
      h.server.kill();
      await app.api.ping();
      expect(app.reachable.value, isFalse);
      await app.player.playAll([clay], const PlaySource('', 'Songs', 'Songs'));
      await h.until(find.text('Clay'), 'mini player');
      await h.press(find.text('Clay').last, 'player');
      await h.press(find.text('Lyrics').hitTestable(), 'Lyrics');
      await h.until(find.text('Ajj mausam bahut sohna hai'), 'saved lyrics');
    }),
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
