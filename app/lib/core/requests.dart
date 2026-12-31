/// Requests for music: how far each song is, and the words for it. The web pages say the same.
library;

import '../player/history.dart';
import 'answers.dart';
import 'models.dart';

DateTime _time(Object? v) => DateTime.fromMillisecondsSinceEpoch(whole(v));

/// One song of a request.
class Piece {
  const Piece({
    required this.id,
    required this.title,
    required this.artist,
    required this.state,
    this.seconds = 0,
    this.why = '',
    this.place = 0,
    this.percent = 0,
    this.song,
    this.has = false,
    this.reported = false,
    this.swap = false,
    this.path = '',
  });
  final String id, title, artist;

  /// here (was in the library), got (downloaded), waiting, getting, placed (the library has still to
  /// read it), file (waits for a file from the owner), look (a person should decide), asked (added to
  /// the playlist later, not approved yet) or left (left out).
  final String state;
  final String why, path;
  final int seconds, place, percent;

  /// The song in the library, if it can play. [has] is also true while its file is away.
  final Track? song;
  final bool has;

  /// Somebody says it is the wrong song.
  final bool reported;

  /// Another recording is to take its place.
  final bool swap;

  bool get coming => state == 'waiting' || state == 'getting' || state == 'placed';

  factory Piece.of(Map<String, dynamic> j) => Piece(
        id: text(j['id']),
        title: text(j['title']),
        artist: text(j['artist']),
        state: text(j['state']),
        seconds: (whole(j['ms']) / 1000).round(),
        why: text(j['why']),
        place: whole(j['place']),
        percent: whole(j['percent']),
        song: j['song'] is Map ? readSongs([j['song']]).firstOrNull : null,
        has: j['song'] is Map,
        reported: j['reported'] == true,
        swap: j['swap'] == true,
        path: text(j['path']),
      );
}

/// Something that happened to a request. Grooly itself did it when [who] is empty.
class Told {
  const Told(this.at, this.kind, {this.who = '', this.n = 0, this.m = 0, this.words = ''});
  final DateTime at;
  final String kind, who, words;
  final int n, m;
  factory Told.of(Map<String, dynamic> j) =>
      Told(_time(j['at']), text(j['kind']), who: text(j['who']), n: whole(j['n']), m: whole(j['m']), words: text(j['text']));
}

/// A request with its songs and what happened to it.
class WishPage {
  const WishPage(this.wish, this.songs, this.events,
      {this.still = '', this.folder = '', this.canFollow = false, this.hours = 1, this.weekly = 0});
  final Wish wish;
  final List<Piece> songs;
  final List<Told> events;

  /// Why nothing is downloading: paused, blocked or nothing.
  final String still;

  /// Where new files go.
  final String folder;
  final bool canFollow;

  /// How often the server looks at the playlist, and how many songs a week come by themselves.
  final int hours, weekly;

  factory WishPage.of(Map<String, dynamic> j) => WishPage(
        Wish.of(Map<String, dynamic>.from(j['request'] as Map)),
        maps(j['songs']).map(Piece.of).toList(),
        maps(j['events']).map(Told.of).toList(),
        still: text(j['still']),
        folder: text(j['folder']),
        canFollow: j['canFollow'] == true,
        hours: whole(j['hours']),
        weekly: whole(j['weekly']),
      );
}

/// What the server is downloading.
class Fetching {
  const Fetching({this.on = false, this.paused = false, this.format = '', this.problem = '', this.until, this.waiting = 0, this.now});
  final bool on, paused;
  final String format, problem;

  /// When it goes on by itself.
  final DateTime? until;

  /// Songs in the queue, with the one that is being downloaded.
  final int waiting;
  final FetchNow? now;

  bool get lively => on && !paused && problem.isEmpty && (now != null || waiting > 0);

  factory Fetching.of(Map<String, dynamic> j) => Fetching(
        on: j['on'] == true,
        paused: j['paused'] == true,
        format: text(j['format']),
        problem: text(j['problem']),
        until: whole(j['until']) > 0 ? _time(j['until']) : null,
        waiting: whole(j['waiting']),
        now: j['now'] is Map ? FetchNow.of(Map<String, dynamic>.from(j['now'] as Map)) : null,
      );
}

class FetchNow {
  const FetchNow(this.request, this.title, this.artist, this.step, this.percent, this.name);

  /// The request it belongs to, by its id and by its [name].
  final String request, name;
  final String title, artist;

  /// looking, downloading or adding.
  final String step;
  final int percent;
  factory FetchNow.of(Map<String, dynamic> j) =>
      FetchNow(text(j['request']), text(j['title']), text(j['artist']), text(j['step']), whole(j['percent']), text(j['for']));
}

/// A recording that could be a song somebody asked for.
class Offer {
  const Offer(this.title, this.artist, this.album, this.seconds, this.video, {this.sure = false});
  final String title, artist, album, video;
  final int seconds;

  /// Its name and length fit.
  final bool sure;
  String get address => 'https://music.youtube.com/watch?v=${Uri.encodeQueryComponent(video)}';
  factory Offer.of(Map<String, dynamic> j) => Offer(text(j['title']), text(j['artist']), text(j['album']),
      (whole(j['ms']) / 1000).round(), text(j['video']), sure: j['sure'] == true);
}

/// Something the person who asked should hear about.
class WishNews {
  const WishNews(this.id, this.name, this.kind, this.reason);
  final String id, name, reason;

  /// approved, declined, ready, grew, tracked or untracked.
  final String kind;
  factory WishNews.of(Map<String, dynamic> j) => WishNews(text(j['id']), text(j['name']), text(j['kind']), text(j['reason']));

  String get words => switch (kind) {
        'ready' => '"$name" is ready',
        'grew' => 'New songs of "$name" are ready',
        'approved' => '"$name" was approved',
        'tracked' => '"$name" is tracked now',
        'untracked' => 'The owner does not want to track "$name"',
        _ => '"$name" was not approved${reason.isEmpty ? '' : ': $reason'}',
      };
}

/// "today, 14:05", or "on 3 May, 14:05".
String askedWhen(DateTime at, DateTime now) {
  final d = dayName(at, now);
  return '${d == 'Today' || d == 'Yesterday' ? d.toLowerCase() : 'on $d'}, ${hourOf(at)}';
}

String hourOf(DateTime at) => '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';

String everyHours(int h) => switch (h) { 1 => 'every hour', 24 => 'once a day', _ => 'every $h hours' };

/// Where a request belongs. One that still needs somebody, or is still arriving, is open.
/// A tracked one is also in its usual place, so [groupOf] never says so.
enum WishGroup { open, ready, tracked, rejected, archive }

WishGroup groupOf(Wish w) => w.archived
    ? WishGroup.archive
    : w.state == 'declined'
        ? WishGroup.rejected
        : w.state == 'ready' && w.reported == 0 && w.fresh == 0 && !w.wanted
            ? WishGroup.ready
            : WishGroup.open;

/// Nothing more happens by itself.
bool isOver(Wish w) => w.state == 'declined' || w.state == 'ready';
bool isDecided(Wish w) => w.state == 'approved' || w.state == 'ready';

/// Grooly looks at the playlist now and then. That starts when the owner has approved the request.
bool isTracked(Wish w) => w.follow.isNotEmpty && isDecided(w);
bool inTracked(Wish w) => isDecided(w) && (w.follow.isNotEmpty || w.wanted);

/// What can happen to songs that are added to a playlist later.
const trackModes = [('', 'Don\'t track'), ('ask', 'Ask me first'), ('auto', 'Automatic')];

String trackMeans(String mode) => switch (mode) {
      'auto' => 'New songs download by themselves.',
      'ask' => 'New songs wait until you approve them.',
      _ => 'Songs added to the playlist later are not noticed.',
    };

String howTracked(Wish w, {required bool owner, required DateTime now}) => [
      w.follow == 'auto' ? 'New songs come by themselves' : owner ? 'New songs wait for you' : 'The owner is asked about new songs',
      w.checked == null ? 'the first look comes soon' : 'last looked ${askedWhen(w.checked!, now)}',
    ].join(' · ');

/// How far a request is. [getting] is 1 while one of its songs is being downloaded.
String howFar(Wish w, {String still = '', int getting = 0}) {
  if (w.state == 'asked') return '${w.here} already here · ${w.total - w.here} to get';
  if (w.state == 'declined') return 'Not approved${w.reason.isEmpty ? '' : ': "${w.reason}"'}';
  final waits = w.waiting - getting;
  return [
    if (w.state == 'ready') ...['Ready', '${w.here} of ${plural(w.total, 'song')}'] else ...[
      '${w.here} of ${w.total} ready',
      if (getting > 0) '$getting downloading',
      if (waits > 0) '$waits ${w.held || still == 'paused' ? 'paused' : 'waiting'}',
      if (w.files > 0) '${w.files} ${w.files == 1 ? 'needs' : 'need'} a file',
    ],
    if (w.left > 0) '${w.left} left out',
  ].join(' · ');
}

/// What a person should look at, or nothing.
String whatNeeds(Wish w, {required bool owner}) {
  if (!isDecided(w)) return '';
  return [
    if (w.look > 0) owner ? '${w.look} ${w.look == 1 ? 'needs' : 'need'} you' : '${w.look} being looked at by the owner',
    if (w.fresh > 0) '${w.fresh} added to the playlist',
    if (w.reported > 0) owner ? '${plural(w.reported, 'song')} reported as wrong' : '${w.reported} reported',
    if (w.wanted && owner) '${w.by} wants it tracked',
  ].join(' · ');
}

enum Mood { plain, live, warn }

/// How far one song is. [brief] is short enough to stand at the end of its line; what needs more
/// words has none.
({String words, String brief, Mood mood}) howIs(Piece p, WishPage page, {required bool owner}) {
  final w = page.wish;
  ({String words, String brief, Mood mood}) say(String words, [String brief = '', Mood mood = Mood.plain]) =>
      (words: words, brief: brief, mood: mood);
  if (p.reported) return say(owner ? 'Reported as the wrong song' : 'The owner was told', '', Mood.warn);
  if (w.state == 'asked' && !p.has) return say('Not approved yet', 'New');
  if (w.state == 'declined' && !p.has) return say('Not approved', 'Not added');
  switch (p.state) {
    case 'here':
      return say('Was already here', 'Ready');
    case 'got':
      return say('Downloaded', 'Ready');
    case 'getting':
      return p.percent > 0 ? say('Downloading ${p.percent}%', '${p.percent}%', Mood.live) : say('Looking for it', 'Looking', Mood.live);
    case 'placed':
      return say('Being added', 'Adding', Mood.live);
    case 'file':
      return say(owner ? 'Needs a file' : 'Waits for a file from the owner');
    case 'look':
      return say(owner ? 'Needs you' : p.why.contains('hoose') ? 'The owner is choosing a recording' : 'Not found yet', '', Mood.warn);
    case 'asked':
      return say('Added later, not approved yet', '', Mood.warn);
    case 'left':
      return owner ? say('Left out', 'Left out') : say('Not added', 'Not added');
  }
  if (w.held || page.still == 'paused') return say('Paused', 'Paused');
  return say(p.place > 0 && page.still != 'blocked' ? 'Waiting, number ${p.place}' : 'Waiting', 'Waiting');
}

/// One line of the history. [me] is who reads it and [by] who asked for the music.
String whatHappened(Told e, {required String me, required String by}) {
  final w = e.who == me ? 'You' : e.who, their = by == me ? 'your' : '$by\'s';
  String some(int n, [String one = 'song']) => plural(n, one);
  return switch (e.kind) {
    'asked' => '$w asked for ${some(e.n)}',
    'auto' => 'Approved by itself',
    'approved' => '$w approved ${some(e.n)}${e.m > 0 ? ' and left out ${e.m}' : ''}',
    'declined' => '$w rejected it${e.words.isEmpty ? '' : ': "${e.words}"'}',
    'reopened' => '$w reopened it',
    'again' => '$w asked again, for ${some(e.n)}',
    'changed' => '$w changed the list to ${some(e.n, 'new song')}',
    'paused' => '$w paused it',
    'continued' => '$w let it go on',
    'stopped' => '$w stopped the rest. ${some(e.n)} left out',
    'ready' => 'Everything is ready: ${some(e.n)}${e.m > 0 ? ', ${e.m} left out' : ''}',
    'archived' => '$w archived it',
    'restored' => '$w brought it back',
    'stored' => 'Archived by itself',
    'follow' => e.words == 'auto'
        ? '$w switched on tracking. New songs of $their playlist come by themselves'
        : '$w switched on tracking. New songs wait for the owner',
    'unfollow' => '$w switched off tracking',
    'wanted' => '$w asked to track the playlist',
    'unwanted' => '$w chose not to track the playlist',
    'found' => '${some(e.n)} ${e.n == 1 ? 'was' : 'were'} added on ${e.words}'
        '${e.m > 0 ? '. ${e.m == e.n ? '' : '${e.m} '}${e.m == 1 ? 'Waits' : 'Wait'} for the owner' : ''}',
    'added' => '$w approved ${some(e.n, 'new song')}${e.m > 0 ? ' and left out ${e.m}' : ''}',
    'refused' => '$w did not want ${some(e.n, 'new song')}${e.words.isEmpty ? '' : ': "${e.words}"'}',
    'reported' => '$w reported "${e.words}" as the wrong song',
    _ => e.kind,
  };
}

/// The owner should look at it: it waits for an answer, has new songs or wrong ones, or somebody wants it tracked.
bool waitsForOwner(Wish w) => !w.archived && (w.state == 'asked' || w.fresh > 0 || w.reported > 0 || w.wanted);

/// The owner may delete every request. Others may delete their own, but not while its songs are on their way.
bool canDelete(Wish w, {required bool owner}) => owner || w.state != 'approved';

/// Taking back one's own request that nobody has answered yet is called cancelling.
bool isCancel(List<Wish> l, {required bool owner}) => l.length == 1 && !owner && l.single.state == 'asked';

/// What deleting these requests does, for the question before it: what ends first, then what stays.
List<({bool stays, String text})> whatDeleting(List<Wish> l, {required String me, required bool owner}) {
  final one = l.length == 1, cancel = isCancel(l, owner: owner);
  final asked = l.where((w) => w.state == 'asked').length;
  final others = owner ? {for (final w in l) if (w.by != me) w.by}.toList() : const <String>[];
  final here = l.fold(0, (n, w) => n + w.here), lists = l.where((w) => w.playlist.isNotEmpty).length;
  final list = lists == 0 ? '' : lists == 1 ? 'the playlist' : 'the playlists';
  ({bool stays, String text}) end(String t) => (stays: false, text: t);
  return [
    if (l.any((w) => w.state == 'approved')) end('Songs that are not here yet are not downloaded'),
    if (asked > 0 && !cancel)
      end(one
          ? 'Nothing is downloaded for it'
          : 'Nothing is downloaded for ${asked == l.length ? 'them' : asked == 1 ? 'the one that waits for an answer' : 'the $asked that wait for an answer'}'),
    if (l.any(isTracked)) end(one ? 'Tracking stops: songs added to the playlist later are not noticed' : 'Tracking stops for the playlists among them'),
    if (cancel) end('The owner does not see it any more'),
    if (others.isNotEmpty)
      end('${switch (others) {
        [final a] => a,
        [final a, final b] => '$a and $b',
        [final a, final b, final c] => '$a, $b and $c',
        _ => '${others.length} people',
      }} will not see ${one ? 'it' : 'them'} any more either'),
    if (here > 0)
      (
        stays: true,
        text: '${one ? plural(here, 'song') : 'Songs that are here'}${list.isEmpty ? '' : ' and $list'} ${one && here == 1 && list.isEmpty ? 'stays' : 'stay'}',
      )
    else if (lists > 0)
      (stays: true, text: lists == 1 ? 'The playlist stays' : 'The playlists stay'),
  ];
}
