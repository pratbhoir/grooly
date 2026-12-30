import 'dart:async';
import 'dart:io';
import 'dart:math';

import '../core/models.dart';

/// Where a song or cover is: a file on this phone, or an address with the headers it needs.
class RelaySource {
  const RelaySource.file(File this.file)
      : url = null,
        headers = const {};
  const RelaySource.web(Uri this.url, this.headers) : file = null;
  final File? file;
  final Uri? url;
  final Map<String, String> headers;
}

/// Hands songs to a speaker. The server gives them only to someone signed in, which a
/// speaker cannot be, and downloads are only on this phone.
///
/// It runs only while casting, and gives out only the last few songs asked for, at
/// addresses nobody else on the network can guess.
class CastRelay {
  CastRelay({required this.song, required this.cover, String Function(Track)? kind}) : kind = kind ?? ((t) => t.type);

  /// File type of a song as it is sent. A download may be a smaller file of another type.
  final String Function(Track) kind;

  /// Looked up on each request, so a new sign-in is used at once.
  final RelaySource? Function(Track) song, cover;

  HttpServer? _server;
  final _http = HttpClient()
    ..autoUncompress = false
    ..connectionTimeout = const Duration(seconds: 10);
  final _offered = <String, Track>{};
  late String _host;

  /// Opens at the address of this phone that [speaker] can reach.
  Future<void> open(String speaker) async {
    await close();
    final all = [
      for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4, includeLoopback: true))
        for (final a in i.addresses) a.address,
    ];
    _host = nearest(all, speaker) ?? '127.0.0.1';
    final s = _server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    s.autoCompress = false;
    s.listen((r) => unawaited(_answer(r)), onError: (Object _) {});
  }

  Future<void> close() async {
    _offered.clear();
    final s = _server;
    _server = null;
    await s?.close(force: true);
  }

  /// The address sharing the longest beginning with [target], so the one in the same network.
  static String? nearest(List<String> mine, String target) {
    int bits(String s) => s.split('.').fold(0, (n, p) => n << 8 | (int.tryParse(p) ?? 0) & 255);
    String? best;
    var least = 1 << 40;
    for (final a in mine) {
      final apart = bits(a) ^ bits(target);
      if (apart < least) (best, least) = (a, apart);
    }
    return best;
  }

  /// Addresses for [t], good until a few more songs have been offered.
  ({Uri song, Uri cover}) offer(Track t) {
    final key = List.generate(4, (_) => Random.secure().nextInt(1 << 32).toRadixString(16).padLeft(8, '0')).join();
    _offered[key] = t;
    while (_offered.length > 4) {
      _offered.remove(_offered.keys.first);
    }
    Uri at(String name) => Uri(scheme: 'http', host: _host, port: _server!.port, path: '/$key/$name');
    return (song: at('song${kind(t).isEmpty ? '' : '.${kind(t)}'}'), cover: at('cover'));
  }

  static String mime(String type) => switch (type) {
        'flac' => 'audio/flac',
        'm4a' || 'm4b' || 'mp4' || 'alac' => 'audio/mp4',
        'aac' => 'audio/aac',
        'ogg' || 'oga' || 'opus' => 'audio/ogg',
        'wav' => 'audio/wav',
        'webm' => 'audio/webm',
        'aif' || 'aiff' => 'audio/aiff',
        'wma' => 'audio/x-ms-wma',
        _ => 'audio/mpeg',
      };

  /// The first and last byte wanted, null for all of it. Throws when outside the file.
  static (int, int)? range(String? header, int length) {
    final m = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(header?.trim() ?? '');
    if (m == null || m[1]!.isEmpty && m[2]!.isEmpty) return null;
    if (m[1]!.isEmpty) return (max(0, length - int.parse(m[2]!)), length - 1);
    final from = int.parse(m[1]!);
    final to = m[2]!.isEmpty ? length - 1 : min(int.parse(m[2]!), length - 1);
    if (from >= length || to < from) throw RangeError('Outside the file');
    return (from, to);
  }

  Future<void> _answer(HttpRequest r) async {
    final out = r.response;
    try {
      // The player on the speaker is a web page, and pages need this to read other sites.
      out.headers
        ..set('Access-Control-Allow-Origin', '*')
        ..set('Access-Control-Allow-Headers', 'Content-Type, Accept-Encoding, Range')
        ..set('Access-Control-Expose-Headers', 'Content-Length, Content-Range, Accept-Ranges');
      final path = r.uri.pathSegments;
      final t = path.length == 2 ? _offered[path.first] : null;
      final music = t != null && path.last.startsWith('song');
      final from = t == null ? null : music ? song(t) : cover(t);
      if (r.method == 'OPTIONS') {
        out.statusCode = HttpStatus.noContent;
      } else if (r.method != 'GET' && r.method != 'HEAD') {
        out.statusCode = HttpStatus.methodNotAllowed;
      } else if (t == null || from == null) {
        out.statusCode = HttpStatus.notFound;
      } else {
        await _send(r, from, music ? mime(kind(t)) : null);
      }
      await out.close();
    } on Object {
      // The speaker hung up, as it does when seeking, or the server went away.
      try {
        out.statusCode = HttpStatus.badGateway;
      } on Object {
        // Too late to say so.
      }
      try {
        await out.close();
      } on Object {
        // Already closed.
      }
    }
  }

  Future<void> _send(HttpRequest r, RelaySource from, String? type) async {
    final out = r.response, head = r.method == 'HEAD';
    final asked = r.headers.value(HttpHeaders.rangeHeader);
    final file = from.file;
    if (file != null) {
      final length = await file.length();
      final (int, int)? part;
      try {
        part = range(asked, length);
      } on RangeError {
        out.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        out.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$length');
        return;
      }
      final (first, last) = part ?? (0, length - 1);
      out.headers
        ..set(HttpHeaders.acceptRangesHeader, 'bytes')
        ..set(HttpHeaders.contentTypeHeader, type ?? 'image/jpeg');
      if (part != null) {
        out.statusCode = HttpStatus.partialContent;
        out.headers.set(HttpHeaders.contentRangeHeader, 'bytes $first-$last/$length');
      }
      out.contentLength = last - first + 1;
      if (!head) await out.addStream(file.openRead(first, last + 1));
      return;
    }

    final q = await _http.openUrl(r.method, from.url!);
    from.headers.forEach(q.headers.set);
    if (asked != null) q.headers.set(HttpHeaders.rangeHeader, asked);
    final a = await q.close().timeout(const Duration(seconds: 20));
    out.statusCode = a.statusCode;
    for (final h in [HttpHeaders.contentRangeHeader, HttpHeaders.acceptRangesHeader, HttpHeaders.contentEncodingHeader]) {
      final v = a.headers.value(h);
      if (v != null) out.headers.set(h, v);
    }
    out.headers.set(HttpHeaders.contentTypeHeader,
        type ?? a.headers.value(HttpHeaders.contentTypeHeader) ?? 'application/octet-stream');
    if (a.contentLength >= 0) out.contentLength = a.contentLength;
    if (head) {
      await a.drain<void>();
    } else {
      await out.addStream(a);
    }
  }
}
