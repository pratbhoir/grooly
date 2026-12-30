import 'package:flutter_test/flutter_test.dart';
import 'package:grooly/screens/song_details.dart';

void main() {
  test('song details say where each value came from', () {
    final rows = detailRows({
      'fields': {
        'albumArtist': {'value': 'A Composer', 'from': 'online'},
        'year': {'value': '2013', 'from': 'you'},
        'no': {'value': '1', 'from': 'file'},
        'disc': {'value': '1', 'from': 'file'},
        'genre': {'value': '', 'from': ''},
      },
      'ms': 261000, 'size': 10 * 1024 * 1024, 'kbps': 320, 'format': 'mp3',
      'cover': 'file', 'words': 'timed online', 'lines': 38,
    });
    final by = {for (final (label, text, from) in rows) label: (text, from)};
    expect(by['Year'], ('2013', 'typed'));
    expect(by['Track'], ('1 of disc 1', 'file'));
    expect(by['Genre'], ('', ''));
    expect(by['Cover'], ('From the file or its folder', ''));
    expect(by['Lyrics'], ('Follow the song, 38 lines', 'LRCLIB'));
    expect(by['File'], ('MP3 · 320 kbps · 4:21 · 10.0 MB', ''));
    expect(by.containsKey('Where'), isFalse);
  });

  test('an answer with nothing in it still draws', () {
    expect(detailRows({}).map((r) => r.$1), contains('Lyrics'));
  });
}
