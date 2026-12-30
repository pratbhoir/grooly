import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A device that plays what it is sent over Wi-Fi.
@immutable
class Speaker {
  const Speaker({required this.id, required this.name, required this.model, required this.host, required this.port, this.can = 4});
  final String id, name, model, host;
  final int port;

  /// What the device says it can do, one bit each.
  final int can;

  bool get screen => can & 1 != 0;
  bool get group => can & 32 != 0 || model == 'Google Cast Group';

  static Speaker? of(Object? j) {
    if (j is! Map) return null;
    final host = j['host'], port = j['port'], id = j['id'];
    if (host is! String || port is! int || id is! String) return null;
    final name = '${j['name'] ?? ''}'.trim();
    return Speaker(
      id: id,
      name: name.isEmpty ? 'Speaker' : name,
      model: '${j['model'] ?? ''}',
      host: host,
      port: port,
      can: int.tryParse('${j['can']}') ?? 4,
    );
  }
}

/// Speakers on this Wi-Fi. Android looks for them only while someone listens.
Stream<List<Speaker>> findSpeakers() => const EventChannel('app.grooly/speakers')
    .receiveBroadcastStream()
    .map((all) => [for (final j in all as List) ?Speaker.of(j)]
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())));

/// Keeps Wi-Fi awake with the screen off, because the phone passes the music on.
Future<void> holdWifi(bool on) async {
  try {
    await const MethodChannel('app.grooly/wifi').invokeMethod<void>('hold', on);
  } on MissingPluginException {
    // Not on Android.
  } on PlatformException {
    // Some phones refuse. The music still plays, with a higher chance of gaps.
  }
}
