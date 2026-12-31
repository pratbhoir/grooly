class _Turn {
  _Turn(this.sure);
  Future<void> last = Future.value();
  int n = 0;

  /// What the server is known to have.
  bool sure;
}

/// Saves one choice at a time for each thing. When somebody changes their mind
/// quickly the last choice wins, and if that one can't be saved, what is shown
/// goes back to what the server still has.
class Turns {
  final _of = <String, _Turn>{};

  Future<void> set(String key, bool on, Future<void> Function() save, void Function(bool) show) async {
    final t = _of.putIfAbsent(key, () => _Turn(!on));
    final n = ++t.n, before = t.last;
    show(on);
    final mine = () async {
      await before;
      if (n != t.n) return; // Changed again before it was sent.
      try {
        await save();
        t.sure = on;
      } on Exception {
        if (n != t.n) return;
        show(t.sure);
        rethrow;
      }
    }();
    t.last = mine.then((_) {}, onError: (Object _) {});
    try {
      await mine;
    } finally {
      if (n == t.n) _of.remove(key);
    }
  }
}
