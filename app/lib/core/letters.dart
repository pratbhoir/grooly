import 'models.dart';

/// Writes Punjabi (Gurmukhi), Hindi (Devanagari) and Gujarati words in English letters,
/// spelled the way song words usually are: "main ghar jaanda", not "maĩ ghara jāndā".
/// The server writes these and many more scripts; this is for when it has not.

/// Letters and signs of the three scripts, with the invisible joiners used between them.
final _word = RegExp('[\u0900-\u0963\u0966-\u097F\u0A00-\u0A7F\u0A80-\u0AFF\u200C\u200D]+');
final _script = RegExp('[\u0904-\u0939\u0958-\u0961\u0A05-\u0A39\u0A59-\u0A5E\u0A85-\u0AB9]');

bool hasLetters(Lyrics l) => l.letters != null || l.lines.any((e) => _script.hasMatch(e.text));

final _written = Expando<Lyrics>();

/// The same lyrics, times included, in English letters: the server's if it sent some, or else
/// worked out here once, for older servers and copies saved earlier.
Lyrics inLetters(Lyrics l) => l.letters ?? (_written[l] ??= Lyrics([
      for (final e in l.lines)
        LyricLine(e.at, toLetters(e.text), [
          for (final (i, w) in e.words.indexed) LyricWord(w.at, toLetters(w.text, start: i == 0)),
        ]),
    ], synced: l.synced));

/// [start] gives the first letter a capital when the text opens with a converted word.
String toLetters(String text, {bool start = true}) {
  if (!_script.hasMatch(text)) return text;
  var first = start;
  return text.replaceAll(RegExp('[।॥]'), '.').splitMapJoin(
    _word,
    onMatch: (m) {
      // 'ਚ is short for ਵਿੱਚ and is sung as one sound, "ch".
      final clipped = m.start > 0 && "'’‘".contains(text[m.start - 1]);
      final out = _convert(m[0]!, clipped: clipped);
      if (!first || out.isEmpty) return out;
      first = false;
      return out[0].toUpperCase() + out.substring(1);
    },
    onNonMatch: (s) {
      if (RegExp('[A-Za-z0-9]').hasMatch(s)) first = false;
      return s;
    },
  );
}

/// Words whose usual spelling does not follow from their letters.
const _known = {
  'ਕਿਉਂ': 'kyon', 'ਕਿਉਂਕਿ': 'kyonki', 'ਜਿਉਂ': 'jyon', 'ਗਿਆ': 'gaya', 'ੴ': 'ik onkaar', //
  'वह': 'woh', 'वो': 'wo', 'यह': 'yeh', 'हम': 'hum', 'में': 'mein', 'न': 'na', 'ॐ': 'om', //
  'हमसफ़र': 'humsafar', 'हमसफर': 'humsafar', 'वाला': 'wala', 'वाले': 'wale', 'वाली': 'wali', //
  'आवाज़': 'aawaaz', 'आवाज': 'aawaaz',
};

/// The three scripts keep the same letter at the same place in their Unicode block.
const _consonants = {
  0x15: 'k', 0x16: 'kh', 0x17: 'g', 0x18: 'gh', 0x19: 'ng', 0x1A: 'ch', 0x1B: 'chh', 0x1C: 'j', 0x1D: 'jh', 0x1E: 'n', //
  0x1F: 't', 0x20: 'th', 0x21: 'd', 0x22: 'dh', 0x23: 'n', 0x24: 't', 0x25: 'th', 0x26: 'd', 0x27: 'dh', 0x28: 'n', //
  0x29: 'n', 0x2A: 'p', 0x2B: 'ph', 0x2C: 'b', 0x2D: 'bh', 0x2E: 'm', 0x2F: 'y', 0x30: 'r', 0x31: 'r', 0x32: 'l', //
  0x33: 'l', 0x34: 'l', 0x35: 'v', 0x36: 'sh', 0x37: 'sh', 0x38: 's', 0x39: 'h', //
  0x58: 'q', 0x59: 'kh', 0x5A: 'gh', 0x5B: 'z', 0x5C: 'd', 0x5D: 'dh', 0x5E: 'f', 0x5F: 'y',
};

/// What a dot under a letter turns it into.
const _dotted = {0x15: 0x58, 0x16: 0x59, 0x17: 0x5A, 0x1C: 0x5B, 0x21: 0x5C, 0x22: 0x5D, 0x2B: 0x5E, 0x38: 0x36};

/// Vowels by the place of their sign. Long ones are doubled here and spelled later.
const _signs = {
  0x3E: 'aa', 0x3F: 'i', 0x40: 'ii', 0x41: 'u', 0x42: 'uu', 0x43: 'ri', 0x44: 'ri', 0x45: 'e', 0x46: 'e', 0x47: 'e', //
  0x48: 'ai', 0x49: 'o', 0x4A: 'o', 0x4B: 'o', 0x4C: 'au',
};
const _vowels = {
  0x05: 'a', 0x06: 'aa', 0x07: 'i', 0x08: 'ii', 0x09: 'u', 0x0A: 'uu', 0x0B: 'ri', 0x0D: 'e', 0x0E: 'e', 0x0F: 'e', //
  0x10: 'ai', 0x11: 'o', 0x12: 'o', 0x13: 'o', 0x14: 'au',
};

class _Syllable {
  _Syllable(this.onset, this.vowel, {this.inherent = false});

  /// Consonants before the vowel. Empty for a vowel standing alone.
  final List<String> onset;

  /// Empty when silent.
  String vowel;

  /// The unwritten "a" every consonant carries, which speech often drops.
  final bool inherent;
  var nasal = false;
  var doubled = false;
}

String _convert(String raw, {required bool clipped}) {
  final word = raw.replaceAll(RegExp('[\u200C\u200D]'), '');
  if (_known[word] case final known?) return known;
  final gurmukhi = word.codeUnits.any((c) => c >= 0xA00 && c < 0xA80);
  final s = _read(word, gurmukhi: gurmukhi);
  if (s.isEmpty) return _digits(word);
  if (clipped && s.length == 1 && s.first.inherent) s.first.vowel = '';
  _dropSilent(s, gurmukhi: gurmukhi);
  return _spell(s, gurmukhi: gurmukhi) + _digits(word);
}

String _digits(String word) => [
      for (final c in word.codeUnits)
        if (c & 0x7F case final p when p >= 0x66 && p <= 0x6F) '${p - 0x66}',
    ].join();

List<_Syllable> _read(String word, {required bool gurmukhi}) {
  final out = <_Syllable>[];
  final units = word.codeUnits;
  var waiting = <String>[];
  var doubled = false;
  void close(String vowel, {bool inherent = false}) {
    out.add(_Syllable(waiting, vowel, inherent: inherent)..doubled = doubled);
    waiting = [];
    doubled = false;
  }

  for (var i = 0; i < units.length; i++) {
    var p = units[i] & 0x7F;
    int? after(int n) => i + n < units.length ? units[i + n] & 0x7F : null;
    if (gurmukhi && p == 0x71) {
      doubled = true;
    } else if (p == 0x01 || p == 0x02 || gurmukhi && p == 0x70) {
      if (out.isNotEmpty) out.last.nasal = true;
    } else if (gurmukhi && (p == 0x72 || p == 0x73)) {
      // Bare vowel carriers. The sign that follows says which vowel.
      if (_signs[after(1)] case final v?) {
        close(v);
        i++;
      }
    } else if (_vowels[p] case final v?) {
      close(v);
    } else if (_consonants.containsKey(p)) {
      if (after(1) == 0x3C) {
        p = _dotted[p] ?? p;
        i++;
      }
      final sound = gurmukhi && p == 0x5C ? 'r' : _consonants[p]!;
      // An "h" joined below another letter is one sound with it, as in tumhaari.
      if (sound == 'h' && waiting.isNotEmpty && const {'r', 'l', 'n', 'm'}.contains(waiting.last)) {
        waiting.last += 'h';
      } else {
        waiting.add(sound);
      }
      final next = after(1);
      if (next == 0x4D) {
        i++;
        if (i == units.length - 1) close('');
      } else if (_signs[next] case final v?) {
        close(v);
        i++;
      } else {
        close('a', inherent: true);
      }
    } else if (p == 0x03 && !gurmukhi && out.isNotEmpty) {
      waiting.add('h');
      close('');
    }
  }
  if (waiting.isNotEmpty) close('');
  return out;
}

/// Finds the unwritten "a" sounds that speech leaves out: "karta", not "karata".
void _dropSilent(List<_Syllable> s, {required bool gurmukhi}) {
  if (s.length > 1) {
    final last = s.last;
    final hard = last.onset.length > 1 && const {'r', 'y', 'v'}.contains(last.onset.last);
    if (!last.nasal && last.onset.isNotEmpty) {
      if (last.inherent && !hard) last.vowel = '';
      // A short "i" closing a Punjabi word is written but not said.
      if (gurmukhi && last.vowel == 'i') last.vowel = '';
    }
  }
  // "a" before "h" is said "eh": shehar, pehla, rehna. In Punjabi also "i", and "u" as "oh".
  if (s.length > 1 && s[1].onset.length == 1 && s[1].onset.first == 'h' && !s[0].nasal) {
    final open = s[1].inherent || gurmukhi && (s[1].vowel == 'i' || s[1].vowel.isEmpty);
    if (open && s[0].vowel == 'a') {
      s[0].vowel = 'e';
      if (!s[1].inherent && s[1].vowel == 'i') {
        s[1].vowel = s.length == 3 && s[2].vowel.isEmpty && !s[1].nasal ? 'a' : '';
      }
    } else if (open && gurmukhi && s[1].inherent) {
      s[0].vowel = switch (s[0].vowel) { 'i' => 'e', 'u' => 'o', final v => v };
    }
  }
  for (var i = s.length - 2; i > 0; i--) {
    final x = s[i], next = s[i + 1], prev = s[i - 1];
    if (x.inherent &&
        x.vowel == 'a' &&
        !x.nasal &&
        x.onset.length == 1 &&
        prev.vowel.isNotEmpty &&
        !prev.nasal &&
        next.vowel.isNotEmpty &&
        next.onset.length == 1 &&
        !next.doubled) {
      x.vowel = '';
    }
  }
}

String _spell(List<_Syllable> s, {required bool gurmukhi}) {
  final out = StringBuffer();
  for (final (i, x) in s.indexed) {
    final last = i == s.length - 1;
    final next = last ? null : s[i + 1];
    final alone = next != null && next.onset.isEmpty;
    out.write(_join(x.onset, doubled: x.doubled, end: last && x.vowel.isEmpty));

    // Punjabi ਆਇਆ and ਹੋਇਆ: the short "i" between two vowels is a "y".
    if (gurmukhi && x.onset.isEmpty && x.vowel == 'i' && !x.nasal && i > 0 && alone && s[i - 1].vowel.isNotEmpty) {
      out.write('y');
      continue;
    }
    // Punjabi ਪਿਆਰ and ਖਿਆਲ are pyaar and khyaal.
    if (gurmukhi && i == 0 && x.vowel == 'i' && x.onset.length == 1 && alone && next.vowel == 'aa' && !next.nasal && s.length > 2) {
      out.write('y');
      continue;
    }

    final end = last && !x.nasal;
    out.write(switch (x.vowel) {
      'aa' => end && !(x.onset.isEmpty && i == 0) ? 'a' : 'aa',
      'ii' => last || alone ? 'i' : 'ee',
      'uu' => end || alone || last && gurmukhi ? 'u' : 'oo',
      'e' when last && x.nasal && !gurmukhi => 'ei',
      final v => v,
    });
    if (x.nasal && !(last && gurmukhi && x.vowel == 'uu')) {
      final before = next == null || next.onset.isEmpty ? '' : next.onset.first;
      out.write(const {'p', 'ph', 'b', 'bh', 'm'}.contains(before) ? 'm' : 'n');
    }
    if (alone && !x.nasal) {
      final y = switch (x.vowel) {
        'i' || 'ii' => const {'aa', 'e', 'o', 'a'}.contains(next.vowel),
        'aa' => next.vowel == 'e',
        'a' => next.vowel == 'e' || next.vowel == 'ii',
        _ => false,
      };
      if (y) out.write('y');
    }
  }
  return out.toString();
}

String _join(List<String> c, {required bool doubled, required bool end}) {
  final all = [if (doubled && c.isNotEmpty) c.first, ...c];
  final out = StringBuffer();
  for (var i = 0; i < all.length; i++) {
    final x = all[i], next = i + 1 < all.length ? all[i + 1] : null;
    if (next != null && (next == x || next == '${x}h')) {
      // Doubled sounds: "tth" and "cch", but "chh" and "sh" stay as they are.
      if (next == 'chh' || next == 'sh' || next == 'ch' && end && all.length == 2) continue;
      out.write(x[0]);
    } else if (x == 'j' && next == 'n' && !doubled) {
      out.write('gy');
      i++;
    } else {
      out.write(x == 'v' && i > 0 && all[i - 1] != 'v' ? 'w' : x);
    }
  }
  return out.toString();
}
