/// What the home page shows, and in which order, for each kind of listener. The web client
/// follows the same rules.
library;

import 'answers.dart';
import 'models.dart';

/// Stands for the listener's own favourites in a row of things that were played.
const favouritesList = 'favourites';

enum Stage { empty, guest, off, fresh, start, regular, away }

enum HomePart { top, growing, recent, lists, often, artists, cards, added }

/// What the server knows about one listener. Older servers do not tell.
class HomeInfo {
  const HomeInfo({
    required this.stage,
    this.songs = 0,
    this.favourites = 0,
    this.artists = 0,
    this.closed = const {},
    this.recent = const [],
    this.last,
    this.lastAt,
    this.growing = false,
    this.soon = false,
    this.plays = 0,
    this.by = 0,
    this.needPlays = 100,
    this.needArtists = 10,
    this.scanning = false,
    this.links = false,
  });

  final Stage stage;

  /// Songs in the library, songs among the favourites, and favourite artists.
  final int songs, favourites, artists;

  /// Cards that were put away, here or on another device.
  final Set<String> closed;

  /// What music was played from. Each is a [Track], [Album], [Artist] or [Playlist].
  final List<Object> recent;
  final Track? last;
  final DateTime? lastAt;

  /// Mixes are on their way. Servers before the first mix came at once also say [soon]: it starts tomorrow.
  final bool growing, soon;

  /// Plays so far, the artists they are from, and how many of each the mixes need.
  final int plays, by, needPlays, needArtists;

  final bool scanning;

  /// The server can list the songs of a pasted link.
  final bool links;

  /// Null for what is not an answer of this kind.
  static HomeInfo? of(Object? answer) {
    if (answer is! Map) return null;
    final j = Map<String, dynamic>.from(answer);
    final stage = switch (j['stage']) {
      'empty' => Stage.empty,
      'guest' => Stage.guest,
      'off' => Stage.off,
      'new' => Stage.fresh,
      'start' => Stage.start,
      'regular' => Stage.regular,
      'away' => Stage.away,
      _ => null,
    };
    if (stage == null) return null;
    final last = j['last'] is Map ? Map<String, dynamic>.from(j['last'] as Map) : null;
    return HomeInfo(
      stage: stage,
      songs: whole(j['songs']),
      favourites: whole(j['favourites']),
      artists: whole(j['artists']),
      closed: {if (j['closed'] is List) for (final k in j['closed'] as List) '$k'},
      recent: [for (final r in maps(j['recent'])) ?_played(r)],
      last: last == null ? null : readSongs([last['song']]).firstOrNull,
      lastAt: last == null ? null : DateTime.fromMillisecondsSinceEpoch(whole(last['at'])),
      growing: j['growing'] == true,
      soon: j['soon'] == true,
      plays: whole(j['plays']),
      by: whole(j['by']),
      needPlays: whole(j['needPlays']).clamp(1, 1 << 30),
      needArtists: whole(j['needArtists']).clamp(1, 1 << 30),
      scanning: j['scanning'] == true,
      links: j['links'] == true,
    );
  }

  static Object? _played(Map<String, dynamic> r) {
    final id = text(r['id']), title = text(r['title']);
    final covers = coversOf(r);
    Playlist list(String id, {int? color}) =>
        Playlist(id: id, name: title, note: text(r['sub']), images: covers, color: color);
    return switch (r['kind']) {
      'album' => Album(id: id, title: title, artists: [ArtistRef(text(r['sub']), '')], image: id),
      'artist' when r['artist'] is Map => readArtist(Map<String, dynamic>.from(r['artist'] as Map)),
      'playlist' => list(id),
      'mix' => list('$autoMark$id', color: whole(r['color'])),
      'liked' => list(favouritesList),
      'song' => readSongs([r['song']]).firstOrNull,
      _ => null,
    };
  }
}

/// Somebody new who plays a first song has started, also before the server knows of it.
Stage stageNow(Stage s, {required bool playing}) => s == Stage.fresh && playing ? Stage.start : s;

List<HomePart> partsOf(Stage s) => switch (s) {
      Stage.empty => const [],
      Stage.start => const [
          HomePart.top, HomePart.growing, HomePart.recent, HomePart.lists, //
          HomePart.often, HomePart.artists, HomePart.cards, HomePart.added,
        ],
      Stage.regular || Stage.away => const [
          HomePart.top, HomePart.lists, HomePart.recent, HomePart.often, HomePart.artists, HomePart.added, //
        ],
      _ => const [HomePart.top, HomePart.lists, HomePart.cards, HomePart.artists, HomePart.added],
    };

/// With the server out of reach nothing here can start by chance, so only what was there before shows.
const partsAway = [HomePart.recent, HomePart.lists, HomePart.often, HomePart.artists, HomePart.added];

/// "New and unheard" comes last, because new albums have a row of their own. After a break, old
/// favourites come first.
List<Playlist> listsFor(Stage s, List<Playlist> all) {
  bool named(Playlist p, String key) => p.id == '$autoMark$key';
  return [
    if (s == Stage.away) ...all.where((p) => named(p, 'back')),
    ...all.where((p) => !named(p, 'new') && !(s == Stage.away && named(p, 'back'))),
    ...all.where((p) => named(p, 'new')),
  ];
}

String listsTitle(Stage s, List<Playlist> lists) => switch (s) {
      Stage.regular => 'Made for you',
      Stage.away => 'Find your way back in',
      _ when lists.any((p) => p.id != '${autoMark}new' && !p.id.substring(autoMark.length).contains(':')) => 'Start here',
      _ => 'Start with a mood or language',
    };

/// The cards worth showing: "pick" for artists and "bring" for a playlist from elsewhere.
/// [welcome] offers the artists already.
List<String> cardsFor(HomeInfo h, Stage s, {required bool welcome}) => [
      if (const [Stage.fresh, Stage.off, Stage.start].contains(s)) ...[
        if (!welcome && h.artists == 0 && !h.closed.contains('pick')) 'pick',
        if (!h.closed.contains('bring')) 'bring',
      ],
    ];

/// No album stands in two places of the page.
List<Album> addedFor(List<Album> all, List<Object> recent, Track? top) {
  final seen = {
    ?top?.albumId,
    for (final r in recent)
      if (r is Album) r.id else if (r is Track) r.albumId,
  };
  return [for (final a in all) if (!seen.contains(a.id)) a];
}
