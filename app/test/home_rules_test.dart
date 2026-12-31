// What the home page shows to each kind of listener, and how a play says what it was started from.
import 'package:flutter_test/flutter_test.dart';
import 'package:grooly/core/answers.dart';
import 'package:grooly/core/home.dart';
import 'package:grooly/core/models.dart';
import 'package:grooly/player/player.dart';
import 'package:grooly/screens/home_parts.dart';
import 'package:grooly/widgets/bars.dart';

Playlist auto(String key) => Playlist(id: '$autoMark$key', name: key);
Track track(String id, {String album = '1'}) =>
    Track(id: id, title: id, album: '', albumId: album, artists: const [], seconds: 1, filepath: 'a.mp3', image: '');
Album album(String id) => Album(id: id, title: id, artists: const [], image: '');

void main() {
  test('a play names its album, artist, playlist, mix or favourites', () {
    Map<String, String>? told(String code) => PlaySource(code, '', '').startingWith(track('7')).told;
    expect(told('album:12'), {'kind': 'album', 'id': '12'});
    expect(told('artist:12'), {'kind': 'artist', 'id': '12'});
    expect(told('playlist:9'), {'kind': 'playlist', 'id': '9'});
    expect(told('playlist:${autoMark}genre:R&B / Soul'), {'kind': 'mix', 'id': 'genre:R&B / Soul'});
    expect(told('favourites'), {'kind': 'liked', 'id': ''});
  });

  test('searches, folders and phone music go by the song that was started', () {
    for (final code in ['', 'search:secret', 'folder:D:/Secret', 'playlist:recent', 'request:abc', 'phone:album:x', 'album:phone:3']) {
      expect(PlaySource(code, '', '').startingWith(track('7')).told, {'kind': 'song', 'id': '7'}, reason: code);
    }
    expect(PlaySource.none.told, isNull);
    // Kept over a restart, and queues saved by older versions still open.
    expect(PlaySource.of(PlaySource('search:x', 's', 'x').startingWith(track('7')).toJson()).told, {'kind': 'song', 'id': '7'});
    expect(PlaySource.of({'code': 'search:x', 'kind': 's', 'name': 'x'}).told, isNull);
  });

  test('reads what the server says, and no more than it knows', () {
    final h = HomeInfo.of({
      'stage': 'regular',
      'songs': 12,
      'closed': ['bring'],
      'recent': [
        {'kind': 'mix', 'id': 'mix1', 'title': 'Mix 1', 'sub': 'Made by Grooly', 'covers': ['3'], 'color': 2},
        {'kind': 'liked', 'id': '', 'title': 'Favourites', 'covers': ['3']},
        {'kind': 'tape', 'id': '1'},
        {'kind': 'song', 'id': '1', 'song': {'id': '1', 'title': 'Gone', 'playable': false}},
        {'kind': 'artist', 'id': '1'},
      ],
      'last': {'at': 1000, 'song': {'id': '1', 'title': 'Gone', 'playable': false}},
    })!;
    expect([for (final r in h.recent) (r as Playlist).id], ['${autoMark}mix1', favouritesList]);
    expect((h.recent.first as Playlist).color, 2);
    expect(h.last, isNull);
    expect(h.needPlays, 1);
    expect(HomeInfo.of('<html>'), isNull);
    expect(HomeInfo.of({'stage': 'later'}), isNull);
  });

  test('the order follows what was played', () {
    expect(stageNow(Stage.fresh, playing: true), Stage.start);
    expect(stageNow(Stage.off, playing: true), Stage.off);
    expect(partsOf(Stage.regular).take(3), [HomePart.top, HomePart.lists, HomePart.recent]);
    expect(partsOf(Stage.start).take(3), [HomePart.top, HomePart.growing, HomePart.recent]);
    expect(partsOf(Stage.guest), isNot(contains(HomePart.recent)));
    final all = ['mix1', 'new', 'back', 'lang:Hindi'].map(auto).toList();
    List<String> names(Stage s) => [for (final p in listsFor(s, all)) p.name];
    expect(names(Stage.regular), ['mix1', 'back', 'lang:Hindi', 'new']);
    expect(names(Stage.away), ['back', 'mix1', 'lang:Hindi', 'new']);
    expect(listsTitle(Stage.fresh, [auto('lang:Hindi'), auto('new')]), 'Start with a mood or language');
    expect(listsTitle(Stage.fresh, [auto('liked'), auto('lang:Hindi')]), 'Start here');
  });

  test('cards show only to people who are starting, and stay closed', () {
    const h = HomeInfo(stage: Stage.start);
    expect(cardsFor(h, Stage.start, welcome: false), ['pick', 'bring']);
    expect(cardsFor(h, Stage.fresh, welcome: true), ['bring']);
    expect(cardsFor(const HomeInfo(stage: Stage.start, artists: 2, closed: {'bring'}), Stage.start, welcome: false), isEmpty);
    for (final s in [Stage.regular, Stage.away, Stage.guest, Stage.empty]) {
      expect(cardsFor(h, s, welcome: false), isEmpty, reason: '$s');
    }
  });

  test('no album stands in two places', () {
    final l = addedFor(['1', '2', '3', '4'].map(album).toList(), [album('1'), track('9', album: '2'), auto('mix1')], track('5', album: '4'));
    expect([for (final a in l) a.id], ['3']);
  });

  test('says when a song was played', () {
    final now = DateTime(2026, 12, 31, 20);
    expect(lastPlayed(DateTime(2026, 12, 31, 8), now), 'Last played today');
    expect(lastPlayed(DateTime(2026, 8, 14), now), 'Last played on 14 August');
  });

  test('bars have the shape they have on the web', () {
    // Counted with the web client's own rule.
    int web(String k) {
      var h = 7;
      for (final c in k.runes) {
        h = (h * 31 + c) % 4294967296;
      }
      return h % 7;
    }

    for (final k in ['mix1', 'lang:हिन्दी', 'genre:R&B', 'decade:2010']) {
      expect(shapeOf(k), web(k), reason: k);
    }
  });
}
