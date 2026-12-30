import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

import 'models.dart';

/// How large the songs are that a Grooly server sends. It makes the smaller ones itself.
enum Quality {
  original('Original', 0),
  high('High', 256),
  normal('Normal', 128),
  saving('Data saving', 64);

  const Quality(this.label, this.kbps);
  final String label;
  final int kbps;

  /// Megabytes for an hour of music.
  int get mbPerHour => (kbps * 3600 / 8 / 1000).round();

  static Quality of(Object? name, Quality otherwise) => values.asNameMap()[name] ?? otherwise;
}

const _whole = {'flac', 'wav', 'aiff', 'aif', 'alac', 'wma'};

/// What [t] is sent as when [wanted] is asked for: the server never makes a small file larger.
Quality servedAs(Track t, Quality wanted) =>
    !_whole.contains(t.type) && t.bitrate > 0 && t.bitrate <= wanted.kbps * 1.15 ? Quality.original : wanted;

/// Room the songs need on the phone, worked out from their length and bitrate.
int roughSize(Iterable<Track> tracks, [Quality quality = Quality.original]) => tracks.fold(0, (n, t) {
      final q = servedAs(t, quality);
      return n + t.seconds * (q == Quality.original ? t.bitrate : q.kbps) * 125;
    });

/// Whether the phone is on mobile data. Without an answer from Android it says no.
class Network extends ValueNotifier<bool> {
  Network() : super(false);
  Timer? _settling;

  Future<void> open() async {
    final c = Connectivity();
    // Between two networks there is a moment with none or both, so a change has to last.
    c.onConnectivityChanged.listen((l) {
      _settling?.cancel();
      _settling = Timer(const Duration(seconds: 2), () => _take(l));
    }, onError: (Object _) {});
    try {
      _take(await c.checkConnectivity().timeout(const Duration(seconds: 2)));
    } on Object {
      // Stays as if on Wi-Fi.
    }
  }

  void _take(List<ConnectivityResult> l) => value = mobile(l) ?? value;

  /// Null while there is no network.
  static bool? mobile(List<ConnectivityResult> l) {
    if (l.contains(ConnectivityResult.wifi) || l.contains(ConnectivityResult.ethernet)) return false;
    if (l.contains(ConnectivityResult.mobile)) return true;
    return l.isEmpty || l.every((e) => e == ConnectivityResult.none) ? null : false;
  }
}
