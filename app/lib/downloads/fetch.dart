import 'dart:async';
import 'dart:io';

/// The server answered, but not with the song.
class Refused implements Exception {
  const Refused(this.status);
  final int status;
  @override
  String toString() => 'The server answered $status';
}

class _Stopped implements Exception {
  const _Stopped();
}

/// Brings one song into a file. It can stand still for a while, or be stopped.
class Fetch {
  Fetch(this.id);
  final String id;
  HttpClientRequest? _ask;
  StreamSubscription<List<int>>? _sub;
  Completer<int>? _done;
  Timer? _still;
  var over = false, _resting = false;

  static const _patience = Duration(seconds: 40);
  static final _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..autoUncompress = false;

  /// The size of the file, once all of it is in [to]. With [wait] it starts standing still.
  Future<int> get(Uri from, Map<String, String>? headers, File to, {bool wait = false}) async {
    await to.parent.create(recursive: true);
    final ask = _ask = await _http.getUrl(from);
    if (over) {
      ask.abort();
      throw const _Stopped();
    }
    headers?.forEach(ask.headers.set);
    // The server may have to make a smaller copy first.
    final answer = await ask.close().timeout(const Duration(minutes: 2));
    if (answer.statusCode != 200) {
      unawaited(answer.drain<void>().catchError((Object _) {}));
      throw Refused(answer.statusCode);
    }
    final size = await _save(answer, to, wait);
    if (size == 0 || answer.contentLength >= 0 && size != answer.contentLength) throw const HttpException('It arrived incomplete');
    if (over) throw const _Stopped();
    return size;
  }

  void _tick() {
    _still?.cancel();
    if (!_resting && !over) _still = Timer(_patience, () => _fail(TimeoutException('No data', _patience)));
  }

  void _fail(Object e) {
    unawaited(_sub?.cancel());
    if (!(_done?.isCompleted ?? true)) _done!.completeError(e);
  }

  Future<int> _save(Stream<List<int>> from, File to, bool wait) async {
    if (over) throw const _Stopped();
    final f = await to.open(mode: FileMode.write);
    var size = 0;
    final done = _done = Completer<int>();
    Future<void> writing = Future.value();
    try {
      _sub = from.listen(
        (d) {
          size += d.length;
          _tick();
          // One piece at a time, so a large file never fills the memory.
          writing = f.writeFrom(d);
          _sub!.pause(writing.catchError((Object e) {
            _fail(e);
            return f;
          }));
        },
        onError: _fail,
        onDone: () {
          if (!done.isCompleted) done.complete(size);
        },
        cancelOnError: true,
      );
      if (wait) rest(true);
      _tick();
      return await done.future;
    } finally {
      _still?.cancel();
      try {
        await writing;
      } on FileSystemException {
        // Told already.
      }
      await f.close();
    }
  }

  /// Stands still while the song that plays waits for data.
  void rest(bool on) {
    if (on == _resting || _sub == null) return;
    _resting = on;
    on ? _sub!.pause() : _sub!.resume();
    _tick();
  }

  void cancel() {
    if (over) return;
    over = true;
    _still?.cancel();
    _ask?.abort();
    _fail(const _Stopped());
  }
}

Future<void> deleteQuietly(File f) async {
  try {
    if (await f.exists()) await f.delete();
  } on FileSystemException {
    // Cleared at the next start.
  }
}
