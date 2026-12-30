import 'dart:math';

/// Shuffles so that the same artist does not play twice in a row, whenever there are enough
/// others. At each step every song left has the same chance, except those of the artist just
/// heard; an artist with more than half of what is left has to come now.
List<T> apart<T>(List<T> songs, String Function(T) artist, {String last = '', Random? random}) {
  final dice = random ?? Random();
  final rest = [...songs], out = <T>[], count = <String, int>{};
  for (final s in songs) {
    count.update(artist(s), (n) => n + 1, ifAbsent: () => 1);
  }
  // How many artists have that many songs left.
  final at = <int, int>{};
  for (final n in count.values) {
    at.update(n, (v) => v + 1, ifAbsent: () => 1);
  }
  var most = at.keys.fold(0, max);
  while (rest.isNotEmpty) {
    while (most > 0 && (at[most] ?? 0) == 0) {
      most--;
    }
    String? must;
    if (most * 2 > rest.length) {
      for (final e in count.entries) {
        if (e.value == most && e.key != last) must = e.key;
      }
    }
    bool fits(T s) => must != null ? artist(s) == must : artist(s) != last;
    var i = dice.nextInt(rest.length);
    for (var tries = 0; tries < 30 && !fits(rest[i]); tries++) {
      i = dice.nextInt(rest.length);
    }
    if (!fits(rest[i])) {
      final other = rest.indexWhere(fits);
      if (other >= 0) i = other; // otherwise only this artist is left
    }
    final s = rest[i], who = artist(s), n = count[who]!;
    rest[i] = rest.last;
    rest.removeLast();
    count[who] = n - 1;
    at[n] = at[n]! - 1;
    at[n - 1] = (at[n - 1] ?? 0) + 1;
    out.add(s);
    last = who;
  }
  return out;
}
