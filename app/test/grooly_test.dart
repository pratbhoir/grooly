// Runs the app against a real Grooly server with a copy of a small library.
//   GROOLY_SERVER   the server program, by default ../server/bin/grooly.exe
//   GROOLY_MUSIC    a folder made with: go run ./tone/demo FOLDER
// Skipped when either is missing.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:grooly/core/answers.dart';
import 'package:grooly/core/api.dart';
import 'package:grooly/core/home.dart';
import 'package:grooly/core/models.dart';
import 'package:grooly/core/quality.dart';
import 'package:grooly/core/requests.dart';
import 'package:grooly/core/session.dart';
import 'package:grooly/main.dart';
import 'package:grooly/player/levels.dart';
import 'package:grooly/player/player.dart';
import 'package:material_ui/material_ui.dart';

import 'harness.dart';

final _program = Platform.environment['GROOLY_SERVER'] ?? '../server/bin/grooly.exe';
final _music = Platform.environment['GROOLY_MUSIC'] ?? '';

/// The server itself, spoken to the way the web client does.
class _Server {
  static const port = 1997;
  static const base = 'http://127.0.0.1:$port';
  final dir = Directory.systemTemp.createTempSync('grooly_server');
  final password = List.generate(16, (_) => Random.secure().nextInt(36).toRadixString(36)).join();
  late Process process;

  Future<void> start() async {
    // The server reads GROOLY_MUSIC too, and would list the same songs twice.
    process = await Process.start(_program, ['-data', '${dir.path}/data', '-addr', '127.0.0.1:$port'], environment: {'GROOLY_MUSIC': ''});
    process.stderr.transform(utf8.decoder).listen((_) {});
    process.stdout.listen((_) {});
    for (var i = 0; i < 60; i++) {
      try {
        await ask('GET', '/hello');
        return;
      } on SocketException {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
    fail('The server did not start');
  }

  Future<dynamic> ask(String method, String path, {Object? body, String token = ''}) async {
    final c = HttpClient();
    final q = await c.openUrl(method, Uri.parse('$base/api/v1$path'));
    if (token.isNotEmpty) q.headers.set('Authorization', 'Bearer $token');
    if (body != null) q.add(utf8.encode(jsonEncode(body)));
    final r = await q.close();
    final t = await utf8.decodeStream(r);
    c.close();
    if (r.statusCode != 200) throw StateError('$method $path: ${r.statusCode} $t');
    return jsonDecode(t);
  }

  Future<String> library() async {
    final music = Directory('${dir.path}/music');
    for (final f in Directory(_music).listSync(recursive: true).whereType<File>()) {
      final to = File('${music.path}/${f.path.substring(_music.length)}');
      to.parent.createSync(recursive: true);
      f.copySync(to.path);
    }
    final o = (await ask('POST', '/setup', body: {'name': 'Owner', 'password': password}))['token'] as String;
    // On at first on a new server. This test stays away from the internet.
    await ask('PUT', '/server', token: o, body: {'linkSongs': false});
    await ask('PUT', '/downloads', token: o, body: {'on': false});
    await ask('POST', '/folders', token: o, body: {'path': music.absolute.path, 'lang': ''});
    for (var i = 0; i < 100; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      if ((await ask('GET', '/scan', token: o))['running'] == false) break;
    }
    await ask('POST', '/users', token: o, body: {'name': 'Asha', 'password': password, 'role': 'member'});
    return o;
  }
}

void main() {
  test('reads .lrc text', () {
    final l = Lyrics.of(readLrc('[ti:x]\n[offset:+500]\r\n[00:02.50][00:08.5]One  two\n[00:04.000]<00:04.00>Three <00:04.80>four\n', timed: true))!;
    expect(l.synced, isTrue);
    expect([for (final e in l.lines) (e.at.inMilliseconds, e.text)], [(2000, 'One two'), (3500, 'Three four'), (8000, 'One two')]);
    expect([for (final w in l.lines[1].words) (w.at.inMilliseconds, w.text)], [(3500, 'Three '), (4300, 'four')]);
    expect(Lyrics.of(readLrc('Just\r\nwords', timed: false))!.lines.last.text, 'words');
    expect(Lyrics.of(readLrc(' ', timed: false)), isNull);
  });

  if (_music.isEmpty || !File(_program).existsSync()) return;
  final h = Harness(1996)..hooks();
  final s = _Server();
  tearDownAll(() async {
    s.process.kill();
    await s.process.exitCode;
    s.dir.deleteSync(recursive: true);
  });

  testWidgets(
    'walk through the app with a Grooly server',
    (tester) => h.run(tester, () async {
      await s.start();
      final owner = await s.library();
      await tester.pumpWidget(RepaintBoundary(key: h.key, child: const Starter()));
      await h.press(find.text('Type the address'), 'address');
      await tester.enterText(find.byType(TextField).at(0), _Server.base);
      await tester.enterText(find.byType(TextField).at(1), 'Asha');
      await tester.enterText(find.byType(TextField).at(2), 'wrong password');
      await h.press(find.text('Connect'), 'button');
      await h.until(find.textContaining('not right'), 'password message');
      await tester.enterText(find.byType(TextField).at(2), s.password);
      await h.press(find.text('Connect'), 'button');
      await h.until(find.text('New in your library'), 'Home');
      final app = h.app, api = app.api;
      expect(api.session!.server, isNotEmpty);
      expect(await api.admin(), isFalse);

      // Every kind of list.
      final albums = await api.albums(0, sort: 'name');
      final low = await api.album(albums.items.firstWhere((a) => a.title == 'Blue Hour').id);
      expect([for (final t in low.tracks) t.title], ['Blue Hour', 'Kitchen Radio', 'Salt', 'Undertow']);
      expect(low.tracks.first.type, 'mp3');
      expect(low.tracks.first.bitrate, greaterThan(0));
      expect(low.album.year, 2021);
      final page = await api.albums(0, limit: 5), rest = await api.albums(5, limit: 50);
      expect({for (final a in [...page.items, ...rest.items]) a.id}.length, albums.items.length);
      expect(rest.total, 5 + rest.items.length);
      final mira = await api.artist(low.album.artists.first.id);
      expect(mira.sections['Albums']!.length, 2);
      expect((await api.artistTracks(mira.artist.id)).length, 9);

      // Folders, one by one and all at once.
      final top = await api.folder('');
      final root = top.folders.single;
      expect(root.path, isNot(contains('\\')));
      final inside = await api.folder(root.path);
      final vale = inside.folders.firstWhere((f) => f.name == 'Mira Vale');
      expect(vale.trackCount, 9);
      expect((await api.folderTracks(vale.path)).length, 9);
      expect((await api.folderTracks(root.path)).length, root.trackCount);
      expect(low.tracks.first.filepath, startsWith('${root.path}/'));

      // Playing, with covers that need the sign-in.
      await h.wait(1500);
      await h.shot('g01-home');
      await app.player.playAll(low.tracks, const PlaySource('', 'Home', 'Home'), start: 0);
      await h.until(find.byTooltip('Pause'), 'mini player');
      final cover = await HttpClient().getUrl(Uri.parse(api.coverUrl(low.album.image, 'medium')!)).then((q) => q.close());
      expect(cover.statusCode, 401);
      final sound = await HttpClient().getUrl(api.fileUri(low.tracks.first)).then((q) {
        api.session!.headers.forEach(q.headers.set);
        q.headers.set('Range', 'bytes=0-99');
        return q.close();
      });
      expect(sound.statusCode, 206);
      expect((await sound.expand((b) => b).toList()).length, 100);

      // Lyrics from the file beside the song.
      await h.press(find.text('Blue Hour').last, 'mini player');
      await h.until(find.byTooltip('Close player'), 'Now Playing');
      await h.wait(1200);
      await h.shot('g02-playing');
      await h.press(find.text('Lyrics'), 'Lyrics');
      await h.until(find.byTooltip('Close lyrics'), 'lyrics page');
      await app.player.seek(const Duration(seconds: 12));
      await h.wait(1500);
      await h.shot('g03-lyrics');
      final words = await app.findLyrics(low.tracks.first).last;
      expect(words.lyrics!.synced, isTrue);
      expect((await app.findLyrics(low.tracks[1]).last).lyrics, isNull);
      await h.press(find.byTooltip('Close lyrics'), 'close');
      await h.press(find.byTooltip('Close player'), 'close');

      // Favourites.
      await app.setFavorite('track', low.tracks[2].id, true);
      await app.setFavorite('album', low.album.id, true);
      expect((await api.favorites()).single.title, 'Salt');
      expect((await api.album(low.album.id)).album.favorite, isTrue);

      // A play is counted once, with its time.
      await app.plays.send();
      app.plays.begin(low.tracks[3]);
      app.plays.finish(170);
      app.plays.begin(null);
      for (var i = 0; i < 30 && app.plays.waiting.value > 0; i++) {
        await h.wait(100);
      }
      expect(app.plays.waiting.value, 0);
      final heard = (await api.playlist(recentList)).tracks;
      expect(heard.map((t) => t.title), contains('Undertow'));
      final week = await api.listening('week');
      expect(week.plays, 1);
      expect(week.parts.length, 7);
      expect(week.topSongs.single.name, 'Undertow');
      expect((await api.albums(0, sort: 'plays')).items.first.title, 'Blue Hour');

      // Playlists, on the pages people use.
      await h.press(find.text('Library').last, 'Library tab');
      await h.wait(800);
      await h.shot('g04-library');
      final road = await api.createPlaylist('Road');
      await api.addToPlaylist(road.id, [for (final t in low.tracks) t.id]);
      await expectLater(api.addToPlaylist(road.id, [low.tracks.first.id]), throwsA(isA<ServerSaid>().having((e) => e.status, 'status', 409)));
      Future<List<String>> titles() async => [for (final t in (await api.playlist(road.id)).tracks) t.title];
      var p = await api.playlist(road.id);
      await api.moveInPlaylist(road.id, p.tracks[3], p.tracks[0]);
      expect(await titles(), ['Undertow', 'Blue Hour', 'Kitchen Radio', 'Salt']);
      await api.moveInPlaylist(road.id, p.tracks[3], null);
      expect(await titles(), ['Blue Hour', 'Kitchen Radio', 'Salt', 'Undertow']);
      app.lists.value++;
      await h.press(find.text('Playlists').first, 'Playlists');
      await h.press(find.text('Road'), 'the playlist');
      await h.press(find.byTooltip('Edit songs'), 'edit');
      await h.press(find.byTooltip('Remove Kitchen Radio'), 'remove');
      await h.wait(900);
      expect(await titles(), ['Blue Hour', 'Salt', 'Undertow']);
      await h.press(find.text('Undo'), 'undo');
      await h.wait(1200);
      expect(await titles(), ['Blue Hour', 'Kitchen Radio', 'Salt', 'Undertow']);
      await h.press(find.text('Done'), 'done');
      await h.shot('g05-playlist');
      await api.pinPlaylist((await api.playlist(road.id)).info);
      await api.renamePlaylist((await api.playlist(road.id)).info, 'Road trip');
      final mine = (await api.playlists()).single;
      expect((mine.name, mine.pinned, mine.count), ('Road trip', true, 4));
      app.lists.value++;
      await h.press(find.byTooltip('Back').hitTestable(), 'back');

      // Correcting names, which only the owner may do.
      {
        final salt = low.tracks.firstWhere((t) => t.title == 'Salt');
        await expectLater(api.edit([salt.id], {'title': 'No'}), throwsA(isA<ServerSaid>().having((e) => e.status, 'status', 403)));
        final member = api.session!;
        api.session = Session(base: member.base, token: owner, user: 'Owner', server: member.server);
        final one = await api.editSong(salt.id);
        expect((one.values['title'], one.values['album'], one.files['title'], one.mixed.length), ('Salt', 'Blue Hour', 'Salt', 0));
        await expectLater(api.edit([salt.id], {'year': '9999'}), throwsA(isA<ServerSaid>().having((e) => e.status, 'status', 400)));
        var done = await api.edit([salt.id], {'title': 'Salt Water', 'year': '', 'genre': 'Folk'});
        expect(done.songs, 1);
        expect((await app.namesChanged([salt.id])).single.title, 'Salt Water');
        expect((await api.editSong(salt.id)).files['title'], 'Salt');
        await api.undoEdit(done.id);
        expect((await api.songsById([salt.id])).single.title, 'Salt');
        // A whole album keeps its place when it is renamed; into another one, it is gone until that is undone.
        final id = low.album.id, blue = await api.editAlbum(id);
        expect((blue.ids.length, blue.values['album'], blue.values['albumArtist']), (4, 'Blue Hour', 'Mira Vale'));
        done = await api.edit(blue.ids, {'album': 'Late Hour'});
        expect(((await api.album(id)).album.title, done.songs), ('Late Hour', 4));
        await api.undoEdit(done.id);
        final other = mira.sections['Albums']!.firstWhere((a) => a.id != id);
        done = await api.edit(blue.ids, {'album': other.title});
        await expectLater(api.album(id), throwsA(isA<ServerSaid>().having((e) => e.status, 'status', 404)));
        expect({for (final t in await api.songsById(blue.ids)) t.albumId}, {other.id});
        await api.undoEdit(done.id);
        final again = await api.songsById(blue.ids);
        expect({for (final t in again) t.album}, {'Blue Hour'});
        expect((await api.album(again.first.albumId)).tracks.length, 4);
        api.session = member;
      }

      // Search forgives a typing mistake.
      await h.press(find.text('Search').last, 'Search tab');
      await tester.enterText(find.byType(TextField), 'kitchn radio');
      await h.until(find.textContaining('Showing results for'), 'results');
      await h.wait(900);
      await h.shot('g06-search');
      expect((await api.searchType('mira', 'artists')).single, isA<Artist>());
      FocusManager.instance.primaryFocus?.unfocus();

      // Asking for music with text shared from another app.
      app.shared.value = 'Mira Vale - Salt\nNobody Known - Not Here At All\nMira Vale - Tidal Song';
      await h.until(find.textContaining('already here'), 'what the server found');
      await h.wait(900);
      await h.shot('g07-ask');
      await tester.enterText(find.widgetWithText(TextField, 'Playlist name'), 'Wishes');
      await h.press(find.textContaining('Ask for 2 songs'), 'ask');
      await h.until(find.text('Your requests'), 'the request');
      await h.wait(600);
      await h.shot('g08-asked');
      final wish = (await api.wishes()).single;
      expect((wish.state, wish.here, wish.total, wish.name), ('asked', 1, 3, 'Wishes'));
      expect((await api.playlist(wish.playlist)).waiting, 2);
      await s.ask('POST', '/requests/${wish.id}/approve', token: owner, body: {});
      expect((await api.wishes()).single.state, 'approved');

      // The page of the request, as the person who asked and as the owner read it.
      await h.press(find.text('Wishes'), 'the request');
      await h.until(find.text('Play 1 song'), 'its songs');
      await h.until(find.text('Owner approved 2 songs'), 'what happened');
      await h.wait(600);
      await h.shot('g08-request');
      var one = await api.wishPage(wish.id);
      expect([for (final p in one.songs) p.state], ['here', 'file', 'file']);
      expect((one.wish.full, one.wish.files, one.songs.first.song!.title), (true, 2, 'Salt'));
      await expectLater(api.fetching(), throwsA(isA<ServerSaid>().having((e) => e.status, 'status', 403)));
      expect(Fetching.of(Map<String, dynamic>.from(await s.ask('GET', '/downloads', token: owner) as Map)).on, isFalse);
      expect([for (final n in await api.wishNews()) n.kind], anyOf(isEmpty, ['approved']));
      await s.ask('POST', '/requests/${wish.id}/stop', token: owner, body: {});
      one = await api.wishPage(wish.id);
      expect((one.wish.state, one.wish.left), ('ready', 2));
      await api.wishDo(wish.id, 'archive');
      expect((await api.wishes()).single.archived, isTrue);
      await api.wishDo(wish.id, 'restore');

      // A second one: with a message and one song left out, rejected, and asked for again with fewer.
      final look = await api.look('Mira Vale - Salt\nNobody Known - First\nNobody Known - Second\nNobody Known - Third');
      expect(look.modern, isTrue);
      look.songs.last.off = true;
      final next = await api.wish(look, name: 'More', playlist: false, note: 'For Saturday');
      expect((next.note, next.state), ('For Saturday', 'asked'));
      await s.ask('POST', '/requests/${next.id}/decline', token: owner, body: {'reason': 'Too long'});
      one = await api.wishPage(next.id);
      expect((one.wish.state, one.wish.reason), ('declined', 'Too long'));
      await api.wishDo(next.id, 'again', {'leave': [one.songs.firstWhere((p) => p.title == 'Second').id]});
      one = await api.wishPage(next.id);
      expect(one.wish.state, 'asked');
      expect([for (final e in one.events) whatHappened(e, me: 'Asha', by: 'Asha')], contains('Owner rejected it: "Too long"'));
      expect(await api.waitingWishes(), 0);
      expect(await s.ask('GET', '/requests/waiting', token: owner), {'waiting': 1});
      expect(await api.deleteWishes([next.id]), isTrue);
      expect((await api.wishes()).length, 1);
      await api.undeleteWishes([next.id]);
      expect((await api.wishPage(next.id)).wish.state, 'asked');
      await api.cancelWish(next.id);
      expect((await api.wishes()).length, 1);

      // Tracking: wanted by the person, refused, asked for once more, and switched on by the owner.
      final made = await api.look('Nobody Known - Fourth');
      final list = Look.of({
        'name': 'Road', 'source': 'Spotify playlist', 'link': 'https://open.spotify.com/playlist/1111111111111111111111',
        'songs': [{'title': 'Fourth', 'artist': 'Nobody Known', 'ms': 0, 'song': '0', 'state': 'need', 'found': <Object?>[]}], 'follow': true,
      }, (_) => []);
      expect((made.follow, list.follow), (false, true));
      expect((await api.wish(list, name: 'Untracked', playlist: false)).wanted, isFalse);
      final tracked = await api.wish(list, name: 'Road', playlist: false, follow: true);
      expect((tracked.state, tracked.wanted, tracked.tracks, isTracked(tracked)), ('asked', true, true, false));
      await s.ask('POST', '/requests/${tracked.id}/approve', token: owner, body: {'track': ''});
      one = await api.wishPage(tracked.id);
      expect((one.canFollow, one.wish.stopped, one.wish.wanted, isTracked(one.wish)), (true, true, false, false));
      await api.wishDo(tracked.id, 'follow', {'mode': 'ask'});
      expect((await api.wishPage(tracked.id)).wish.wanted, isTrue);
      await s.ask('POST', '/requests/${tracked.id}/follow', token: owner, body: {'mode': 'ask'});
      one = await api.wishPage(tracked.id);
      expect((one.wish.follow, one.wish.wanted, isTracked(one.wish)), ('ask', false, true));
      await s.ask('POST', '/requests/${tracked.id}/stop', token: owner, body: {});
      await api.wishDo(tracked.id, 'archive', {'untrack': true});
      one = await api.wishPage(tracked.id);
      expect((one.wish.archived, isTracked(one.wish), one.wish.stopped), (true, false, false));

      // The listening page.
      await h.press(find.text('Library').last, 'Library tab');
      await h.press(find.byIcon(Icons.close_rounded), 'clear filter');
      await tester.scrollUntilVisible(find.text('Your listening'), 200, scrollable: find.byType(Scrollable).hitTestable().last);
      await h.press(find.text('Your listening'), 'listening');
      await h.until(find.text('different songs').evaluate().isEmpty ? find.text('song') : find.text('different songs'), 'numbers');
      await h.wait(900);
      await h.shot('g09-listening');
      await h.press(find.text('Month'), 'month');
      await h.press(find.text('Songs').last, 'songs');
      await h.shot('g10-listening-month');
      await h.size(360, 640, text: 2);
      await h.shot('g11-listening-large');
      await h.size(412, 915);
      await h.press(find.byTooltip('Back').hitTestable(), 'back');

      // Lists the server makes, once there is enough to go by.
      final autos = maps(await s.ask('GET', '/autos', token: api.session!.token));
      for (final a in autos.take(3)) {
        final list = await api.playlist('$autoMark${a['key']}');
        expect(list.info.editable, isFalse);
        expect(list.tracks, isNotEmpty);
      }
      expect(autos, isNotEmpty);
      {
        // What a play was started from comes back as that, and cards and artists are kept.
        final list = await api.playlist('$autoMark${autos.first['key']}');
        await app.player.playAll(list.tracks, PlaySource('playlist:${list.info.id}', 'playlist', list.info.name));
        final before = app.plays.counted.value;
        // Long enough to count, without waiting for it.
        app.plays.finish(300);
        await app.player.playAll([list.tracks.last], PlaySource.none);
        app.plays.finish(300);
        await h.wait(1500);
        expect(app.plays.counted.value, greaterThan(before));
        final info = (await api.homeInfo())!;
        expect(info.songs, greaterThan(0));
        final heard = [for (final r in info.recent) switch (r) { Playlist() => r.id, Track() => 'song ${r.id}', _ => '' }];
        stdout.writeln('RECENT $heard, ${info.stage}, last ${info.last?.title}');
        expect(heard, contains(list.info.id));
        expect(heard, contains('song ${list.tracks.last.id}'));
        await api.closeCard('bring', true);
        expect((await api.homeInfo())!.closed, {'bring'});
        await api.closeCard('bring', false);
        expect((await api.homeInfo())!.closed, isEmpty);
        final some = await api.someArtists();
        await app.likeArtists([some.first.id], []);
        expect((await api.likedArtists()).map((a) => a.id), contains(some.first.id));
        await app.likeArtists([], [some.first.id]);
        expect((await api.someArtists(find: some.first.name)).map((a) => a.id), contains(some.first.id));
        expect(await api.anySongs(), isNotEmpty);
      }
      {
        app.library.value++;
        await h.press(find.text('Home').last, 'Home tab');
        await h.press(find.text('Home').last, 'the first page');
        final info = (await api.homeInfo())!;
        final title = listsTitle(info.stage, [for (final a in autos) Playlist(id: '$autoMark${a['key']}', name: '')]);
        await h.until(find.text(title), 'the lists the server makes');
        await h.wait(1200);
        await h.shot('g12-made-for-you');
        await h.press(find.text(autos.first['title'] as String).hitTestable(), 'a mix');
        await h.wait(1200);
        await h.shot('g13-mix');
      }

      // A download with its cover, for which the sign-in is sent too.
      await h.press(find.text('Home').last, 'Home tab');
      await h.press(find.byTooltip('Settings'), 'Settings');
      await h.shot('g14-settings');
      await h.press(find.byTooltip('Back'), 'back');

      // Smaller files, which the server makes itself.
      expect(await api.qualities(), Quality.values);
      Future<(String?, int)> fetch(Uri u) async {
        final q = await HttpClient().getUrl(u);
        api.session!.headers.forEach(q.headers.set);
        final r = await q.close();
        return (r.headers.value('grooly-quality'), (await r.expand((b) => b).toList()).length);
      }

      final whole = await fetch(api.fileUri(low.tracks[1], quality: Quality.original));
      final small = await fetch(api.fileUri(low.tracks[1], quality: Quality.saving, keep: true));
      expect(whole.$1, 'original');
      if (servedAs(low.tracks[1], Quality.saving) == Quality.saving) {
        expect(small.$1, 'saving');
        expect(small.$2, lessThan(whole.$2));
      }
      await h.press(find.byTooltip('Settings'), 'Settings');
      await h.press(find.text('Music quality'), 'quality');
      await h.until(find.text('On mobile data'), 'the choices');
      await h.shot('g15-quality');
      await h.press(find.text('High').first, 'High on Wi-Fi');
      expect(app.settings.value.wifi, Quality.high);
      expect(app.player.quality, Quality.high);
      app.network.value = true;
      expect(app.player.quality, Quality.normal);
      await h.size(360, 640, text: 2);
      await h.shot('g16-quality-large');
      await h.size(412, 915);
      await h.press(find.byTooltip('Back').hitTestable(), 'back');
      await h.press(find.text('Playback').first, 'playback');
      await h.press(find.text('Fade'), 'fade');
      await h.shot('g17-playback');
      await h.size(360, 640, text: 2);
      await h.shot('g18-playback-large');
      await h.size(412, 915);

      // The sleep timer.
      await tester.scrollUntilVisible(find.text('Set'), 200, scrollable: find.byType(Scrollable).hitTestable().last);
      await h.press(find.text('Set'), 'sleep timer');
      await h.press(find.text('30 minutes'), '30 minutes');
      await h.until(find.text('Stops in 30 min'), 'the time left');
      await h.press(find.text('Change'), 'change');
      await h.wait(500);
      await h.shot('g19-sleep');
      await h.press(find.text('5 more min'), '5 more');
      expect(app.player.sleepAt.value!.difference(DateTime.now()).inMinutes, inInclusiveRange(34, 35));
      await h.press(find.text('Turn off'), 'off');
      expect(app.player.sleepAt.value, isNull);
      await h.press(find.byTooltip('Back').hitTestable(), 'back');
      await h.press(find.byTooltip('Back').hitTestable(), 'back');

      // How loud songs are, as the server measured it.
      await s.ask('PUT', '/server', token: owner, body: {'measure': true});
      final main = PretendPlayer.all.first;
      app.settings.change((x) => x.copyWith(fade: false));
      await app.player.playAll([low.tracks[0], low.tracks[1], mira.tracks.last], const PlaySource('', 'Home', 'Home'));
      await h.wait(900);
      app.levels
        ..put(low.tracks[0].id, const Level(gain: -10))
        ..put(low.tracks[1].id, const Level(gain: -4, head: Duration(seconds: 2), tail: Duration(seconds: 3)))
        ..put(mira.tracks.last.id, const Level(gain: -7, head: Duration(milliseconds: 1500)));
      await h.wait(200);
      expect(main.volume, closeTo(.501, .01)); // 6 decibels down
      app.settings.change((x) => x.copyWith(skip: true));
      await app.player.skipToNext();
      await h.wait(400);
      expect(app.player.now.value.index, 1);
      expect(main.volume, closeTo(1, .001));
      expect(app.player.position.inMilliseconds, inInclusiveRange(2000, 3000));
      // The last three seconds are silent, so the next song comes earlier and begins later.
      await app.player.seek(PretendPlayer.length - const Duration(milliseconds: 4000));
      await h.wait(1500);
      expect(app.player.now.value.index, 2);
      expect(app.player.position.inMilliseconds, inInclusiveRange(1500, 2600));

      // Fading: a second player ends one song while the first begins the next.
      app.settings.change((x) => x.copyWith(skip: false, fade: true, fadeSeconds: 2));
      await app.player.skipToQueueItem(0);
      await app.player.seek(PretendPlayer.length - const Duration(milliseconds: 5000));
      await h.wait(1000);
      expect(PretendPlayer.all, hasLength(greaterThan(1)));
      final second = PretendPlayer.all.last;
      expect(app.player.now.value.index, 0);
      await tester.pump(const Duration(milliseconds: 3000));
      expect(app.player.now.value.index, 1);
      expect(second.clock.isRunning, isTrue);
      expect(main.volume, inExclusiveRange(.2, .99));
      expect(second.volume, inExclusiveRange(.05, .5));
      await app.player.pause();
      await h.wait(300);
      expect((second.clock.isRunning, main.clock.isRunning), (false, false));
      expect(main.volume, closeTo(1, .001));
      app.settings.change((x) => x.copyWith(fade: false));
      app.network.value = false;
      await app.player.play();
      await h.press(find.text(low.tracks[1].title).last, 'mini player');
      await h.wait(900);
      await h.shot('g20-playing-quality');
      await h.size(360, 640, text: 2);
      await h.shot('g21-playing-large');
      await h.size(412, 915);
      await h.press(find.byTooltip('Close player'), 'close');

      // Artists can be favourites now, and show who is played with them.
      await app.setFavorite('artist', mira.artist.id, true);
      expect((await api.artist(mira.artist.id)).artist.favorite, isTrue);

      // The owner signs in with a code, on the same server under the same name.
      final id = api.session!.server;
      await app.setFavorite('track', low.tracks[0].id, true);
      await s.ask('POST', '/pair', token: owner, body: {'address': _Server.base}).then((v) => expect(v['addresses'], hasLength(greaterThan(0))));
      await expectLater(api.pair(_Server.base, 'not a code'), throwsA(isA<ServerSaid>()));
      await app.signIn(await api.login(_Server.base, 'Owner', s.password));
      expect(api.session!.server, id);
      expect(await api.admin(), isTrue);
      await api.look('Nobody - Else').then((l) => expect(l.songs.single.here, isFalse));
      expect(await api.songCount(), root.trackCount);
      String? end;
      app.scan.news.listen((t) => end = t);
      await app.scan.start();
      await h.wait(300);
      expect(end, 'Your library is up to date');

      // Signing the phone out from the web client ends its sign-in, and nothing else.
      final devices = maps(await s.ask('GET', '/devices', token: owner));
      final phone = devices.firstWhere((d) => d['name'] == 'Grooly app on Android');
      await s.ask('DELETE', '/devices/${phone['id']}', token: owner);
      await api.ping();
      await h.wait(500);
      expect(app.session.value, isNull);
      expect(await app.disk.read('server.json'), containsPair('server', id));
    }),
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
