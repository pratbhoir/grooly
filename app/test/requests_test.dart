// Follows and answers requests for music. Pictures of the pages go to build/screens.
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:grooly/core/models.dart';
import 'package:grooly/core/requests.dart';
import 'package:grooly/main.dart';
import 'package:grooly/screens/request.dart';
import 'package:grooly/widgets/common.dart';
import 'package:grooly/widgets/requests.dart';
import 'package:material_ui/material_ui.dart';

import 'harness.dart';

Wish _wish(Map<String, Object?> more) => Wish.of({'id': '1', 'by': 'Kabir', 'state': 'approved', 'total': 12, 'archived': 0, ...more});

void main() {
  test('says how far a request is', () {
    final w = _wish({'here': 6, 'waiting': 4, 'look': 1, 'left': 1, 'new': 2});
    expect(howFar(w, getting: 1), '6 of 12 ready · 1 downloading · 3 waiting · 1 left out');
    expect(howFar(w, still: 'paused'), '6 of 12 ready · 4 paused · 1 left out');
    expect(whatNeeds(w, owner: true), '1 needs you · 2 added to the playlist');
    expect(whatNeeds(w, owner: false), '1 being looked at by the owner · 2 added to the playlist');
    expect(howFar(_wish({'state': 'declined', 'reason': 'Too long'})), 'Not approved: "Too long"');
    expect(howFar(_wish({'state': 'ready', 'here': 12})), 'Ready · 12 of 12 songs');
  });

  test('sorts requests', () {
    expect(groupOf(_wish({'state': 'ready'})), WishGroup.ready);
    expect(groupOf(_wish({'state': 'ready', 'reported': 1})), WishGroup.open);
    expect(groupOf(_wish({'state': 'declined'})), WishGroup.rejected);
    expect(groupOf(_wish({'state': 'declined', 'archived': 5})), WishGroup.archive);
  });

  test('tracking starts when the owner agrees', () {
    final asked = _wish({'state': 'asked', 'follow': 'ask', 'wanted': true});
    expect((isTracked(asked), inTracked(asked), asked.tracks), (false, false, true));
    final again = _wish({'state': 'ready', 'follow': '', 'wanted': true, 'stopped': true});
    expect((isTracked(again), inTracked(again), groupOf(again)), (false, true, WishGroup.open));
    expect(whatNeeds(again, owner: true), 'Kabir wants it tracked');
    expect(whatNeeds(again, owner: false), '');
    final on = _wish({'state': 'ready', 'follow': 'ask'});
    expect((isTracked(on), groupOf(on), on.tracks), (true, WishGroup.ready, false));
    expect(howTracked(on, owner: true, now: DateTime(2026)), 'New songs wait for you · the first look comes soon');
  });

  test('says what deleting ends and what stays', () {
    List<String> say(List<Wish> l, String me, {required bool owner}) =>
        [for (final x in whatDeleting(l, me: me, owner: owner)) '${x.stays ? '+' : '-'}${x.text}'];
    final going = _wish({'here': 14, 'playlist': '7', 'follow': 'auto'}), asked = _wish({'state': 'asked', 'here': 1});
    expect(say([going], 'Asha', owner: true), [
      '-Songs that are not here yet are not downloaded',
      '-Tracking stops: songs added to the playlist later are not noticed',
      '-Kabir will not see it any more either',
      '+14 songs and the playlist stay',
    ]);
    expect(say([asked], 'Kabir', owner: false), ['-The owner does not see it any more', '+1 song stays']);
    expect(say([asked, going], 'Asha', owner: true).last, '+Songs that are here and the playlist stay');
    expect((canDelete(going, owner: true), canDelete(going, owner: false), canDelete(asked, owner: false)), (true, false, true));
  });

  test('answers of older servers still work', () {
    final w = Wish.of({'id': '1', 'by': 'Kabir', 'state': 'approved', 'total': 3, 'here': 1});
    expect((w.full, w.archived, w.note, groupOf(w)), (false, false, '', WishGroup.open));
    expect(Look.of({'songs': <Object?>[]}, (_) => []).modern, isFalse);
  });

  test('tells what happened', () {
    Told e(String kind, {String who = '', int n = 0, int m = 0, String words = ''}) =>
        Told(DateTime(2026), kind, who: who, n: n, m: m, words: words);
    String say(Told e) => whatHappened(e, me: 'Asha', by: 'Kabir');
    expect(say(e('asked', who: 'Kabir', n: 1)), 'Kabir asked for 1 song');
    expect(say(e('approved', who: 'Asha', n: 5, m: 2)), 'You approved 5 songs and left out 2');
    expect(say(e('found', n: 3, m: 3, words: 'Spotify')), '3 songs were added on Spotify. Wait for the owner');
    expect(say(e('follow', who: 'Asha', words: 'auto')), 'You switched on tracking. New songs of Kabir\'s playlist come by themselves');
  });

  final h = Harness(1995)..hooks();
  testWidgets(
    'requests',
    (tester) => h.run(tester, () async {
      await h.demo('/demo/wishes?on=1');
      await tester.pumpWidget(RepaintBoundary(key: h.key, child: const Starter()));
      await h.until(find.text('Scan code'), 'Connect');
      final app = await h.signIn();
      final go = GoRouter.of(tester.element(find.text('Jump back in')));
      Finder onPage(String t) => find.descendant(of: find.byType(RequestScreen), matching: find.text(t));
      Future<void> down(Finder f) async {
        await tester.scrollUntilVisible(f, 160, scrollable: find.byType(Scrollable).hitTestable().first);
        await h.wait(500);
      }

      Future<void> back() async {
        await tester.binding.handlePopRoute();
        await h.wait(700);
      }

      // What became of a request is said on any page.
      await h.until(find.text('"Sunday Morning" is ready'), 'the news');

      // The owner's list.
      go.go('/home/requests');
      await h.until(find.text('Open 4'), 'the groups');
      await h.wait(3500);
      await h.shot('r01-list');
      expect(find.text('for "Evening Drive"', skipOffstage: false), findsNothing);
      expect(find.text('The Lanterns · for "Evening Drive"'), findsOneWidget);
      await h.press(find.text('Pause all'), 'pause');
      await h.until(find.text('Downloads are paused'), 'paused');
      await h.press(find.text('Continue'), 'continue');
      await h.until(find.text('62%'), 'going on');

      // A request somebody waits for: choose songs and approve.
      await down(find.text('Goa on Saturday'));
      await h.shot('r02-list-asked');
      await h.press(find.text('Goa on Saturday'), 'the request');
      await h.until(find.text('6 of 6 new songs chosen'), 'its songs');
      await h.shot('r03-review');
      expect(onPage('"For the trip on Saturday, if you can"'), findsOneWidget);
      expect(find.text('Already here'), findsNWidgets(2));
      expect(find.text('Downloads to /music/Downloads as MP3'), findsOneWidget);
      expect(find.text('Kabir also wants this playlist tracked'), findsOneWidget);
      expect(find.text('New songs wait until you approve them.'), findsOneWidget);
      await h.press(find.text('Don\'t track'), 'no tracking');
      expect(find.text('Songs added to the playlist later are not noticed.'), findsOneWidget);
      await h.press(find.text('Tidal'), 'one song');
      expect(find.text('Approve 5 songs'), findsOneWidget);
      await h.size(360, 640, text: 2);
      await h.shot('r04-review-large');
      await h.size(412, 915);
      await h.press(find.text('Approve 5 songs'), 'approve');
      await h.until(onPage('2 of 8 ready · 5 waiting · 1 left out'), 'the approved request');
      await h.shot('r05-approved');
      await h.press(find.text('Left out 1'), 'those left out');
      await h.press(find.byTooltip('Options for Tidal'), 'options');
      await h.press(find.text('Get it after all'), 'get it');
      await h.until(onPage('2 of 8 ready · 6 waiting'), 'the song in the queue');
      await h.press(find.text('Stop the rest'), 'stop');
      await h.press(find.text('Stop the rest').last, 'yes');
      await h.until(onPage('Ready · 2 of 8 songs · 6 left out'), 'stopped');
      await h.press(find.text('Archive'), 'archive');
      await h.until(find.text('Bring back'), 'archived');
      await back();

      // One that is arriving.
      await tester.drag(find.byType(Scrollable).hitTestable().first, const Offset(0, 900));
      await h.wait(600);
      await h.press(find.text('The Lanterns · for "Evening Drive"'), 'what is downloading');
      await h.until(find.text('Play 6 songs'), 'the request');
      await h.wait(3500);
      await h.shot('r06-arriving');
      await h.press(find.text('Play 6 songs'), 'play');
      await h.until(find.byTooltip('Pause'), 'mini player');
      expect(app.player.now.value.queue.length, 6);
      expect(app.player.now.value.source.name, 'Evening Drive');
      await h.press(find.text('Needs you 1'), 'what needs somebody');
      await h.shot('r07-needs');
      await h.press(find.byTooltip('Options for Harbour Lights'), 'options');
      await h.shot('r08-song');
      await h.press(find.text('Choose a recording'), 'choose');
      await h.until(find.text('Name and length fit'), 'recordings');
      await h.shot('r09-recordings');
      await h.size(360, 640, text: 2);
      await h.shot('r10-recordings-large');
      await h.size(412, 915);
      await h.press(find.text('Use').first, 'use');
      await h.until(onPage('6 of 12 ready · 1 downloading · 4 waiting · 1 left out'), 'chosen');
      await down(find.text('Automatic'));
      await h.press(find.text('Automatic'), 'automatic');
      await h.until(find.textContaining('Up to 50 new songs a week'), 'what it does');
      await h.press(find.text('Check now'), 'check');
      await h.until(find.text('No new songs'), 'the answer');
      await down(find.text('What happened'));
      await tester.drag(find.byType(Scrollable).hitTestable().first, const Offset(0, -900));
      await h.shot('r11-history');
      await h.size(360, 640, text: 2);
      await tester.drag(find.byType(Scrollable).hitTestable().first, const Offset(0, 9000));
      await h.shot('r12-arriving-large');
      for (var i = 0; i < 9; i++) {
        await tester.drag(find.byType(Scrollable).hitTestable().first, const Offset(0, -420));
        await h.wait(200);
      }
      await h.shot('r13-arriving-large-end');
      await h.size(412, 915);
      await back();

      // Songs added to a playlist later, and a request that is rejected, reopened.
      await tester.drag(find.byType(Scrollable).hitTestable().first, const Offset(0, 900));
      await down(find.text('Running'));
      await h.press(find.text('Running'), 'the playlist');
      await h.until(find.text('2 songs were added to the playlist'), 'the new songs');
      await h.shot('r14-added');
      await h.press(find.text('Look and approve').hitTestable(), 'look');
      await h.until(find.text('2 of 2 new songs chosen'), 'the new songs');
      await back();
      await h.press(find.text('No thanks').hitTestable(), 'no');
      await h.press(find.text('Leave them out'), 'leave out');
      await h.until(onPage('Ready · 2 of 4 songs · 2 left out'), 'without them');
      await back();
      await tester.drag(find.byType(Scrollable).hitTestable().first, const Offset(0, 900));
      await h.press(find.textContaining('Rejected '), 'rejected ones');
      await down(find.text('Everything Ever'));
      await h.press(find.text('Everything Ever'), 'one of them');
      await h.press(find.text('Reopen'), 'reopen');
      await h.until(find.text('29 of 29 new songs chosen'), 'its songs');
      await h.shot('r15-reopened');
      await h.press(find.text('Reject'), 'reject');
      await h.press(find.text('Too many songs'), 'the reason');
      await h.shot('r15-reject');
      await h.press(find.text('Reject').last, 'reject');
      await h.until(onPage('Not approved: "Too many songs"'), 'rejected');
      await back();

      // The tracked ones: stop one, and answer somebody who asks for it.
      await tester.drag(find.byType(Scrollable).hitTestable().first, const Offset(0, 900));
      await h.press(find.textContaining('Tracked ').hitTestable(), 'the tracked ones');
      await h.until(find.text('Tracked 3'), 'how many');
      await h.shot('r21-tracked');
      expect(find.text('Goa on Saturday'), findsNothing);
      await down(find.text('Running'));
      await h.press(find.text('Running'), 'a tracked one');
      await h.press(find.text('Archive').hitTestable(), 'archive');
      await h.until(find.text('Stop tracking "Running" too?'), 'the question');
      await h.shot('r22-untrack');
      await h.press(find.text('Archive and stop tracking'), 'stop');
      await h.until(find.text('Bring back'), 'archived');
      expect(onPage('Tracked'), findsNothing);
      await back();
      await tester.drag(find.byType(Scrollable).hitTestable().first, const Offset(0, 900));
      await down(find.text('Late Shift'));
      await h.press(find.text('Late Shift'), 'one that asks');
      await h.until(find.text('Kabir would like this playlist tracked'), 'the wish');
      await h.shot('r23-wish');
      await h.press(find.text('Ask me first'), 'yes, but ask');
      await h.until(find.text('4 songs were added meanwhile'), 'what was missed');
      await h.shot('r24-missed');
      await h.size(360, 640, text: 2);
      await h.shot('r25-missed-large');
      await h.size(412, 915);
      await h.press(find.text('Show me those too'), 'those too');
      await h.until(find.text('1 song was added to the playlist'), 'the new song');
      expect(find.text('Kabir would like this playlist tracked'), findsNothing);
      await h.wait(3500);
      await h.shot('r26-tracked-one');
      await back();

      // Deleting, and Undo. Nothing is lost by looking at the question.
      Future<List<String>> names() async => [for (final w in await app.api.wishes(everyone: true)) w.name];
      Future<void> gone() async {
        for (var i = 0; i < 40 && find.text('Evening Drive').hitTestable().evaluate().isNotEmpty; i++) {
          await h.wait(150);
        }
        expect(find.text('Evening Drive').hitTestable(), findsNothing);
      }

      await tester.drag(find.byType(Scrollable).hitTestable().first, const Offset(0, 900));
      Future<void> slide(Finder f, double by) async {
        for (var i = 0; i < 12 && f.hitTestable().evaluate().isEmpty; i++) {
          await tester.drag(find.byType(PillStrip).hitTestable().first, Offset(by, 0));
          await h.wait(300);
        }
      }

      await slide(find.textContaining('Archive '), -80);
      await h.press(find.textContaining('Archive ').hitTestable(), 'the archive');
      await h.shot('r29-archive');
      final before = await names();
      await down(find.text('Empty the archive'));
      await h.press(find.text('Empty the archive'), 'empty it');
      await h.press(find.text('Keep'), 'keep');
      expect(await names(), before);
      await tester.drag(find.byType(Scrollable).hitTestable().first, const Offset(0, 900));
      await h.wait(500);
      await slide(find.textContaining('Open '), 80);
      await h.press(find.textContaining('Open ').hitTestable(), 'the open ones');
      await down(find.byTooltip('Options for Evening Drive'));
      await h.press(find.byTooltip('Options for Evening Drive'), 'its menu');
      await h.shot('r30-menu');
      await h.press(find.text('Delete'), 'delete');
      expect(find.text('Songs that are not here yet are not downloaded'), findsOneWidget);
      await h.shot('r31-delete');
      await h.size(360, 640, text: 2);
      await h.shot('r32-delete-large');
      await h.size(412, 915);
      await h.wait(500);
      await h.press(find.text('Stop and delete'), 'yes');
      await h.until(find.text('"Evening Drive" was deleted'), 'deleted');
      await gone();
      await h.shot('r33-deleted');
      await h.press(find.text('Undo'), 'undo');
      await h.until(find.text('Evening Drive').hitTestable(), 'back');
      expect(await names(), before);
      await h.press(find.text('Evening Drive'), 'the request');
      await h.until(find.text('Stop the rest'), 'its page');
      await h.wait(3500);
      await h.shot('r34-page');
      await slide(find.text('Delete'), -80);
      await h.press(find.text('Delete'), 'delete');
      await h.press(find.text('Stop and delete'), 'yes');
      await h.until(find.text('"Evening Drive" was deleted'), 'deleted from its page');
      await gone();
      expect(find.byType(RequestScreen), findsNothing);
      await h.press(find.text('Undo'), 'undo');
      await h.until(find.text('Evening Drive').hitTestable(), 'back again');
      go.go('/library');
      await h.until(find.text('Requests'), 'the row in the library');
      await h.wait(3500);
      await h.shot('r35-library');
      expect(find.byType(WaitingCount), findsWidgets);
      go.go('/home');
      await h.wait(500);

      // Somebody who is not the owner.
      await h.demo('/demo/owner?on=0');
      await app.signOut();
      await h.until(find.text('Scan code'), 'Connect');
      await h.signIn();
      final again = GoRouter.of(tester.element(find.text('Jump back in')));
      again.go('/home/requests');
      await h.until(find.text('Your requests'), 'own requests');
      await h.shot('r16-mine');
      expect(find.text('Goa on Saturday'), findsNothing);
      await h.press(find.text('Evening Drive'), 'the request');
      await h.until(find.text('Play 6 songs'), 'its songs');
      await h.wait(3500);
      await h.shot('r17-mine-one');
      expect(find.text('Pause'), findsNothing);
      expect(find.text('Stop the rest'), findsNothing);
      await h.press(find.byWidgetPredicate((w) => w is IconButton && (w.tooltip ?? '').startsWith('Options for')).at(2), 'options');
      await h.press(find.text('This is the wrong song'), 'wrong');
      await h.until(find.text('The owner was told'), 'told');
      await h.shot('r18-told');
      await back();
      await h.press(find.text('Not approved 1'), 'what was not approved');
      await h.press(find.text('Too Much'), 'the request');
      await h.press(find.text('Choose fewer and ask again'), 'fewer');
      await h.press(find.text('Two'), 'without one');
      await h.shot('r19-fewer');
      await h.press(find.text('Ask for 2 songs'), 'ask again');
      await h.until(onPage('Waiting for the owner · 0 already here · 2 to get'), 'asked again');
      await h.press(find.text('Cancel'), 'cancel');
      await h.press(find.text('Cancel the request'), 'yes');
      await h.until(find.text('Not approved 0'), 'the list without it');
      await h.press(find.text('Current 2'), 'the current ones');
      expect(find.byType(Stages), findsNWidgets(2));

      // The owner switched tracking off here, so it can only be asked for.
      await h.press(find.text('Sunday Morning'), 'a finished one');
      await down(find.text('Ask the owner to track it'));
      await h.press(find.text('Ask the owner to track it'), 'ask');
      await h.until(find.text('You asked for tracking. The owner has not answered yet.'), 'asked');
      await h.shot('r27-asked-tracking');
      await h.press(find.text('Take it back'), 'take back');
      await h.until(find.text('Ask the owner to track it'), 'taken back');
      await back();

      // Asking: leave a song out.
      again.go('/home/requests?text=${Uri.encodeQueryComponent('https://music.youtube.com/browse/0')}');
      await h.until(find.text('Ask for 2 songs'), 'the album');
      await h.press(find.byTooltip('Leave out Low Water'), 'leave out');
      expect(find.text('Ask for 1 song'), findsOneWidget);
      await h.shot('r20-leave-out');
      expect(find.text('Track this playlist'), findsNothing);

      // A playlist can be tracked, and is not unless somebody says so.
      again.go('/home/requests?text=${Uri.encodeQueryComponent('https://open.spotify.com/playlist/1')}');
      await h.until(find.text('Track this playlist'), 'the switch');
      SwitchListTile track() => tester.widget(find.widgetWithText(SwitchListTile, 'Track this playlist'));
      expect(track().value, isFalse);
      await h.press(find.text('Track this playlist'), 'track');
      expect(track().value, isTrue);
      await h.wait(3500);
      await h.shot('r28-track');
    }),
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
