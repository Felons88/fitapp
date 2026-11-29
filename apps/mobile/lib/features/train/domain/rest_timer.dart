/// Rest countdown driven by an injected monotonic clock (architecture/04-mobile).
class RestTimer {
  RestTimer(this.total, this._elapsed);
  Duration total;
  final Duration Function() _elapsed;
  Duration? _startedAt;
  Duration _base = Duration.zero;
  bool _paused = false;

  void start() {
    _startedAt = _elapsed();
    _paused = false;
    _base = total;
  }

  /// F08: retargets the countdown to a coach-suggested duration, then starts
  /// (or restarts) it. Advisory only — the user triggers this, never the app.
  void retarget(Duration next) {
    total = next;
    start();
  }

  void pause() {
    if (_startedAt != null && !_paused) {
      _base = remaining;
      _paused = true;
    }
  }

  void resume() {
    if (_paused) {
      _startedAt = _elapsed();
      _paused = false;
    }
  }

  void skip() {
    _startedAt = null;
    _paused = false;
    _base = Duration.zero;
  }

  bool get isPaused => _paused;
  bool get active => _startedAt != null && remaining > Duration.zero;

  Duration get remaining {
    if (_startedAt == null) return Duration.zero;
    if (_paused) return _base;
    final left = _base - (_elapsed() - _startedAt!);
    return left.isNegative ? Duration.zero : left;
  }
}
