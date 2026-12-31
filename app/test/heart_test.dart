// Tapping the cover twice makes a song a favourite, and covers nobody has look the same everywhere.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:grooly/core/tint.dart';
import 'package:grooly/core/turns.dart';
import 'package:grooly/main.dart';
import 'package:grooly/player/player.dart';
import 'package:grooly/screens/playing.dart';
import 'package:grooly/widgets/cover.dart';
import 'package:grooly/widgets/heart.dart';

import 'harness.dart';

void main() {
  test('albums have the colour the web client gives them', () {
    expect(['116', '1', '', '42', 'बारिश'].map(hueOf), [189, 296, 217, 319, 68]);
    for (final id in ['116', '1', '42', '900']) {
      expect(contrastWithWhite(tintFor(id).main), greaterThanOrEqualTo(7));
    }
  });
  test('artists without a picture show their first letters', () {
    expect(
      ['Mara Voss', 'The Quiet Kilns', 'Fern & Hollow', 'Jay-Z', 'prince', 'मीरा और दोस्त', '!!!', ''].map(initials),
      ['MV', 'QK', 'FH', 'JZ', 'P', 'मीऔ', '', ''],
    );
  });
  test('the source of the music is not said twice', () {
    expect(playingFrom('Home', 'Jump back in'), 'Playing from home');
    expect(playingFrom('Home', 'Home'), 'Playing from');
    expect(playingFrom('', 'Salt'), 'Now playing');
  });
  test('favourites are saved in the order they were chosen', () async {
    final t = Turns(), sent = <String>[];
    var shown = false, busy = 0;
    void show(bool on) => shown = on;
    Future<void> Function() save(String what, {bool fail = false}) => () async {
          expect(++busy, 1);
          await Future<void>.delayed(const Duration(milliseconds: 80));
          busy--;
          sent.add(what);
          if (fail) throw const FormatException('away');
        };
    Future<void> soon() => Future.delayed(const Duration(milliseconds: 1));

    final first = t.set('a', true, save('put'), show);
    await soon();
    await Future.wait([first, t.set('a', false, save('skipped'), show), t.set('a', true, save('again'), show)]);
    expect(sent, ['put', 'again']);
    expect(shown, isTrue);
    await expectLater(t.set('a', false, save('del', fail: true), show), throwsFormatException);
    expect(shown, isTrue, reason: 'goes back to what the server has');
    final failing = t.set('a', false, save('del', fail: true), show);
    await soon();
    await Future.wait([failing, t.set('a', true, save('put'), show)]);
    expect(shown, isTrue);
  });

  final h = Harness(1998)..hooks();
  testWidgets(
    'the heart on the cover',
    (tester) => h.run(tester, () async {
      final buzz = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
        if (c.method == 'HapticFeedback.vibrate') buzz.add(c.arguments);
        return null;
      });
      await tester.pumpWidget(RepaintBoundary(key: h.key, child: const Starter()));
      await h.press(find.text('Type the address'), 'address');
      await tester.enterText(find.byType(TextField).at(0), 'http://127.0.0.1:${h.port}');
      await tester.enterText(find.byType(TextField).at(1), 'demo');
      await tester.enterText(find.byType(TextField).at(2), 'demo');
      await h.press(find.text('Connect'), 'button');
      await h.until(find.text('Jump back in'), 'Home');
      final app = h.app, api = app.api;
      Future<void> play(String album) async {
        final a = (await api.albums(0, sort: 'name')).items.firstWhere((a) => a.title == album);
        await app.player.playAll((await api.album(a.id)).tracks, PlaySource('album:${a.id}', 'album', album));
        await h.wait(700);
      }

      Future<void> taps(int n, {int gap = 90, Offset by = Offset.zero}) async {
        final at = tester.getCenter(find.byType(HeartCover)) + by;
        for (var i = 0; i < n; i++) {
          if (i > 0) await h.wait(gap);
          await tester.tapAt(at);
        }
      }

      bool full() => tester.widget<IconButton>(find.ancestor(of: find.byIcon(Icons.favorite_rounded), matching: find.byType(IconButton)).first).isSelected ?? false;
      bool filled() => find.descendant(of: find.byType(HeartButton), matching: find.byIcon(Icons.favorite_rounded)).evaluate().isNotEmpty && full();
      Future<List<String>> liked() async => [for (final t in await api.favorites()) t.title];

      await play('White Album Test');
      await h.press(find.text('Blank Page').last, 'mini player');
      await h.until(find.byType(HeartButton), 'the player');
      expect(find.text('Favourite'), findsNothing, reason: 'the button is beside the title');
      expect(tester.getBottomRight(find.text('Sleep timer')).dx, lessThan(412), reason: 'nothing is cut off');
      await h.shot('h01-player');

      await taps(1);
      await h.wait(500);
      expect(app.isFavorite(app.player.now.value.track!), isFalse, reason: 'one tap does nothing');

      // Added: the button says so at once and fills when the heart lands.
      await taps(2, by: const Offset(-60, 30));
      await h.wait(60);
      expect(find.byTooltip('Remove from favourites'), findsOneWidget);
      expect(filled(), isFalse);
      await h.shot('h02-pop', 140);
      await h.shot('h03-flight', 250);
      await h.wait(900);
      expect(filled(), isTrue);
      expect(await liked(), ['Blank Page']);
      expect(buzz, ['HapticFeedbackType.lightImpact']);
      await h.shot('h04-added');

      // Taken out, then brought back.
      await taps(2);
      await h.shot('h05-breaks', 260);
      await h.wait(800);
      expect(find.text('Removed “Blank Page” from favourites').hitTestable(), findsOneWidget);
      await h.shot('h06-removed', 100);
      expect(await liked(), isEmpty);
      // Undo is still there after the song has changed, and changes the right one.
      await app.player.skipToNext();
      await h.wait(600);
      await h.press(find.text('Undo'), 'Undo');
      expect(await liked(), ['Blank Page']);
      expect(find.byTooltip('Add to favourites'), findsOneWidget);

      // Eight quick taps count once.
      await taps(8, gap: 140);
      await h.wait(1300);
      expect((await liked()).toSet(), {'Blank Page', 'Paper'});
      expect(filled(), isTrue);

      // The song changes while the heart is in the air.
      await play('Low Tide');
      await taps(2);
      await h.wait(400);
      await app.player.skipToNext();
      await h.wait(400);
      expect(find.byTooltip('Add to favourites'), findsOneWidget, reason: 'the new song is no favourite');
      expect(await liked(), contains('Harbour Lights'));

      // A swipe still changes the song, and only that.
      await tester.fling(find.byType(HeartCover), const Offset(-250, 0), 1200);
      await h.wait(600);
      expect(app.player.now.value.track!.title, 'Low Tide');

      // An album without a cover, and less motion.
      await play('बारिश की धुन');
      await h.shot('h07-no-cover');
      expect(find.byType(DrawnCover), findsWidgets);
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      await h.wait(200);
      await taps(2);
      await h.wait(60);
      expect(filled(), isTrue, reason: 'nothing flies, so it fills at once');
      await h.shot('h08-calm', 250);
      await h.wait(1000);
      await taps(2);
      await h.shot('h09-calm-breaks', 300);
      await h.wait(1000);
      tester.platformDispatcher.clearAccessibilityFeaturesTestValue();

      // Large text, a long title, a small phone and one on its side.
      await play('Star Atlas for People Who Get Lost on the Way Home from Work');
      await h.shot('h10-long');
      await h.size(360, 640, text: 2);
      await h.shot('h11-large');
      await taps(2);
      await h.wait(1300);
      expect(filled(), isTrue);
      await h.size(860, 400);
      await h.shot('h12-side');
      await taps(2);
      await h.wait(1200);
      expect(filled(), isFalse);
      await h.size(412, 915);

      // The server goes away: the heart goes back, and a message says so.
      h.server.kill();
      await h.wait(300);
      await taps(2);
      await h.until(find.textContaining('Favourite not changed'), 'the message');
      await h.wait(1200);
      expect(filled(), isFalse);
      await h.shot('h13-away', 100);
      await h.press(find.byTooltip('Close player'), 'close');
      await h.shot('h14-home');
    }),
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
