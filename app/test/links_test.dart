// Reads links to an artist and an album as a listener would. Pictures of the page go to build/screens.
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:grooly/core/models.dart';
import 'package:grooly/main.dart';
import 'package:material_ui/material_ui.dart';

import 'harness.dart';

void main() {
  test('answers of servers that know nothing of artists still work', () {
    final l = Look.of({'name': 'Mix', 'source': 'YouTube playlist', 'many': true, 'songs': <Object?>[]}, (_) => []);
    expect((l.artist, l.by, l.picture, l.releases.length), (false, '', '', 0));
  });

  final h = Harness(1997)..hooks();
  testWidgets(
    'links',
    (tester) => h.run(tester, () async {
      await tester.pumpWidget(RepaintBoundary(key: h.key, child: const Starter()));
      await h.until(find.text('Scan code'), 'Connect');
      await h.signIn();
      final go = GoRouter.of(tester.element(find.text('Jump back in')));

      // Shared from YouTube Music.
      go.go('/home/requests?text=${Uri.encodeQueryComponent('https://music.youtube.com/@thelanterns?si=x&drli=1')}');
      await h.until(find.text('The Lanterns').hitTestable(), 'the artist');
      await h.wait(1200);
      await h.shot('95-artist-link');
      expect(find.text('YouTube Music artist, 7 top songs'), findsOneWidget);
      Future<void> down(Finder f) async {
        await tester.scrollUntilVisible(f, 200, scrollable: find.byType(Scrollable).hitTestable().first);
        await h.wait(700);
      }

      await down(find.text('Show all 7'));
      expect(find.text('Lantern song 5'), findsOneWidget);
      expect(find.text('Lantern song 6'), findsNothing);
      await down(find.text('Tide'));
      await h.shot('96-artist-albums');
      expect(find.text('EP, 2018'), findsOneWidget);
      expect(tester.getTopLeft(find.text('Albums')).dy, lessThan(tester.getTopLeft(find.text('Singles and EPs')).dy));

      // Into an album and back, with the button and the way the phone goes back.
      for (final system in [false, true]) {
        await down(find.text('Night Boats'));
        await h.press(find.text('Night Boats'), 'the album');
        await h.until(find.text('Low Water').hitTestable(), 'its songs');
        expect(find.text('YouTube Music album, The Lanterns, 2 songs').hitTestable(), findsOneWidget);
        expect(find.text('Ask for 2 songs'), findsOneWidget);
        await h.shot('97-album-link');
        if (system) {
          await tester.binding.handlePopRoute();
          await h.wait(500);
        } else {
          await h.press(find.text('The Lanterns').hitTestable(), 'back');
        }
        expect(find.text('YouTube Music artist, 7 top songs'), findsOneWidget);
      }

      // An album that cannot be read says so, and the artist is still there.
      await down(find.text('Tide'));
      await h.press(find.text('Tide'), 'the single');
      await h.until(find.textContaining('This link cannot be read').hitTestable(), 'the reason');
      await h.shot('98-not-read');
      await h.press(find.text('The Lanterns').hitTestable(), 'back');
      expect(find.textContaining('This link cannot be read'), findsNothing);

      // Small phone, large letters.
      await h.size(360, 640, text: 2);
      await h.shot('99-artist-large');
      await down(find.text('Tide'));
      await h.shot('99-artist-large-albums');
      await h.size(412, 915);
      await tester.binding.handlePopRoute();
      await h.wait(700);
      expect(find.text('Jump back in').hitTestable(), findsOneWidget);
    }),
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
