import 'dart:math';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:grooly/core/models.dart';
import 'package:grooly/core/quality.dart';
import 'package:grooly/core/settings.dart';
import 'package:grooly/downloads/downloads.dart';
import 'package:grooly/player/apart.dart';
import 'package:grooly/player/levels.dart';
import 'package:grooly/player/sound.dart';
import 'package:grooly/widgets/common.dart';

Track _song(String file, int kbps, {int seconds = 200}) =>
    Track(id: file, title: file, album: '', albumId: '', artists: const [], seconds: seconds, filepath: '/m/$file', image: '', bitrate: kbps);

void main() {
  test('knows mobile data from Wi-Fi', () {
    expect(Network.mobile([ConnectivityResult.wifi]), isFalse);
    expect(Network.mobile([ConnectivityResult.mobile]), isTrue);
    expect(Network.mobile([ConnectivityResult.mobile, ConnectivityResult.vpn]), isTrue);
    expect(Network.mobile([ConnectivityResult.mobile, ConnectivityResult.wifi]), isFalse);
    expect(Network.mobile([ConnectivityResult.none]), isNull);
    expect(Network.mobile([]), isNull);
  });

  test('small files stay as they are', () {
    expect(servedAs(_song('a.mp3', 128), Quality.normal), Quality.original);
    expect(servedAs(_song('a.mp3', 320), Quality.high), Quality.high);
    expect(servedAs(_song('a.flac', 200), Quality.high), Quality.high);
    expect(roughSize([_song('a.mp3', 320), _song('b.mp3', 100)]), 200 * 420 * 125);
    expect(roughSize([_song('a.mp3', 320), _song('b.mp3', 100)], Quality.normal), 200 * 228 * 125);
    expect([for (final q in Quality.values) q.mbPerHour], [0, 115, 58, 29]);
  });

  test('sees what a downloaded file is', () {
    List<int> b(String s) => s.padRight(12).codeUnits;
    expect(kindOfBytes(b('OggS')), 'opus');
    expect(kindOfBytes(b('fLaC')), 'flac');
    expect(kindOfBytes(b('ID3')), 'mp3');
    expect(kindOfBytes([0, 0, 0, 28, ...'ftypisom'.codeUnits]), 'm4a');
    expect(kindOfBytes([255, 251, 144, 0, 0, 0, 0, 0, 0, 0, 0, 0]), isNull);
    expect(kindOfBytes(const []), isNull);
    expect((kindFamily('ogg'), kindFamily('alac'), kindFamily('mp3')), ('opus', 'm4a', 'mp3'));
    final s = Saved(track: _song('a.flac', 900), state: SaveState.done, kind: 'opus');
    expect(s.fileName, 'a.flac.opus');
    expect(Saved.of(s.toJson())!.kind, 'opus');
  });

  test('settings are kept, and old ones still open', () {
    const s = Settings(fade: true, fadeSeconds: 4, even: false, skip: true, apart: false, wifi: Quality.high, mobile: Quality.saving, keep: Quality.normal);
    final back = Settings.of(s.toJson());
    expect(back.toJson(), s.toJson());
    final old = Settings.of({'wifiOnly': true, 'limitGb': 20});
    expect((old.fade, old.even, old.skip, old.apart, old.wifi, old.mobile, old.keep, old.limitGb),
        (false, true, false, true, Quality.original, Quality.normal, Quality.original, 20));
    expect(Settings.of({'mobile': 'nonsense', 'fadeSeconds': 99}).fadeSeconds, 12);
  });

  test('turns songs to the same level', () {
    double v(double? gain, {double? album, double? usual = -8, bool whole = false}) =>
        Sound.volumeOf(Level(gain: gain, album: album), usual: usual, album: whole);
    expect(v(-10), closeTo(.501, .001));
    expect(v(2), 1);
    expect(v(null), closeTo(.631, .001));
    expect(v(-10, usual: null), 1);
    expect(v(-10, album: -4, whole: true), 1);
    expect(v(-10, whole: true), closeTo(.631, .001)); // the songs of an album stay in proportion
    final l = Level.of({'gain': -3, 'head': 1200, 'tail': 'x'});
    expect((l.gain, l.head.inMilliseconds, l.tail.inMilliseconds, l.album), (-3.0, 1200, 0, null));
  });

  test('keeps artists apart whenever that is possible', () {
    for (var seed = 0; seed < 200; seed++) {
      final r = Random(seed);
      final counts = [for (var i = 0; i < 1 + r.nextInt(6); i++) 1 + r.nextInt(8)];
      final songs = [for (final (a, n) in counts.indexed) for (var i = 0; i < n; i++) ('$a', i)];
      final out = apart(songs, (s) => s.$1, random: r);
      expect(out.toSet(), songs.toSet());
      expect(out.length, songs.length);
      if (counts.reduce(max) * 2 <= songs.length + 1) {
        for (var i = 1; i < out.length; i++) {
          expect(out[i].$1, isNot(out[i - 1].$1), reason: 'seed $seed');
        }
      }
    }
    expect(apart(<int>[], (_) => ''), isEmpty);
  });

  testWidgets('play and pause may change back and forth at once', (tester) async {
    for (final on in [false, true, false, true]) {
      await tester.pumpWidget(MaterialApp(home: Center(child: PlayButton(onPressed: () {}, playing: on))));
      await tester.pump(const Duration(milliseconds: 20));
      expect(tester.takeException(), isNull);
    }
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
    expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);
  });
}
