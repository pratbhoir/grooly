import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Text that another app handed over with its Share button. Null while there is none.
class Shared extends ValueNotifier<String?> {
  Shared() : super(null);
  static const _channel = MethodChannel('app.grooly/share');

  Future<void> open() async {
    _channel.setMethodCallHandler((_) => _take());
    await _take();
  }

  Future<void> _take() async {
    try {
      final t = await _channel.invokeMethod<String>('take');
      if (t != null && t.trim().isNotEmpty) value = t.trim();
    } on MissingPluginException {
      // Not on Android, as in tests.
    }
  }

  /// Opens a page outside the app, such as a song on YouTube Music. Says whether it worked.
  Future<bool> visit(String address) async {
    try {
      return await _channel.invokeMethod<bool>('visit', address) ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  /// The text, once.
  String? use() {
    final t = value;
    value = null;
    return t;
  }
}
