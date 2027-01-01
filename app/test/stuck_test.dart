// After asking for a playlist, the Library and the message about it must still answer.
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:grooly/main.dart';
import 'package:grooly/screens/request.dart';
import 'package:material_ui/material_ui.dart';

import 'harness.dart';

void main() {
  final h = Harness(2008)..hooks();
  testWidgets(
    'the library answers after a request',
    (tester) => h.run(tester, () async {
      await h.demo('/demo/wishes?on=1');
      await tester.pumpWidget(RepaintBoundary(key: h.key, child: const Starter()));
      await h.until(find.text('Scan code'), 'Connect');
      final app = await h.signIn();
      final router = GoRouter.of(tester.element(find.text('Jump back in')));
      final library = find.text('Library').hitTestable();

      Future<void> ask(int n) async {
        router.go('/library/requests?text=${Uri.encodeQueryComponent('https://open.spotify.com/playlist/$n')}');
        await h.until(find.text('Ask for 2 songs'), 'the songs');
        await tester.ensureVisible(find.text('Ask for 2 songs'));
        await h.wait(300);
        await tester.tap(find.text('Ask for 2 songs').hitTestable());
        await h.until(find.text('Open').hitTestable(), 'the message');
      }

      // The tab leads back to its first page, also from a list inside it.
      await ask(1);
      await tester.tap(library.last);
      await h.wait(700);
      for (final list in ['Playlists', 'Albums', 'Artists', 'Folders']) {
        await h.press(find.text(list), list);
        await h.until(find.byTooltip('Clear filter').hitTestable(), '$list open');
        await tester.tap(library.last);
        await h.until(find.text('Favourites').hitTestable(), 'the first page of the library after $list');
        expect(find.byTooltip('Clear filter'), findsNothing);
      }
      // Coming from another tab, the list is still open.
      await h.press(find.text('Playlists'), 'playlists');
      await h.press(find.text('Home'), 'home');
      await tester.tap(find.text('Library').hitTestable().last);
      await h.until(find.byTooltip('Clear filter').hitTestable(), 'the list as it was left');
      await tester.tap(library.last);
      await h.until(find.text('Favourites').hitTestable(), 'the first page');

      // "Open" works when the page that asked is gone.
      await ask(2);
      await tester.tap(library.last);
      await h.wait(900);
      await tester.tap(find.text('Open').hitTestable());
      await h.until(find.byType(RequestScreen).hitTestable(), 'the request');

      // The same link shared again is read again: after sending it, and while its songs are shown.
      const link = 'https://open.spotify.com/playlist/3';
      app.shared.value = link;
      await h.until(find.text('Ask for 2 songs'), 'the shared songs');
      await tester.ensureVisible(find.text('Ask for 2 songs'));
      await h.wait(300);
      await tester.tap(find.text('Ask for 2 songs').hitTestable());
      await h.until(find.text('Open').hitTestable(), 'the message');
      expect(find.text('Ask for 2 songs'), findsNothing);
      for (var i = 0; i < 2; i++) {
        app.shared.value = link;
        await h.wait(700);
        await h.until(find.text('Ask for 2 songs'), 'the same songs again');
        expect(find.text(link), findsOneWidget);
      }
    }),
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
