import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

/// One message of the Google Cast protocol. Only text is used, never binary.
@immutable
class CastMessage {
  const CastMessage({required this.from, required this.to, required this.space, required this.text});
  final String from, to, space, text;

  Map<String, dynamic> get body {
    try {
      final j = jsonDecode(text);
      return j is Map<String, dynamic> ? j : const {};
    } on FormatException {
      return const {};
    }
  }

  /// Protocol buffers by hand: seven fields do not need a code generator.
  Uint8List encode() {
    final out = BytesBuilder();
    void number(int v) {
      while (v > 127) {
        out.addByte(v & 127 | 128);
        v >>= 7;
      }
      out.addByte(v);
    }

    void words(int field, String s) {
      final b = utf8.encode(s);
      number(field << 3 | 2);
      number(b.length);
      out.add(b);
    }

    out.add(const [8, 0]); // Protocol version 1.0
    words(2, from);
    words(3, to);
    words(4, space);
    out.add(const [40, 0]); // The payload is text.
    words(6, text);
    return out.takeBytes();
  }

  /// Fields it does not know are passed over. Throws on a damaged message.
  static CastMessage decode(Uint8List b) {
    var i = 0;
    int number() {
      var v = 0, shift = 0;
      while (true) {
        if (i >= b.length || shift > 63) throw const FormatException('Damaged cast message');
        final c = b[i++];
        v |= (c & 127) << shift;
        if (c < 128) return v;
        shift += 7;
      }
    }

    final found = <int, String>{};
    while (i < b.length) {
      final key = number();
      switch (key & 7) {
        case 0:
          number();
        case 1:
          i += 8;
        case 2:
          final n = number();
          if (n < 0 || i + n > b.length) throw const FormatException('Damaged cast message');
          if (key >> 3 != 7) found[key >> 3] = utf8.decode(Uint8List.sublistView(b, i, i + n), allowMalformed: true);
          i += n;
        case 5:
          i += 4;
        default:
          throw const FormatException('Damaged cast message');
      }
    }
    return CastMessage(from: found[2] ?? '', to: found[3] ?? '', space: found[4] ?? '', text: found[6] ?? '');
  }
}

/// Puts the pieces that arrive from the network back together.
class CastFrames {
  var _held = Uint8List(0);

  List<CastMessage> add(List<int> data) {
    final all = Uint8List(_held.length + data.length)
      ..setAll(0, _held)
      ..setAll(_held.length, data);
    final out = <CastMessage>[];
    var i = 0;
    while (all.length - i >= 4) {
      final n = ByteData.sublistView(all, i, i + 4).getUint32(0);
      if (n > 1 << 20) throw const FormatException('Cast message too long');
      if (all.length - i - 4 < n) break;
      out.add(CastMessage.decode(Uint8List.sublistView(all, i + 4, i + 4 + n)));
      i += 4 + n;
    }
    _held = Uint8List.fromList(Uint8List.sublistView(all, i));
    return out;
  }
}

/// The speaker refused or never answered.
class CastProblem implements Exception {
  const CastProblem(this.type);
  final String type;
  @override
  String toString() => type;
}

abstract final class Space {
  static const connection = 'urn:x-cast:com.google.cast.tp.connection';
  static const heartbeat = 'urn:x-cast:com.google.cast.tp.heartbeat';
  static const receiver = 'urn:x-cast:com.google.cast.receiver';
  static const media = 'urn:x-cast:com.google.cast.media';
}

/// An open line to one speaker.
class CastLink {
  CastLink._(this._socket) {
    _socket.listen(_read, onError: (Object _) => close(), onDone: close, cancelOnError: true);
    // Writing to a line that has dropped reports here.
    _socket.done.then<void>((_) => close(), onError: (Object _) => close());
    _heard.start();
    _beat = Timer.periodic(const Duration(seconds: 5), (_) {
      if (_heard.elapsed > const Duration(seconds: 16)) return close();
      tell('receiver-0', Space.heartbeat, const {'type': 'PING'});
    });
    tell('receiver-0', Space.connection, const {'type': 'CONNECT', 'origin': <String, Object>{}});
  }

  /// Speakers sign their own certificates, so there is nothing to check them against.
  /// Nothing secret is sent to them.
  static Future<CastLink> open(String host, int port) async => CastLink._(await SecureSocket.connect(
        host,
        port,
        timeout: const Duration(seconds: 8),
        onBadCertificate: (_) => true,
      ));

  final SecureSocket _socket;
  final me = 'sender-${Random.secure().nextInt(1 << 32)}';
  final _frames = CastFrames();
  final _heard = Stopwatch();
  late final Timer _beat;
  final _waiting = <int, Completer<Map<String, dynamic>>>{};
  final _news = StreamController<CastMessage>.broadcast(sync: true);
  final _closed = Completer<void>();
  static var _lastId = 0;

  /// Everything the speaker says, answers included.
  Stream<CastMessage> get news => _news.stream;
  Future<void> get closed => _closed.future;
  bool get isOpen => !_closed.isCompleted;

  void _read(List<int> data) {
    _heard.reset();
    final List<CastMessage> all;
    try {
      all = _frames.add(data);
    } on FormatException {
      return close();
    }
    for (final m in all) {
      final body = m.body;
      if (m.space == Space.heartbeat) {
        if (body['type'] == 'PING') tell(m.from, Space.heartbeat, const {'type': 'PONG'});
        continue;
      }
      if (!isOpen) return;
      _news.add(m);
      _waiting.remove(body['requestId'])?.complete(body);
    }
  }

  void tell(String to, String space, Map<String, Object?> body) {
    if (!isOpen) return;
    final b = CastMessage(from: me, to: to, space: space, text: jsonEncode(body)).encode();
    _socket.add((BytesBuilder()
          ..add((ByteData(4)..setUint32(0, b.length)).buffer.asUint8List())
          ..add(b))
        .takeBytes());
  }

  /// Sends a request and waits for its answer.
  Future<Map<String, dynamic>> ask(String to, String space, Map<String, Object?> body,
      {Duration patience = const Duration(seconds: 10)}) {
    if (!isOpen) return Future.error(const CastProblem('CLOSED'));
    final id = ++_lastId;
    final c = _waiting[id] = Completer();
    tell(to, space, {...body, 'requestId': id});
    return c.future.timeout(patience, onTimeout: () {
      _waiting.remove(id);
      throw const CastProblem('TIMEOUT');
    });
  }

  void close() {
    if (!isOpen) return;
    _closed.complete();
    _beat.cancel();
    for (final c in _waiting.values) {
      c.completeError(const CastProblem('CLOSED'));
    }
    _waiting.clear();
    // Often closed by someone listening to it, so it has to finish first.
    scheduleMicrotask(_news.close);
    _socket.destroy();
  }
}
