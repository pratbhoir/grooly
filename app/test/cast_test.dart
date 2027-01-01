// Plays on tool/demo_speaker.py, a pretend Google Cast speaker.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:grooly/cast/cast.dart';
import 'package:grooly/cast/finder.dart';
import 'package:grooly/cast/link.dart';
import 'package:grooly/cast/relay.dart';
import 'package:grooly/core/models.dart';
import 'package:grooly/main.dart';
import 'package:grooly/player/ahead.dart';
import 'package:grooly/player/player.dart';

import 'harness.dart';

void main() {
  test('messages survive being cut anywhere', () {
    final text = '{"type":"X","title":"ਸਿੱਰਾ ${'x' * 300}"}';
    final one = CastMessage(from: 'a', to: 'b', space: 'c', text: text).encode();
    final framed = [0, 0, one.length >> 8, one.length & 255, ...one];
    final all = [...framed, ...framed];
    for (final cut in [1, 3, 4, 5, 90, framed.length, framed.length + 2]) {
      final f = CastFrames();
      final got = [...f.add(all.sublist(0, cut)), ...f.add(all.sublist(cut))];
      expect(got.map((m) => m.text), [text, text]);
    }
    expect(() => CastFrames().add([255, 255, 255, 255]), throwsFormatException);
    expect(() => CastMessage.decode(Uint8List.fromList([18, 200, 1, 65])), throwsFormatException);
  });

  test('parts of files', () {
    expect(CastRelay.range(null, 100), isNull);
    expect(CastRelay.range('bytes=0-', 100), (0, 99));
    expect(CastRelay.range('bytes=10-19', 100), (10, 19));
    expect(CastRelay.range('bytes=90-500', 100), (90, 99));
    expect(CastRelay.range('bytes=-20', 100), (80, 99));
    expect(() => CastRelay.range('bytes=100-', 100), throwsRangeError);
  });

  test('address in the speaker\'s network', () {
    expect(CastRelay.nearest(['127.0.0.1', '10.8.0.2', '192.168.0.40'], '192.168.0.17'), '192.168.0.40');
    expect(CastRelay.nearest(['127.0.0.1', '10.8.0.2', '192.168.0.40'], '10.8.3.1'), '10.8.0.2');
  });

  const port = 1993;
  final h = Harness(1992)..hooks();
  late Process speaker;
  final said = StreamController<String>.broadcast();
  final wifi = <Object?>[];
  var visible = <Map<String, Object?>>[];

  setUpAll(() async {
    speaker = await Process.start(
        Platform.environment['PYTHON'] ?? 'python', ['-B', 'tool/demo_speaker.py', '--port', '$port']);
    speaker.stderr.transform(utf8.decoder).listen((s) => stdout.write('SPEAKER $s'));
    speaker.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(said.add);
    await said.stream.firstWhere((l) => l == 'READY').timeout(const Duration(seconds: 15));
    final m = h.binding.defaultBinaryMessenger;
    m.setMockStreamHandler(
      const EventChannel('app.grooly/speakers'),
      MockStreamHandler.inline(onListen: (_, sink) => visible.isEmpty ? null : sink.success(visible)),
    );
    m.setMockMethodCallHandler(const MethodChannel('app.grooly/wifi'), (c) async => wifi.add(c.arguments));
  });
  tearDownAll(() => speaker.kill());

  Future<Map<String, dynamic>> tell(String word) async {
    final answer = said.stream.firstWhere((l) => l.startsWith('STATE '));
    speaker.stdin.writeln(word);
    await speaker.stdin.flush();
    return jsonDecode((await answer.timeout(const Duration(seconds: 5))).substring(6)) as Map<String, dynamic>;
  }

  testWidgets(
    'cast',
    (tester) => h.run(tester, () async {
      Future<void> settle(bool Function() ok, String what) async {
        for (var i = 0; i < 60 && !ok(); i++) {
          await h.wait(150);
        }
        if (!ok()) fail('$what did not happen. Speaker: ${await tell('state')}');
      }

      /// Waits until the speaker has fetched its [n]th song, and a little for what the app then says.
      Future<void> arrived(int n) async {
        for (var i = 0; i < 60 && (await tell('state'))['media']?['id'] != n; i++) {
          await h.wait(150);
        }
        await h.wait(400);
      }

      await tester.pumpWidget(RepaintBoundary(key: h.key, child: const Starter()));
      await h.until(find.text('Scan code'), 'Connect');
      final app = await h.signIn();
      final player = app.player;
      List<Entry> queue() => player.now.value.queue;
      Future<List<Map<String, dynamic>>> loads() async => maps((await tell('state'))['loads']);

      final all = (await app.api.folderTracks('')).toList();
      final good = all.where((t) => t.type != 'flac').take(4).toList();
      final bad = all.firstWhere((t) => t.type == 'flac');
      await player.playAll([good[0], good[1], bad, good[2]], const PlaySource('', 'Album', 'Test'));
      await player.seek(const Duration(seconds: 40));
      await h.wait(500);

      // Nothing on the network yet.
      await h.press(find.byTooltip('Play on a speaker').hitTestable(), 'cast in the mini player');
      await h.shot('100-looking');
      await h.wait(7000);
      await h.until(find.textContaining('No speakers found'), 'help');
      await h.shot('101-none');

      visible = [
        {'id': 'k', 'name': 'Kitchen speaker', 'model': 'Google Nest Mini', 'can': '4', 'host': '127.0.0.1', 'port': port},
        {'id': 't', 'name': 'Living room TV', 'model': 'Chromecast', 'can': '5', 'host': '127.0.0.1', 'port': 9},
        {'id': 'g', 'name': 'Whole house', 'model': 'Google Cast Group', 'can': '36', 'host': '127.0.0.1', 'port': 9},
      ];
      await h.press(find.text('Search again'), 'again');
      await h.until(find.text('Whole house'), 'speakers');
      await h.shot('102-speakers');

      // One that does not answer: the music goes on here.
      await h.press(find.text('Living room TV'), 'TV');
      await h.until(find.textContaining('Could not connect to Living room TV'), 'reason');
      expect(player.audio.playing, isTrue);
      expect(player.cast.value.step, CastStep.off);

      await tester.tap(find.text('Kitchen speaker'));
      await h.wait(150);
      expect(player.cast.value.step, CastStep.connecting);
      await settle(() => player.cast.value.on && player.playing.value && !player.busy.value, 'casting');
      await h.wait(600);
      expect(player.audio.playing, isFalse);
      expect(find.text('Playing on Kitchen speaker'), findsOneWidget);
      // The speaker gets its own music, so none is fetched for the queue.
      final kept = app.ahead.value.length;
      Ahead.patience = Duration.zero;
      app.ahead.look();
      await h.wait(1200);
      expect(app.ahead.value.length, kept);
      Ahead.patience = const Duration(minutes: 5);
      await h.shot('103-mini');
      var first = (await loads()).single;
      expect(first['title'], good[0].title);
      expect(first['from'], inInclusiveRange(40, 60));
      expect(first['range'], isTrue);
      expect(first['open'], '*');
      expect(first['type'], first['served']);
      expect(first['cover'], greaterThan(100));
      expect(wifi, [true]);
      expect(player.position.inSeconds, inInclusiveRange(40, 62));

      // The player page, its sheet and the volume.
      await h.press(find.text('Playing on Kitchen speaker'), 'mini player');
      await h.until(find.text('Playing on'), 'the player');
      await h.shot('104-player');
      await h.press(find.byTooltip('Playing on Kitchen speaker').hitTestable(), 'cast');
      await h.until(find.text('Stop casting'), 'sheet');
      await tester.drag(find.byType(Slider).last, const Offset(80, 0));
      await h.wait(500);
      await h.shot('105-connected');
      expect((await tell('state'))['level'], player.cast.value.volume.clamp(.41, 1));
      Navigator.pop(tester.element(find.text('Stop casting')));
      await h.wait(400);
      await player.androidSetRemoteVolume(10);
      await player.androidAdjustRemoteVolume(AndroidVolumeDirection.raise);
      await h.wait(400);
      expect((await tell('state'))['level'], .55);

      // Controls, also from the speaker's side.
      await h.press(find.byIcon(Icons.pause_rounded).hitTestable(), 'pause');
      expect(((await tell('state'))['media'] as Map)['state'], 'PAUSED');
      final still = player.position;
      await h.wait(600);
      expect(player.position, still);
      await player.seek(const Duration(seconds: 90));
      await player.play();
      await h.wait(400);
      expect(((await tell('state'))['media'] as Map)['now'], inInclusiveRange(90, 93));
      expect(player.position.inSeconds, inInclusiveRange(90, 93));
      await tell('pause');
      await settle(() => !player.playing.value, 'pause by voice');
      await player.play();

      // Queue changes while casting, and the next song by itself.
      await player.addToQueue(good[3]);
      await player.move(4, 1);
      await player.removeEntry(queue()[2].id);
      expect(queue().map((e) => e.track.title), [good[0], good[3], bad, good[2]].map((t) => t.title));
      await tell('finish');
      await settle(() => player.now.value.index == 1 && !player.busy.value, 'the next song');
      expect((await loads()).last, containsPair('title', good[3].title));
      expect((await loads()).last['from'], 0);

      // A song the speaker cannot play is passed over.
      await player.skipToNext();
      await settle(() => player.now.value.index == 3 && player.playing.value && !player.busy.value, 'passing over');
      expect((await loads()).last['title'], good[2].title);

      // Quick skipping ends on the last one asked for.
      final before = (await loads()).length;
      unawaited(player.jumpTo(queue()[0].id));
      unawaited(player.jumpTo(queue()[1].id));
      unawaited(player.jumpTo(queue()[3].id));
      unawaited(player.jumpTo(queue()[1].id));
      await h.wait(1500);
      expect(player.now.value.index, 1);
      expect((await loads()).length, before + 4);
      // The speaker fetches each song before it says so, which takes longer on a busy computer.
      await arrived(before + 4);
      expect((await tell('state'))['media'], allOf(containsPair('id', before + 4), containsPair('state', 'PLAYING')));
      expect((await loads()).length, before + 4);
      expect(player.now.value.index, 1);

      // Paused and moved before the song has arrived.
      unawaited(player.jumpTo(queue()[0].id));
      await player.seek(const Duration(seconds: 30));
      await player.pause();
      await arrived(before + 5);
      final m = (await tell('state'))['media'] as Map;
      expect((m['state'], (m['now'] as num).round()), ('PAUSED', 30));
      await player.play();
      await h.wait(400);

      // Wi-Fi drops for a moment: the song goes on and no new one is sent.
      final count = (await loads()).length;
      await tell('drop');
      await h.wait(1500);
      expect(player.cast.value.on, isTrue);
      expect(player.playing.value, isTrue);
      expect(player.busy.value, isFalse);
      expect((await loads()).length, count);
      await player.pause();
      await h.wait(300);
      expect(((await tell('state'))['media'] as Map)['state'], 'PAUSED');
      await player.play();

      // Sleep timer and the end of the queue.
      player.sleepAtEnd();
      await tell('finish');
      await settle(() => !player.playing.value, 'sleep');
      expect(player.now.value.index, 1);
      expect((await loads()).length, count);
      await player.jumpTo(queue().last.id);
      await settle(() => player.playing.value && !player.busy.value, 'last song');
      await tell('finish');
      await settle(() => !player.playing.value && player.now.value.index == 0, 'the end');

      // A file on the phone never touches the server.
      final file = File('${h.dir.path}/own song.wav');
      await file.writeAsBytes([...utf8.encode('RIFF'), ...List.generate(400000, (i) => i * 7 & 255)]);
      await player.addToQueue(Track.of({
        'id': 'phone-1', 'title': 'Own song', 'album': '', 'albumId': '', 'artists': <Object>[],
        'seconds': 100, 'path': file.path.replaceAll(r'\', '/'), 'cover': 'phone-1',
      }));
      await player.jumpTo(queue().last.id);
      await settle(() => player.playing.value && !player.busy.value, 'phone song');
      final own = (await loads()).last;
      expect((own['title'], own['size'], own['range'], own['type'], own['cover']), ('Own song', 400004, true, 'audio/wav', 0));

      // Back to the phone, paused in the same place with the changed queue.
      await player.seek(const Duration(seconds: 70));
      await h.wait(400);
      await h.press(find.byTooltip('Playing on Kitchen speaker').hitTestable(), 'cast');
      await h.press(find.text('Stop casting'), 'stop');
      await settle(() => !player.cast.value.on, 'stopping');
      await h.wait(500);
      final after = await tell('state');
      expect((after['app'], after['stops']), (null, 1));
      expect(player.playing.value, isFalse);
      expect(player.position.inSeconds, inInclusiveRange(70, 72));
      expect(player.audio.audioSources.length, 5);
      expect((await app.disk.read('queue.json') as Map)['position'], inInclusiveRange(70000, 72000));
      expect(wifi, [true, false]);
      await player.play();
      await h.wait(400);
      expect(player.audio.playing, isTrue);
      expect(player.position.inSeconds, inInclusiveRange(70, 74));

      // Someone else takes the speaker.
      Future<void> again() async {
        expect(await player.castTo(player.cast.value.speaker ?? _kitchen(port)), isNull);
        await settle(() => player.playing.value && !player.busy.value, 'casting again');
      }

      await again();
      await tell('end');
      await settle(() => !player.cast.value.on, 'end at the speaker');
      await h.until(find.textContaining('Kitchen speaker stopped'), 'message');
      expect(player.playing.value, isFalse);

      // The speaker loses power.
      await player.play();
      await again();
      await tell('away');
      await settle(() => !player.cast.value.on || player.busy.value, 'noticing');
      for (var i = 0; i < 90 && player.cast.value.on; i++) {
        await h.wait(150);
      }
      expect(player.cast.value.on, isFalse);
      await tell('back');

      // Play, pressed in the car, brings the music from the speaker to the car. So does a list there.
      final phone = h.binding.defaultBinaryMessenger;
      for (final start in [player.play, () => player.playFromMediaId('album:${good[0].albumId}')]) {
        phone.setMockMethodCallHandler(const MethodChannel('app.grooly/phone'), null);
        await player.play();
        await again();
        await player.pause();
        await settle(() => !player.playing.value, 'pause before driving');
        phone.setMockMethodCallHandler(const MethodChannel('app.grooly/phone'), (c) async => c.method == 'car' ? true : null);
        await start();
        await settle(() => player.audio.playing && !player.cast.value.on, 'music in the car');
        await h.wait(600);
        expect((await tell('state'))['app'], isNull);
      }
      phone.setMockMethodCallHandler(const MethodChannel('app.grooly/phone'), null);

      // Signing out silences the speaker.
      await player.play();
      await again();
      await app.signOut();
      await h.wait(800);
      expect((await tell('state'))['app'], isNull);
      expect((await tell('state'))['bad'], isEmpty);
    }),
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

Speaker _kitchen(int port) =>
    Speaker(id: 'k', name: 'Kitchen speaker', model: 'Google Nest Mini', host: '127.0.0.1', port: port);
