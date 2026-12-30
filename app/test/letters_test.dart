// Spellings as they are commonly written in song titles and lyrics.
import 'package:flutter_test/flutter_test.dart';
import 'package:grooly/core/letters.dart';
import 'package:grooly/core/models.dart';

const punjabi = {
  'ਮੈਂ': 'main', 'ਤੂੰ': 'tu', 'ਨੂੰ': 'nu', 'ਮੈਨੂੰ': 'mainu', 'ਤੋਂ': 'ton', 'ਨਹੀਂ': 'nahin', 'ਹਾਂ': 'haan', 'ਇਹ': 'eh', 'ਉਹ': 'oh', //
  'ਵਿੱਚ': 'vich', 'ਵਿਚ': 'vich', 'ਮੁੰਡਾ': 'munda', 'ਕੁੜੀ': 'kuri', 'ਜੱਟ': 'jatt', 'ਪਿੱਛੇ': 'pichhe', 'ਬੱਲੀਏ': 'balliye', 'ਗੋਰੀਏ': 'goriye', //
  'ਸੋਹਣਾ': 'sohna', 'ਸੋਹਣੀ': 'sohni', 'ਪਿਆਰ': 'pyaar', 'ਖਿਆਲ': 'khyaal', 'ਆਇਆ': 'aaya', 'ਹੋਇਆ': 'hoya', 'ਗਿਆ': 'gaya', //
  'ਕਰਕੇ': 'karke', 'ਕਰਦਾ': 'karda', 'ਜ਼ਮੀਨ': 'zameen', 'ਗਿਣਤੀ': 'ginti', 'ਕੋਈ': 'koi', 'ਦਿਲ': 'dil', 'ਗੱਲ': 'gall', 'ਅੱਖ': 'akkh', //
  'ਪਹਿਲਾ': 'pehla', 'ਰਹਿੰਦਾ': 'rehnda', 'ਸ਼ਹਿਰ': 'shehar', 'ਜਿਹੜਾ': 'jehra', 'ਮਿਹਨਤ': 'mehnat', 'ਜ਼ਿੰਦਗੀ': 'zindagi', 'ਪੰਜਾਬ': 'panjaab', //
  'ਗੱਭਰੂ': 'gabbhru', 'ਸਰਦਾਰ': 'sardaar', 'ਯਾਰ': 'yaar', 'ਨਾਲ': 'naal', 'ਕਿਉਂ': 'kyon', 'ਬੱਚੇ': 'bacche', 'ਪ੍ਰੇਮ': 'prem', 'ਬਹੁਤ': 'bahut', 'ਕਿ': 'ki', 'ਗੁੜ੍ਹਤੀ': 'gurhti', 'ਕੱਲ੍ਹ': 'kallh', 'ਉਨ੍ਹਾਂ': 'unhaan',
};
const hindi = {
  'मैं': 'main', 'में': 'mein', 'है': 'hai', 'हैं': 'hain', 'हूँ': 'hoon', 'नहीं': 'nahin', 'क्या': 'kya', 'क्यों': 'kyon', 'और': 'aur', //
  'करता': 'karta', 'समझना': 'samajhna', 'धड़कन': 'dhadkan', 'ज़िंदगी': 'zindagi', 'ज़िन्दगी': 'zindagi', 'मोहब्बत': 'mohabbat', //
  'प्यार': 'pyaar', 'दिल': 'dil', 'दोस्त': 'dost', 'इश्क़': 'ishq', 'आसमान': 'aasmaan', 'बरसात': 'barsaat', 'शहर': 'shehar', 'पहला': 'pehla', //
  'रहना': 'rehna', 'तरह': 'tarah', 'जगह': 'jagah', 'अच्छा': 'achha', 'बच्चा': 'baccha', 'तेरी': 'teri', 'मेरा': 'mera', 'गया': 'gaya', 'गई': 'gayi', 'गए': 'gaye', //
  'आए': 'aaye', 'लिए': 'liye', 'हुआ': 'hua', 'आओ': 'aao', 'बातें': 'baatein', 'आँखें': 'aankhein', 'बातों': 'baaton', 'चाँद': 'chaand', 'मित्र': 'mitra', //
  'ज्ञान': 'gyaan', 'स्वर': 'swar', 'सफ़र': 'safar', 'नमक': 'namak', 'जुदाई': 'judaai', 'बारिश': 'baarish', 'लड़की': 'ladki', 'ख़्वाब': 'khwaab', 'कृपा': 'kripa', 'तुम्हारी': 'tumhaari', 'आवाज़': 'aawaaz',
};

void main() {
  test('Punjabi', () => expect({for (final w in punjabi.keys) w: toLetters(w, start: false)}, punjabi));
  test('Hindi', () => expect({for (final w in hindi.keys) w: toLetters(w, start: false)}, hindi));
  test('Gujarati', () => expect(toLetters('મારો પ્રેમ', start: false), 'maaro prem'));
  test('whole lines keep their English and punctuation', () {
    expect(toLetters('ਇਹ ਸਾਡਾ daily ਦਾ ਕੰਮ, ਯਾਰ!'), 'Eh saada daily da kamm, yaar!');
    expect(toLetters("ਘਰ 'ਚ ਚਾਹ"), "Ghar 'ch chaah");
    expect(toLetters('Bombay ਦੀ ਗੱਲ'), 'Bombay di gall');
    expect(toLetters('मैं घर जाऊँगा।'), 'Main ghar jaaoonga.');
    expect(toLetters('१२ बजे'), '12 baje');
    for (final same in ["Don't stop, 1 2 3 ♪", '', 'Año nuevo', 'میرا دل']) {
      expect(toLetters(same), same);
    }
  });
  test('both ways of storing dotted letters agree', () {
    expect(toLetters('\u0A1C\u0A3C\u0A3F'), toLetters('\u0A5B\u0A3F'));
    expect(toLetters('\u0A38\u0A3C\u0A3E'), toLetters('\u0A36\u0A3E'));
  });
  test('nothing of the script is left, whatever comes in', () {
    final left = RegExp('[\u0900-\u097F\u0A00-\u0AFF]');
    for (final base in [0x900, 0xA00, 0xA80]) {
      for (var a = 0; a < 0x80; a++) {
        for (var b = 0; b < 0x80; b++) {
          final t = String.fromCharCodes([base + 0x15, base + a, base + b, base + 0x3E]);
          expect(left.hasMatch(toLetters(t)), isFalse, reason: t);
        }
      }
    }
  });
  test('times stay with their words', () {
    const l = Lyrics([
      LyricLine(Duration(seconds: 3), 'ਮੇਰਾ ਦਿਲ', [LyricWord(Duration(seconds: 3), 'ਮੇਰਾ '), LyricWord(Duration(seconds: 4), 'ਦਿਲ')]),
    ], synced: true);
    final e = inLetters(l).lines.single;
    expect([e.text, for (final w in e.words) w.text, e.words.last.at.inSeconds], ['Mera dil', 'Mera ', 'dil', 4]);
    expect([hasLetters(l), hasLetters(inLetters(l))], [true, false]);
  });
}
