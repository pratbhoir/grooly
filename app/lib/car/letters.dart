/// Cuts a long list, sorted by name, into parts that are easy to open in a car.
library;

/// From [from] up to, but without, [to].
typedef Part = ({String name, String note, int from, int to});

/// The most rows in one list. Android hands a list over in one piece, which has a limit.
const mostRows = 250;

/// Lists up to this long are shown as they are.
const shortList = 60;

String _letter(String name) {
  final c = name.isEmpty ? 0 : name.codeUnitAt(0);
  if (c >= 0x61 && c <= 0x7A) return String.fromCharCode(c - 32);
  if (c >= 0x41 && c <= 0x5A) return String.fromCharCode(c);
  return c > 0x7A ? 'Other' : '#';
}

/// Parts such as "A to D". A letter with too many names is cut into numbered pieces. [names] are
/// in the order of the server: signs and numbers, A to Z, then other alphabets.
List<Part> lettersOf(List<String> names, String Function(int) count) {
  final most = (names.length / 12).ceil().clamp(50, mostRows);
  final runs = <({String letter, int from, int to})>[];
  for (var i = 0; i < names.length;) {
    final l = _letter(names[i]);
    var end = i + 1;
    while (end < names.length && _letter(names[end]) == l) {
      end++;
    }
    runs.add((letter: l, from: i, to: end));
    i = end;
  }
  final out = <Part>[];
  for (var i = 0; i < runs.length; i++) {
    final first = runs[i], n = first.to - first.from;
    if (n > most) {
      final pieces = (n / most).ceil(), size = (n / pieces).ceil();
      for (var k = 0; k < pieces; k++) {
        final from = first.from + k * size, to = (from + size).clamp(0, first.to);
        out.add((name: '${first.letter}, ${k + 1} of $pieces', note: '${names[from]} to ${names[to - 1]}', from: from, to: to));
      }
      continue;
    }
    var last = first;
    while (i + 1 < runs.length && runs[i + 1].to - first.from <= most) {
      last = runs[++i];
    }
    out.add((
      name: first == last ? first.letter : '${first.letter} to ${last.letter}',
      note: count(last.to - first.from),
      from: first.from,
      to: last.to,
    ));
  }
  return out;
}
