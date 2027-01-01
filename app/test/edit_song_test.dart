// One song on a server that saves it all at once: typed, found online, its cover, and its file.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:grooly/downloads/downloads.dart';
import 'package:grooly/main.dart';
import 'package:grooly/screens/edit_song.dart';
import 'package:grooly/screens/find_online.dart';

import 'harness.dart';

void main() {
  final h = Harness(2003)..hooks();
  testWidgets(
    'one place for song details',
    (tester) => h.run(tester, () async {
      await tester.pumpWidget(RepaintBoundary(key: h.key, child: const Starter()));
      await h.until(find.text('Scan code'), 'Connect');
      final app = await h.signIn(), api = app.api;
      await h.demo('/demo/edits?on=1');
      final go = GoRouter.of(tester.element(find.text('Jump back in')));
      Finder field(String k) => find.byKey(ValueKey(k));
      String text(String k) => tester.widget<TextField>(field(k)).controller!.text;
      Future<void> see(Finder f) async {
        await h.until(f, 'the field');
        await tester.ensureVisible(f);
        await h.wait(200);
      }

      Future<void> type(String k, String v) async {
        await see(field(k));
        await tester.enterText(field(k), v);
        await h.wait(200);
      }

      Finder button(String t) => find.widgetWithText(FilledButton, t);
      bool can(String t) => tester.widget<FilledButton>(button(t)).onPressed != null;
      Future<void> hide() async {
        FocusManager.instance.primaryFocus?.unfocus();
        await h.wait(400);
      }

      Future<Map<String, dynamic>> sent() async => Map<String, dynamic>.from((await h.demo('/demo/saves') as List).last as Map);
      final all = (await api.albums(0, sort: 'name')).items, low = all.firstWhere((a) => a.title == 'Low Tide');
      final salt = (await api.album(low.id)).tracks.firstWhere((t) => t.title == 'Salt');
      app.downloads.value = SavedState({salt.id: Saved(track: salt, state: SaveState.done, groups: const {}, at: 1)}, const {});

      // The details first, with both ways on from there.
      go.go('/home/album/${low.id}');
      await h.press(find.byTooltip('More options for Salt'), 'its menu');
      await h.press(find.text('Song details'), 'details');
      await h.until(find.text('Find online'), 'the buttons');
      await h.shot('s01-details');

      // Typing: the box is off, and says what it would write.
      await h.press(find.text('Edit details'), 'edit');
      await h.until(field('title'), 'the form');
      await h.wait(600);
      await h.shot('s02-form');
      expect(can('Save'), isFalse);
      expect(find.textContaining('Off: only Grooly shows'), findsOneWidget);
      await type('title', 'Salt Water');
      await type('year', '2001');
      await hide();
      expect(find.text('For all 6 songs of the album\nIn the file: 2024'), findsOneWidget);
      await see(field('title'));
      await h.shot('s03-typed');
      await h.press(find.byKey(const ValueKey('file')), 'the box');
      expect(find.textContaining('02 Salt.wav: title and year. The files of the other songs on the album stay as they are.'), findsOneWidget);
      expect(can('Save to 1 file'), isTrue);
      await h.shot('s04-box');
      await h.press(find.byKey(const ValueKey('file')), 'the box again');

      // Going back asks first. Then it is saved in Grooly only.
      await tester.binding.handlePopRoute();
      await h.until(find.text('Discard your changes?'), 'the question');
      await h.press(find.text('Back'), 'stay');
      await h.press(button('Save'), 'save');
      await h.until(find.text('Saved in Grooly'), 'what was done');
      await h.until(find.textContaining('Other apps still read the old title and year'), 'what the file lacks');
      expect(app.downloads.value.songs[salt.id]!.track.title, 'Salt Water');
      expect((await sent())['file'], isFalse);
      await h.shot('s05-saved');
      await h.press(find.text('Save in the file'), 'into the file');
      await h.until(find.textContaining('Most other apps show it too'), 'the file is done');
      await h.shot('s06-in-file');

      // Online: a song that is probably another one has nothing ticked.
      await h.press(find.text('Find online'), 'find');
      await h.until(find.text('Salt Water (Remaster)'), 'results');
      await h.shot('s07-results');
      await h.press(find.byTooltip('Play your song'), 'play my song');
      await h.until(find.byTooltip('Pause your song'), 'it plays');
      await h.press(find.textContaining('likely not yours'), 'the long one');
      expect(find.text('This is probably another song'), findsOneWidget);
      expect(can('Tick a detail first'), isFalse);
      await h.shot('s08-far');
      await tester.binding.handlePopRoute();
      await h.wait(400);
      await h.press(find.text('Salt Water (Remaster)'), 'the right one');
      await h.shot('s09-choose');
      bool on(String k) => tester.widget<CheckboxListTile>(find.byKey(ValueKey('use $k'), skipOffstage: false)).value!;
      expect((on('title'), on('album')), (true, false));
      await see(find.byKey(const ValueKey('use album')));
      await h.press(find.byKey(const ValueKey('use album')), 'its album');
      expect(find.text('Moves only this song to another album'), findsOneWidget);
      await h.press(find.byKey(const ValueKey('use album')), 'not its album');
      await h.press(find.byType(FilledButton), 'use them');
      await h.until(find.textContaining('found online, not saved yet'), 'the filled form');
      expect((text('title'), text('album')), ('Salt Water (Remaster)', 'Low Tide'));
      await h.wait(500);
      await h.shot('s10-filled');
      await h.press(find.text('Undo online details'), 'undo them');
      expect(text('title'), 'Salt Water');
      expect(can('Save'), isFalse);

      // A cover found online, for the whole album.
      final turn = api.coverUrl(low.id, 'large');
      await h.press(find.text('Change cover'), 'cover');
      await h.until(find.text('Rain Tape'), 'covers');
      await h.wait(600);
      await h.shot('s11-covers');
      expect(find.text('No Picture'), findsNothing);
      await h.press(find.text('Rain Tape'), 'that one');
      await h.until(find.text('Shown on all 6 songs of “Low Tide”'), 'the new cover');
      await h.press(find.byKey(const ValueKey('file')), 'the box');
      await h.shot('s12-cover');

      // The file cannot be written: it is saved in Grooly, and can be tried again.
      await h.demo('/demo/edits?on=3');
      await h.press(button('Save to 1 file'), 'save');
      await h.until(find.text('Saved in Grooly, but not in the file'), 'what went wrong');
      expect(api.coverUrl(low.id, 'large'), isNot(turn));
      await h.shot('s13-failed');
      await h.demo('/demo/edits?on=1');
      await h.press(find.text('Try the file again'), 'again');
      await h.until(find.text('Saved in the file too'), 'done');
      await h.press(find.text('Undo the last change'), 'undo');
      await h.until(find.text('Undone'), 'undone');

      // A picture from the phone.
      const pictures = MethodChannel('app.grooly/picture');
      final m = tester.binding.defaultBinaryMessenger;
      m.setMockMethodCallHandler(pictures, (_) async => throw PlatformException(code: 'unread', message: 'This picture cannot be read.'));
      await h.press(find.text('Edit details'), 'edit');
      await h.press(find.text('Change cover'), 'cover');
      await h.press(find.text('Choose from this phone'), 'choose');
      await h.until(find.text('This picture cannot be read.'), 'the reason');
      m.setMockMethodCallHandler(pictures, (_) async => dot);
      await h.press(find.text('Choose from this phone'), 'choose');
      await h.until(find.text('Undo cover change'), 'the picture in the form');
      await h.press(button('Save'), 'save');
      await h.until(find.text('Saved in Grooly'), 'saved');
      expect((await sent())['cover'], {'picture': 'sent'});

      // Somebody else changes the title meanwhile. What was typed here stays.
      await h.press(find.text('Edit details'), 'edit');
      await type('genre', 'Shanty');
      await h.demo('/demo/clash?song=${salt.id}');
      await hide();
      await h.press(button('Save'), 'save');
      await h.until(find.text('The title of this song was changed in the meantime.'), 'the notice');
      expect((text('title'), text('genre')), ('Salt Water II', 'Shanty'));
      await h.shot('s14-clash');
      await see(find.text('Put back all of the file’s details'));
      await h.press(find.text('Put back all of the file’s details'), 'all of the file');
      expect(text('title'), 'Salt Water');
      await h.press(button('Save'), 'save');
      await h.until(find.text('Saved in Grooly'), 'saved');
      expect((await sent())['all'], isTrue);

      // From the menu in the player, into a locked folder; a slow and busy search; and a server that says no.
      await h.demo('/demo/edits?on=2');
      go.go('/home/album/${low.id}');
      await h.press(find.byTooltip('More options for Gulls'), 'menu');
      await h.press(find.text('Edit details'), 'edit');
      await h.until(find.text('How to allow it'), 'the locked folder');
      await h.shot('s15-locked');
      await h.press(find.text('How to allow it'), 'how');
      await h.shot('s16-how');
      await h.press(find.text('Check again'), 'still closed');
      await h.until(find.text('Grooly still may not write there.'), 'the answer');
      await h.demo('/demo/edits?on=1');
      await h.press(find.text('Check again'), 'open now');
      await h.until(find.textContaining('Off: only Grooly'), 'the box can be ticked');
      await h.demo('/demo/finds?on=2');
      await h.press(find.text('Find online'), 'find');
      await h.until(find.textContaining('Still looking'), 'word that it takes long');
      await h.until(find.text('One of the music databases is busy'), 'the busy notice');
      await h.demo('/demo/finds?on=3');
      await h.press(find.byTooltip('Search'), 'search');
      await h.until(find.textContaining('do not answer right now'), 'the problem');
      await h.demo('/demo/finds?on=1');
      await tester.enterText(field('seek'), 'nothing like it');
      await h.press(find.text('Try again'), 'again');
      await h.until(find.textContaining('Nothing found.'), 'nothing');
      await h.press(find.byTooltip('Close'), 'close');
      expect(find.byType(EditSongScreen), findsOneWidget);
      await type('title', 'Gulls at Noon');
      await hide();
      await h.press(button('Save'), 'save');
      await h.until(find.text('Saved in Grooly'), 'the message');
      await h.wait(500);
      expect(find.text('Gulls at Noon'), findsWidgets);
      await h.press(find.text('Undo'), 'undo');
      await h.until(find.text('Undone'), 'undone');
      await h.until(find.text('Gulls'), 'the old name');

      // Switched off: it is asked first.
      await h.demo('/demo/finds?on=0');
      go.go('/home/details/${salt.id}');
      await h.press(find.text('Find online'), 'find');
      await h.until(find.text('Switch it on'), 'the question');
      await h.shot('s17-off');
      await h.press(find.text('Switch it on'), 'yes');
      await h.until(find.byIcon(Icons.chevron_right_rounded), 'results');
      await h.press(find.byTooltip('Close'), 'close');
      expect(find.byType(EditSongScreen), findsNothing, reason: 'looking online was all that was asked for');

      // A small phone with very large letters, and one on its side.
      for (final (name, w, tall, letters) in [('large', 360.0, 640.0, 2.0), ('small', 320.0, 568.0, 1.0), ('side', 800.0, 360.0, 1.0), ('tablet', 1000.0, 1300.0, 1.0)]) {
        await h.size(w, tall, text: letters);
        await h.wait(400);
        await h.shot('s20-$name-details');
        await h.press(find.text('Find online'), 'find');
        await h.until(find.textContaining('(Remaster)'), 'results');
        await h.shot('s21-$name-results');
        await see(find.textContaining('(Remaster)').first);
        await h.press(find.textContaining('(Remaster)'), 'one');
        await h.shot('s22-$name-choose');
        await h.press(find.byType(FilledButton), 'use');
        await h.until(find.textContaining('not saved yet'), 'form');
        await h.shot('s23-$name-form');
        await see(field('lang'));
        await h.shot('s24-$name-end');
        await see(find.text('Change cover'));
        await h.press(find.text('Change cover'), 'cover');
        await h.wait(700);
        await h.shot('s25-$name-cover');
        await h.press(find.byTooltip('Close'), 'close');
        await h.press(find.byTooltip('Close'), 'close');
        await h.press(find.text('Discard'), 'discard');
      }
      await h.size(412, 915);

      // Nobody but the owner is offered any of it.
      await h.demo('/demo/owner?on=0');
      app.reachable.value = false;
      await h.wait(300);
      app.reachable.value = true;
      await h.until(find.textContaining('Only the owner'), 'the member page');
      expect((find.text('Edit details').evaluate().length, find.text('Find online').evaluate().length), (0, 0));
      await h.shot('s30-member');
      expect(find.byType(FindOnlineScreen), findsNothing);
      await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    }),
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

/// The smallest PNG there is: one grey dot.
final dot = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVR4nGNoAAAAggCBd81ytgAAAABJRU5ErkJggg==');
