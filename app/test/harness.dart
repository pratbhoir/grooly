// Runs the real app against tool/demo_server.py with a pretend audio engine.
// Pictures of the screens go to build/screens.
// Needs Python: set PYTHON if it is not on the path.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:material_ui/material_ui.dart';
import 'package:grooly/core/app.dart';
import 'package:grooly/widgets/cover.dart';

class PretendAudio extends JustAudioPlatform {
  @override
  Future<AudioPlayerPlatform> init(InitRequest r) async => PretendPlayer(r.id);
  @override
  Future<DisposePlayerResponse> disposePlayer(DisposePlayerRequest r) async => DisposePlayerResponse();
  @override
  Future<DisposeAllPlayersResponse> disposeAllPlayers(DisposeAllPlayersRequest r) async => DisposeAllPlayersResponse();
}

class PretendPlayer extends AudioPlayerPlatform {
  PretendPlayer(super.id) {
    all.add(this);
  }

  /// Every player made so far. The first one plays the queue, the second one the ends of songs.
  static final all = <PretendPlayer>[];
  double volume = 1;
  final _events = StreamController<PlaybackEventMessage>.broadcast();
  int index = 0, count = 0;
  bool playing = false;
  Duration at = Duration.zero;
  final clock = Stopwatch();
  static const length = Duration(minutes: 3);

  Duration get position => at + clock.elapsed;
  void tell() => _events.add(
    PlaybackEventMessage(
      processingState: ProcessingStateMessage.ready,
      updateTime: DateTime.now(),
      updatePosition: position,
      bufferedPosition: length,
      duration: length,
      icyMetadata: null,
      currentIndex: index,
      androidAudioSessionId: null,
    ),
  );

  /// Stops the way Android does when a song cannot be read.
  void fail() {
    at = position;
    clock
      ..stop()
      ..reset();
    _events.add(
      PlaybackEventMessage(
        processingState: ProcessingStateMessage.idle,
        updateTime: DateTime.now(),
        updatePosition: at,
        bufferedPosition: at,
        duration: length,
        icyMetadata: null,
        currentIndex: index,
        androidAudioSessionId: null,
        errorCode: 2000 + (_fails++),
        errorMessage: 'Source error',
      ),
    );
  }

  static var _fails = 0;

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => _events.stream;
  @override
  Future<LoadResponse> load(LoadRequest r) async {
    final m = r.audioSourceMessage;
    count = m is ConcatenatingAudioSourceMessage ? m.children.length : 1;
    index = r.initialIndex ?? 0;
    at = r.initialPosition ?? Duration.zero;
    clock.reset();
    tell();
    return LoadResponse(duration: length);
  }

  @override
  Future<PlayResponse> play(PlayRequest r) async {
    clock.start();
    tell();
    return PlayResponse();
  }

  @override
  Future<PauseResponse> pause(PauseRequest r) async {
    clock.stop();
    tell();
    return PauseResponse();
  }

  @override
  Future<SeekResponse> seek(SeekRequest r) async {
    index = r.index ?? index;
    at = r.position ?? Duration.zero;
    clock.reset();
    tell();
    return SeekResponse();
  }

  @override
  Future<ConcatenatingInsertAllResponse> concatenatingInsertAll(ConcatenatingInsertAllRequest r) async {
    if (r.index <= index && count > 0) index += r.children.length;
    count += r.children.length;
    tell();
    return ConcatenatingInsertAllResponse();
  }

  @override
  Future<ConcatenatingRemoveRangeResponse> concatenatingRemoveRange(ConcatenatingRemoveRangeRequest r) async {
    if (r.startIndex < index) index -= r.endIndex - r.startIndex;
    count -= r.endIndex - r.startIndex;
    tell();
    return ConcatenatingRemoveRangeResponse();
  }

  @override
  Future<ConcatenatingMoveResponse> concatenatingMove(ConcatenatingMoveRequest r) async {
    if (r.currentIndex == index) {
      index = r.newIndex;
    } else if (r.currentIndex < index && r.newIndex >= index) {
      index--;
    } else if (r.currentIndex > index && r.newIndex <= index) {
      index++;
    }
    tell();
    return ConcatenatingMoveResponse();
  }

  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest r) async {
    volume = r.volume;
    return SetVolumeResponse();
  }
  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest r) async => SetSpeedResponse();
  @override
  Future<SetPitchResponse> setPitch(SetPitchRequest r) async => SetPitchResponse();
  @override
  Future<SetSkipSilenceResponse> setSkipSilence(SetSkipSilenceRequest r) async => SetSkipSilenceResponse();
  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest r) async => SetLoopModeResponse();
  @override
  Future<SetShuffleModeResponse> setShuffleMode(SetShuffleModeRequest r) async => SetShuffleModeResponse();
  @override
  Future<SetShuffleOrderResponse> setShuffleOrder(SetShuffleOrderRequest r) async => SetShuffleOrderResponse();
  @override
  Future<SetAndroidAudioAttributesResponse> setAndroidAudioAttributes(SetAndroidAudioAttributesRequest r) async =>
      SetAndroidAudioAttributesResponse();
  @override
  Future<DisposeResponse> dispose(DisposeRequest r) async => DisposeResponse();
}

class Harness {
  Harness(this.port);
  final int port;
  final binding = LiveTestWidgetsFlutterBinding();
  late Directory dir;
  late Process server;
  late WidgetTester tester;
  final problems = <String>[];
  final key = GlobalKey();

  void hooks() {
    binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
    setUpAll(() async {
      HttpOverrides.global = null;
      dir = await Directory.systemTemp.createTemp('grooly_app');
      server = await Process.start(Platform.environment['PYTHON'] ?? 'python', [
        '-B',
        'tool/demo_server.py',
        '--port',
        '$port',
      ]);
      server.stderr.transform(utf8.decoder).listen((s) => stdout.write('SERVER $s'));
      for (var i = 0; i < 40; i++) {
        try {
          await demo('/demo/log');
          break;
        } on SocketException {
          await Future<void>.delayed(const Duration(milliseconds: 150));
        }
      }
      await fonts();
      final m = binding.defaultBinaryMessenger;
      m.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
      for (final c in [
        'com.ryanheise.audio_service.client.methods',
        'com.ryanheise.audio_service.handler.methods',
        'com.ryanheise.audio_session',
        'com.ryanheise.android_audio_manager',
      ]) {
        m.setMockMethodCallHandler(MethodChannel(c), (_) async => c.contains('service') ? <dynamic, dynamic>{} : null);
      }
      m.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/connectivity_status'),
        (_) async => null,
      );
      FlutterSecureStorage.setMockInitialValues({});
      JustAudioPlatform.instance = PretendAudio();
      coverCache = CacheManager(
        Config(
          'covers',
          repo: JsonCacheInfoRepository.withFile(File('${dir.path}/covers.json')),
          fileService: HttpFileService(),
        ),
      );
    });
    tearDownAll(() async {
      server.kill();
      try {
        await dir.delete(recursive: true);
      } on FileSystemException {
        // Windows may still hold a file. The system clears its temporary folder.
      }
    });
  }

  Future<void> fonts() async {
    final sdk = File(Platform.resolvedExecutable).parent.path.split(RegExp(r'[\\/]bin[\\/]cache')).first;
    final at = '$sdk/bin/cache/artifacts/material_fonts';
    Future<ByteData> read(String f) async => ByteData.sublistView(await File('$at/$f').readAsBytes());
    final roboto = FontLoader('Roboto');
    for (final w in ['regular', 'medium', 'bold']) {
      roboto.addFont(read('roboto-$w.ttf'));
    }
    await roboto.load();
    await (FontLoader('MaterialIcons')..addFont(read('materialicons-regular.otf'))).load();
  }

  Future<Object?> demo(String path) async {
    final c = HttpClient();
    final r = await (await c.getUrl(Uri.parse('http://127.0.0.1:$port$path'))).close();
    final t = await utf8.decodeStream(r);
    c.close();
    return jsonDecode(t);
  }

  Future<void> size(double w, double h, {double text = 1}) async {
    tester.view
      ..devicePixelRatio = 2
      ..physicalSize = Size(w * 2, h * 2)
      ..padding = const FakeViewPadding(top: 56, bottom: 40)
      ..viewPadding = const FakeViewPadding(top: 56, bottom: 40);
    tester.platformDispatcher.textScaleFactorTestValue = text;
    await binding.setSurfaceSize(Size(w, h));
  }

  Future<void> wait([int ms = 900]) => tester.pump(Duration(milliseconds: ms));
  Future<void> shot(String name, [int after = 900]) async {
    await wait(after);
    await Directory('build/screens').create(recursive: true);
    final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await b.toImage();
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('build/screens/$name.png').writeAsBytes(png!.buffer.asUint8List());
    image.dispose();
  }

  Future<void> until(Finder f, String what) async {
    for (var i = 0; i < 60; i++) {
      if (f.evaluate().isNotEmpty) return;
      await wait(150);
    }
    await shot('stuck');
    fail('$what did not appear. Problems so far: $problems');
  }

  Future<void> press(Finder f, String what) async {
    await until(f, what);
    // It is there, but a page that is still sliding in takes no taps.
    await until(f.hitTestable(), '$what, to tap');
    await tester.tap(f.hitTestable().first);
    await wait(500);
  }

  /// Runs [steps], then fails if any error was reported meanwhile.
  Future<void> run(WidgetTester t, Future<void> Function() steps) async {
    tester = t;
    final old = FlutterError.onError;
    FlutterError.onError = (d) {
      // Names the widget too, so a layout fault can be found.
      final where = RegExp(r'\S+\.dart:\d+:\d+').firstMatch(d.toString().split('error-causing widget was').last)?.group(0) ?? '';
      problems.add('${d.exceptionAsString().split('\n').first} @ ${d.context} $where, screen ${tester.view.physicalSize / 2}');
    };
    try {
      await size(412, 915);
      await steps();
    } catch (e, s) {
      stdout.writeln('STOPPED $e');
      stdout.writeln(s.toString().split('\n').take(6).join('\n'));
      rethrow;
    } finally {
      stdout.writeln('PROBLEMS ${problems.length}\n${problems.toSet().join('\n')}');
      FlutterError.onError = old;
    }
    expect(problems, isEmpty);
  }

  Future<App> signIn() async {
    await press(find.text('Type the address'), 'address');
    await tester.enterText(find.byType(TextField).at(0), 'http://127.0.0.1:$port');
    await tester.enterText(find.byType(TextField).at(1), 'demo');
    await tester.enterText(find.byType(TextField).at(2), 'demo');
    await press(find.text('Connect'), 'button');
    await until(find.text('Jump back in'), 'Home');
    await wait(1500);
    return app;
  }

  App get app => ProviderScope.containerOf(tester.element(find.byType(Navigator).first)).read(appProvider);
}
