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

  /// The text, once.
  String? use() {
    final t = value;
    value = null;
    return t;
  }
}
