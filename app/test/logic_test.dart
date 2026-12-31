import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:grooly/core/answers.dart';
import 'package:grooly/core/api.dart';
import 'package:grooly/core/disk.dart';
import 'package:grooly/core/earlier.dart';
import 'package:grooly/core/models.dart';
import 'package:grooly/core/phone.dart';
import 'package:grooly/core/session.dart';
import 'package:grooly/core/tint.dart';
import 'package:grooly/downloads/downloads.dart';
import 'package:grooly/player/history.dart';
import 'package:grooly/player/plays.dart';

Track song(String id, {String path = '/m/a.flac'}) => Track(
  id: id,
  title: id,
  album: 'A',
  albumId: 'al',
  artists: const [],
  seconds: 100,
  filepath: path,
  image: '',
);

Uint8List fill(List<(int, int, int, int)> runs) {
  final b = BytesBuilder();
  for (final (n, r, g, bl) in runs) {
    for (var i = 0; i < n; i++) {
      b.add([r, g, bl, 255]);
    }
  }
  return b.toBytes();
}

void main() {
  group('phone music', () {
    List<Object?> r(int id, String title, String artist, String album, int albumId, int track, String path, [String? by]) =>
        [id, title, artist, album, albumId, 200000, track, path, 5, 5000000, by];
    test('rows become songs', () {
      final (songs, named) = readPhoneSongs([
        r(1, 'One', 'A', 'Real', 7, 2005, '/s/Music/x/1.MP3', 'Band'),
        r(2, 'Two', 'B', 'Real', 7, 3, '/s/Music/x/2.mp3'),
        r(3, '', '<unknown>', 'Download', 8, 0, '/s/Download/my song.m4a'),
        r(4, 'x', '', 'Download', 8, 0, '/s/Download/x.mp3'),
        r(5, 'call', '', '', 9, 0, '/s/Recordings/Call/a.m4a'),
        [6, null, null, null, null, null, null, null, null, null],
      ]);
      expect(songs.length, 5);
      expect((songs[0].disc, songs[0].number, songs[0].type, songs[0].bitrate), (2, 5, 'mp3', 200));
      expect(songs[0].image, songs[1].image);
      expect((songs[2].title, songs[2].artistLine), ('my song', 'Unknown artist'));
      expect(songs[2].image == songs[3].image, isFalse, reason: 'loose files have their own covers');
      expect(songs.every((t) => t.onPhone), isTrue);
      expect(phoneAlbums(songs, named).firstWhere((a) => a.title == 'Real').artistLine, 'Band');
      expect(phoneAlbums(songs, const {}).firstWhere((a) => a.title == 'Real').artistLine, 'Various artists');
      expect(phoneArtists(songs).map((a) => a.name), ['A', 'B']);
      expect(searchPhone(songs, 'real b').single.title, 'Two');
      expect(Track.of(songs[0].toJson()).onPhone, isTrue);
    });
    test('the same recording on the server', () {
      Track t(String id, String title, String artist, int s) => Track(
          id: id, title: title, album: '', albumId: '', artists: [ArtistRef(artist, 'h')], seconds: s, filepath: '', image: '');
      final mine = t('phone-1', 'Tera Ban (Official Audio)', 'A. Singh', 200);
      expect(twinOf(mine, [t('a', 'Tera Ban', 'A Singh', 260), t('b', 'Tera Ban', 'Someone', 200), t('c', 'tera ban', 'A Singh', 202)])?.id, 'c');
      expect(twinOf(t('phone-1', 'ਗੱਲ', 'X', 10), [t('a', 'ਗੱਲਾਂ', 'X', 10)]), isNull);
    });
  });
  test('days in the history', () {
    final now = DateTime(2026, 1, 3, 0, 5);
    expect(dayName(DateTime(2026, 1, 3), now), 'Today');
    expect(dayName(DateTime(2026, 1, 2, 23, 59), now), 'Yesterday');
    expect(dayName(DateTime(2025, 12, 29), now), 'Monday');
    expect(dayName(DateTime(2025, 12, 27), now), '27 December 2025');
    expect(dayName(DateTime(2026, 1, 9), DateTime(2026, 2, 1)), '9 January');
  });
  group('address', () {
    test('typed addresses', () {
      expect(normalizeAddress('192.168.1.5'), 'http://192.168.1.5:1971');
      expect(normalizeAddress(' 192.168.1.5:8080/ '), 'http://192.168.1.5:8080');
      expect(normalizeAddress('https://music.example.org/'), 'https://music.example.org');
      expect(normalizeAddress('https://example.org/music/'), 'https://example.org/music');
      expect(normalizeAddress('music.local'), 'http://music.local:1971');
      expect(normalizeAddress('http://[fd00::1]:1980'), 'http://[fd00::1]:1980');
      for (final bad in ['', '  ', 'two words', 'ftp://x', 'http://']) {
        expect(normalizeAddress(bad), isNull, reason: bad);
      }
    });
    test('pairing code', () {
      expect(parsePairing('http://192.168.1.5:1980 a1B2c3'), (base: 'http://192.168.1.5:1980', code: 'a1B2c3'));
      expect(parsePairing('https://example.org'), isNull);
      expect(parsePairing('hello world'), isNull);
    });
    test('home network', () {
      for (final a in [
        'http://192.168.0.2',
        'http://10.1.1.1',
        'http://172.20.0.1',
        'http://100.100.1.1',
        'http://nas',
        'http://nas.local',
        'http://[fe80::1]',
      ]) {
        expect(isLocalAddress(a), isTrue, reason: a);
      }
      for (final a in ['http://8.8.8.8', 'http://172.32.0.1', 'http://example.org', 'http://100.128.0.1']) {
        expect(isLocalAddress(a), isFalse, reason: a);
      }
    });
  });

  test('a sign-in survives saving, also one kept by an earlier version', () {
    const s = Session(base: 'b', token: 't', user: 'u', server: 'n');
    final back = Session.decode(s.encode())!;
    expect([back.base, back.token, back.user, back.server], ['b', 't', 'u', 'n']);
    String old(bool ours) => jsonEncode({'base': 'b', 'access': 't', 'refresh': '', 'user': 'u', 'grooly': ours, 'server': 'n'});
    expect(Session.decode(old(true))!.token, 't');
    expect(Session.decode(old(false)), isNull);
    expect(Session.decode('nonsense'), isNull);
    // The address may change, but another server is another library.
    expect(s.sameServer(const Session(base: 'c', token: '', user: '', server: 'n')), isTrue);
    expect(s.sameServer(const Session(base: 'c', token: '', user: '', server: 'm')), isFalse);
    expect(s.sameServer(const Session(base: 'c', token: '', user: '')), isFalse);
  });

  test('what an earlier version kept is brought over once', () async {
    final dir = await Directory.systemTemp.createTemp('grooly_old');
    final disk = Disk(dir);
    final old = {
      'trackhash': '7', 'title': 'Salt', 'album': 'Low Tide', 'albumhash': '3', 'artists': [{'name': 'Mara', 'artisthash': '9'}], //
      'duration': 61, 'filepath': '/m/salt.flac', 'image': '3', 'bitrate': 900, 'is_favorite': true, 'disc': 2, 'track': 4,
    };
    await disk.write('downloads.json', {
      'songs': [{'track': old, 'state': 'done', 'groups': ['album:3'], 'size': 5, 'error': '', 'at': 1, 'kind': 'opus'}],
      'groups': [{'id': 'album:3', 'title': 'Low Tide', 'subtitle': 'Mara', 'image': '3', 'hashes': ['7']}],
    });
    await disk.write('history.json', [{'track': old, 'at': 1700000000000}]);
    await disk.write('plays.json', [{'trackhash': '7', 'timestamp': 1000, 'duration': 42, 'source': 'x'}]);
    await disk.write('queue.json', {'tracks': [old], 'original': [0], 'index': 0, 'position': 5, 'source': {'code': 'x', 'kind': 'album', 'name': 'Low Tide'}});
    await disk.write('cache/lyrics_7.json', {'lyrics': ['One'], 'synced': false});
    await disk.write('cache/twin_phone-1.json', old);
    await bringOver(disk);
    expect(await disk.read('cache/twin_phone-1.json'), isNull);
    expect(await disk.read('cache/lyrics_7.json'), isNotNull);
    void same(Track t) {
      expect([t.id, t.title, t.album, t.albumId, t.artists.single.name, t.artists.single.id], ['7', 'Salt', 'Low Tide', '3', 'Mara', '9']);
      expect([t.seconds, t.filepath, t.image, t.bitrate, t.favorite, t.disc, t.number], [61, '/m/salt.flac', '3', 900, true, 2, 4]);
    }

    final d = (await disk.read('downloads.json'))! as Map;
    final s = Saved.of(maps(d['songs']).single)!;
    same(s.track);
    expect([s.state, s.fileName, s.groups.single], [SaveState.done, '7.opus', 'album:3']);
    final g = SavedGroup.of(maps(d['groups']).single);
    expect([g.title, g.image, g.ids.single], ['Low Tide', '3', '7']);
    final history = History(disk);
    await history.open();
    same(history.value.single.track);
    same(Track.of(maps((await disk.read('queue.json') as Map)['tracks']).single));
    expect(await disk.read('plays.json'), [{'song': '7', 'at': 1000000, 'ms': 42000}]);
    // A second start leaves everything as it is.
    final text = await disk.file('downloads.json').readAsString();
    await bringOver(disk);
    expect(await disk.file('downloads.json').readAsString(), text);
    await dir.delete(recursive: true);
  });

  group('lyrics', () {
    final l = Lyrics.of({
      'synced': true,
      'lyrics': [
        {'time': 5000, 'text': 'two'},
        {'time': 1000, 'text': 'one'},
        {'time': 9000, 'text': 'three'},
      ],
    })!;
    test('line at a time', () {
      int at(int ms) => l.lineAt(Duration(milliseconds: ms));
      expect([at(0), at(999), at(1000), at(4999), at(5000), at(99999)], [-1, -1, 0, 0, 1, 2]);
    });
    test('plain and missing', () {
      expect(
        Lyrics.of({
          'synced': false,
          'lyrics': ['a', 'b'],
        })!.synced,
        isFalse,
      );
      expect(Lyrics.of({'error': 'none'}), isNull);
      expect(
        Lyrics.of({
          'synced': true,
          'lyrics': [
            {'time': 1, 'text': ' '},
          ],
        }),
        isNull,
      );
    });
  });

  group('models', () {
    test('file type', () {
      expect(song('a', path: '/m.x/Song v1.2.FLAC').type, 'flac');
      expect(song('a', path: '/m.x/noext').type, '');
    });
    test('songs whose file is gone are left out', () {
      final all = readSongs([
        {'id': '1', 'title': 'Here', 'artist': 'A', 'artistId': '5', 'ms': 61400, 'path': r'D:\Music\a.mp3', 'albumId': '0'},
        {'id': '2', 'playable': false},
        null,
      ]);
      expect([all.single.title, all.single.seconds, all.single.filepath, all.single.image], ['Here', 61, 'D:/Music/a.mp3', '']);
      expect(all.single.artists.single.id, '5');
    });
    test('words', () {
      expect(clock(const Duration(seconds: 3753)), '1:02:33');
      expect(length(4320), '1 hr 12 min');
      expect(plural(1, 'song'), '1 song');
      expect(plural(12345, 'song'), '12,345 songs');
    });
  });

  group('tint', () {
    test('white text stays readable on any cover', () {
      for (var hue = 0; hue < 360; hue += 15) {
        for (final v in [.3, .7, 1.0]) {
          final c = HSV(hue.toDouble(), .9, v).rgb;
          final t = tintFromPixels(fill([(100, c.$1, c.$2, c.$3)]));
          expect(contrastWithWhite(t.main), greaterThanOrEqualTo(7), reason: 'hue $hue');
          expect(contrastWithWhite(t.glow), greaterThanOrEqualTo(4.5), reason: 'hue $hue');
        }
      }
    });
    test('white and grey covers stay neutral', () {
      expect(tintFromPixels(fill([(100, 250, 250, 250)])), Tint.neutral);
      expect(tintFromPixels(fill([(50, 90, 90, 90), (50, 10, 10, 10)])), Tint.neutral);
      expect(tintFromPixels(Uint8List(0)), Tint.neutral);
    });
    test('follows the main colour', () {
      final Color c = tintFromPixels(fill([(80, 30, 60, 200), (20, 220, 40, 30)])).main;
      expect(c.b, greaterThan(c.r));
    });
  });

  test('cache names stay apart and valid', () {
    final names = {
      for (final k in ['folder_/गाने', 'folder_/फिल्म', 'folder_/歌曲', 'folder_/a', 'folder_/b']) Api.cacheName(k),
    };
    expect(names.length, 5);
    expect(names.every(RegExp(r'^cache/[\w-]+\.json$').hasMatch), isTrue);
  });

  test('share of an album on the phone', () {
    Saved s(String h, SaveState st, [double p = 0]) => Saved(track: song(h), state: st, progress: p);
    final d = SavedState({'a': s('a', SaveState.done), 'b': s('b', SaveState.downloading, .5)}, const {});
    expect(d.shareOf(['a', 'b']), .75);
    expect(d.shareOf(['x']), isNull);
    expect(d.has('b'), isFalse);
  });

  group('against a small server', () {
    late Directory dir;
    late HttpServer server;
    late Api api;
    final plays = <Map<String, dynamic>>[];
    var playStatus = 200, goneSignIns = 0;
    bool? reached;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('grooly_test');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      plays.clear();
      goneSignIns = 0;
      playStatus = 200;
      server.listen((r) async {
        final auth = r.headers.value('authorization');
        final body = await utf8.decodeStream(r);
        void reply(int code, Object o) {
          r.response
            ..statusCode = code
            ..headers.contentType = ContentType.json
            ..write(jsonEncode(o))
            ..close().ignore();
        }

        if (auth != 'Bearer good') return reply(401, {'error': 'Sign in first.'});
        switch (r.uri.path) {
          case '/api/v1/plays':
            if (playStatus == 200) plays.add(jsonDecode(body) as Map<String, dynamic>);
            return reply(playStatus, {});
          case '/api/v1/songs/t/lyrics':
            return reply(200, {'text': '', 'timed': false, 'online': true});
          case '/api/v1/albums/x':
            return reply(200, {'album': {'id': 'x', 'name': 'Kept'}, 'songs': []});
          case '/api/v1/hello':
            return reply(200, {'app': 'Grooly', 'id': 'n', 'user': {'name': 'u', 'role': 'owner'}});
        }
        reply(200, {});
      });
      api = Api(disk: Disk(dir), onSession: (s) => goneSignIns += s == null ? 1 : 0, onReachable: (v) => reached = v);
      api.session = Session(base: 'http://127.0.0.1:${server.port}', token: 'good', user: 'u');
    });
    tearDown(() async {
      await server.close(force: true);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      try {
        await dir.delete(recursive: true);
      } on FileSystemException {
        // Windows may still hold a file. The system clears its temporary folder.
      }
    });

    test('a refused sign-in signs out, once', () async {
      final base = api.session!.base;
      api.session = Session(base: base, token: 'old', user: 'u');
      await Future.wait([for (var i = 0; i < 5; i++) expectLater(api.album('x'), throwsA(isA<ServerSaid>()))]);
      expect(api.session, isNull);
      expect(goneSignIns, 1);
      // A new sign-in works at once.
      api.session = Session(base: base, token: 'good', user: 'u');
      expect((await api.album('x')).album.title, 'Kept');
    });
    test('something that is not a Grooly server is named as such', () async {
      final other = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      other.listen((r) => r.response
        ..write('<html>hello</html>')
        ..close().ignore());
      await expectLater(api.login('http://127.0.0.1:${other.port}', 'u', 'p'),
          throwsA(isA<ServerSaid>().having((e) => e.message, 'message', contains('not like a Grooly server'))));
      await other.close(force: true);
    });
    test('a page seen before opens with the server away', () async {
      await api.album('x');
      await Future<void>.delayed(const Duration(milliseconds: 80));
      await server.close(force: true);
      expect((await api.album('x')).album.title, 'Kept');
      expect(reached, isFalse);
      await expectLater(api.album('other'), throwsA(isA<Unreachable>()));
    });
    test('missing lyrics are an answer', () async {
      final got = await api.lyrics(song('t'));
      expect(Lyrics.of(got.body), isNull);
      expect(got.online, isTrue);
    });
    test('plays wait for the server and are sent once', () async {
      playStatus = 500;
      final p = PlayCounter(Disk(dir), api, now: () => DateTime.fromMillisecondsSinceEpoch(1000000));
      p
        ..begin(song('t'))
        ..finish(4)
        ..finish(42);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(p.waiting.value, 1);
      expect(p.counted.value, 0);
      playStatus = 200;
      // A new counter reads what the old one saved, as after a restart.
      final again = PlayCounter(Disk(dir), api);
      await again.open();
      await again.send();
      expect(plays, [
        {'song': 't', 'at': 1000000, 'ms': 42000},
      ]);
      expect(again.waiting.value, 0);
      expect(again.counted.value, 1);
      // What it was started from goes along.
      again
        ..begin(song('t'), const {'kind': 'mix', 'id': 'mix1'})
        ..finish(30);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(plays.last['from'], {'kind': 'mix', 'id': 'mix1'});
      expect(again.counted.value, 2);
    });
  });
}

class HSV {
  HSV(this.h, this.s, this.v);
  final double h, s, v;
  (int, int, int) get rgb {
    double f(int n) {
      final k = (n + h / 60) % 6;
      return v - v * s * [k, 4 - k, 1.0].reduce((a, b) => a < b ? a : b).clamp(0, 1);
    }

    int c(int n) => (f(n) * 255).round();
    return (c(5), c(3), c(1));
  }
}
