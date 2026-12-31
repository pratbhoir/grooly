// The home page: what it offers and in which order, and how it looks. Pictures go to build/screens.
import 'package:flutter_test/flutter_test.dart';
import 'package:grooly/core/answers.dart';
import 'package:grooly/core/api.dart';
import 'package:grooly/core/models.dart';
import 'package:grooly/main.dart';
import 'package:grooly/widgets/common.dart';
import 'package:material_ui/material_ui.dart';

import 'harness.dart';

Album album(int n) => Album(id: '$n', title: 'Album $n', artists: const [], image: '');
Track track(int n) =>
    Track(id: '$n', title: 'Song $n', album: '', albumId: '$n', artists: const [], seconds: 1, filepath: 'a.mp3', image: '');
Playlist auto(String key) => Playlist(id: '$autoMark$key', name: key);

List<HomeRow> page({List<Playlist> autos = const [], int recent = 0, int repeated = 0, List<int> fresh = const []}) =>
    homeRows(
      autos: autos,
      recent: [for (var i = 1; i <= recent; i++) album(i)],
      repeated: [for (var i = 1; i <= repeated; i++) track(i)],
      artists: const [],
      fresh: [for (final i in fresh) album(i)],
    );

void main() {
  group('the order of the page', () {
    List<String> titles(List<HomeRow> l) => [for (final r in l) r.title];
    Iterable<String> ids(List<HomeRow> l, String id) =>
        l.firstWhere((r) => r.id == id).items.map((i) => (i as Album).id);

    test('goes back first, then lists, new albums and most played', () {
      expect(titles(page(autos: [auto('lang:Hindi')], recent: 3, repeated: 4, fresh: [20])),
          ['Jump back in', 'Browse your library', 'New in your library', 'You play these most']);
    });

    test('calls the lists made for someone only when their plays made one', () {
      for (final k in ['mix1', 'mix3', 'top', 'repeat', 'back', 'best']) {
        expect(titles(page(autos: [auto('genre:Pop'), auto(k)])), ['Made for you'], reason: k);
      }
      for (final k in ['new', 'lang:English', 'genre:Dance', 'decade:1990', 'genre:top']) {
        expect(titles(page(autos: [auto(k)])), ['Browse your library'], reason: k);
      }
    });

    test('does not offer as new what is offered to go back to', () {
      expect(ids(page(recent: 8, fresh: [1, 6, 7, 20]), 'recently_added'), ['7', '20']);
      // With one recent album there is no grid, so nothing is held back.
      expect(ids(page(recent: 1, fresh: [1, 20]), 'recently_added'), ['1', '20']);
      // The Library tab still gets every recent album.
      expect(ids(page(recent: 8), 'recently_played'), hasLength(8));
    });

    test('shows most played only from four songs on', () {
      expect(titles(page(repeated: 3)), isEmpty);
      expect(titles(page(repeated: 4)), ['You play these most']);
    });
  });

  final h = Harness(1999)..hooks();
  testWidgets(
    'the home page',
    (tester) => h.run(tester, () async {
      await h.demo('/demo/mixes?on=1');
      await tester.pumpWidget(RepaintBoundary(key: h.key, child: const Starter()));
      await h.signIn();
      await h.size(390, 844);
      await h.until(find.text('Browse your library'), 'the lists');
      await h.wait(1500);
      await h.shot('h1-home');

      for (final p in ['Downloads', 'Favourites', 'Playlists']) {
        expect(tester.getRect(find.text(p)).right, lessThan(390), reason: p);
      }
      for (final p in ['Albums', 'Artists', 'Folders']) {
        expect(find.widgetWithText(Pill, p), findsNothing);
      }
      final top = tester.getTopLeft(find.text('Jump back in')).dy;
      final lists = tester.getTopLeft(find.text('Browse your library')).dy;
      expect(top, lessThan(lists));
      // The whole row of lists is on the screen, above the mini player and the tabs.
      expect(tester.getRect(find.text('34 songs in your library')).bottom, lessThan(844 - 100));

      double fade() => tester.widget<Opacity>(find.byKey(const ValueKey('status-fade'))).opacity;
      final page = find.byType(Scrollable).hitTestable().first;
      expect(fade(), 0);
      await tester.drag(page, const Offset(0, -330));
      await h.wait(900);
      expect(fade(), 1);
      await h.shot('h2-home-scrolled');
      await tester.drag(page, const Offset(0, -900));
      await h.wait(900);
      await h.shot('h3-home-bottom');
      await tester.drag(page, const Offset(0, 3000));
      await h.wait(900);
      expect(fade(), 0);

      // Lists made from plays change what the row is called.
      await h.demo('/demo/mixes?on=2');
      h.app.library.value++;
      await h.until(find.text('Made for you'), 'made for you');
      await h.shot('h4-home-mixes');

      await h.size(360, 640, text: 2);
      await h.shot('h5-home-large');
      await tester.drag(page, const Offset(0, -300));
      await h.wait(900);
      await h.shot('h6-home-large-scrolled');
      await h.size(412, 915);
      await tester.drag(page, const Offset(0, 3000));
      await h.wait(900);

      // A tile opens its album.
      final grid = find.ancestor(of: find.text('Jump back in'), matching: find.byType(Column)).first;
      final tile = find.descendant(of: grid, matching: find.byType(InkWell)).first;
      await h.press(tile, 'a recent album');
      await h.until(find.byTooltip('Download album'), 'the album');
    }),
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
