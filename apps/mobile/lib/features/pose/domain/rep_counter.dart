import 'pose.dart';

enum RepPhase { unarmed, top, descending, bottom, ascending, lost }

class RepEvent {
  const RepEvent({required this.seq, required this.tMs, required this.durationMs, required this.minAngle, required this.confidence, this.provenance = 'camera'});
  final int seq, tMs, durationMs;
  final double minAngle, confidence;
  final String provenance;
}

/// Rep counting state machine (ai/03-reps.md): one rep per full top -> bottom -> top cycle, with
/// hysteresis, confidence gating, duration bounds and explicit LOST recovery.
class RepCounter {
  RepCounter(this.profile, {this.lostAfterMs = 600, this.smoothing = 0.5});
  final ExerciseProfile profile;
  final int lostAfterMs;
  final double smoothing;

  RepPhase phase = RepPhase.unarmed;
  final List<RepEvent> events = [];
  int _seq = 0;
  double? _ema;
  int? _cycleStart, _lastValidMs;
  double _minAngle = 180, _visSum = 0;
  int _visN = 0;

  int get count => events.length;
  bool get tracking => phase != RepPhase.lost && phase != RepPhase.unarmed;

  void _resetCycle() {
    _cycleStart = null;
    _minAngle = 180;
    _visSum = 0;
    _visN = 0;
  }

  /// Returns a [RepEvent] if this frame completed a rep.
  RepEvent? update(PoseFrame f) {
    final (ja, jb, jc) = profile.joints;
    final a = f.landmarks[ja], b = f.landmarks[jb], c = f.landmarks[jc];
    final vis = (a == null || b == null || c == null) ? 0.0 : [a.visibility, b.visibility, c.visibility].reduce((x, y) => x < y ? x : y);

    if (vis < profile.minVisibility) {
      final last = _lastValidMs;
      if (last != null && f.tMs - last > lostAfterMs && phase != RepPhase.lost) {
        phase = RepPhase.lost;
        _resetCycle();
        _ema = null;
      }
      return null; // never infer motion from low-confidence landmarks
    }
    final raw = jointAngle(a!, b!, c!);
    if (raw.isNaN) return null;
    _ema = _ema == null ? raw : smoothing * raw + (1 - smoothing) * _ema!;
    final angle = _ema!;
    _lastValidMs = f.tMs;
    _visSum += vis;
    _visN++;

    switch (phase) {
      case RepPhase.unarmed:
      case RepPhase.lost:
        if (angle >= profile.topAngle) { phase = RepPhase.top; _resetCycle(); } // must re-arm at the top
      case RepPhase.top:
        if (angle < profile.topAngle - 5) { phase = RepPhase.descending; _cycleStart = f.tMs; _minAngle = angle; _visSum = vis; _visN = 1; }
      case RepPhase.descending:
        if (angle < _minAngle) _minAngle = angle;
        if (angle <= profile.bottomAngle) { phase = RepPhase.bottom; }
        else if (angle >= profile.topAngle) { phase = RepPhase.top; _resetCycle(); } // partial rep: not counted
      case RepPhase.bottom:
        if (angle < _minAngle) _minAngle = angle;
        if (angle > profile.bottomAngle + 8) phase = RepPhase.ascending;
      case RepPhase.ascending:
        if (angle < profile.bottomAngle) { phase = RepPhase.bottom; } else if (angle >= profile.topAngle) {
          final start = _cycleStart ?? f.tMs;
          final dur = f.tMs - start;
          final ok = dur >= profile.minCycleMs && dur <= profile.maxCycleMs;
          final ev = ok ? RepEvent(seq: ++_seq, tMs: f.tMs, durationMs: dur, minAngle: _minAngle, confidence: _visSum / _visN) : null;
          phase = RepPhase.top;
          _resetCycle();
          if (ev != null) { events.add(ev); return ev; }
        }
    }
    return null;
  }

  /// User correction always overrides, recorded with provenance (ai/03-reps.md).
  void adjust(int delta, {required int tMs}) {
    if (delta > 0) {
      for (var i = 0; i < delta; i++) { events.add(RepEvent(seq: ++_seq, tMs: tMs, durationMs: 0, minAngle: 0, confidence: 1, provenance: 'user_edit')); }
    } else {
      for (var i = 0; i < -delta && events.isNotEmpty; i++) { events.removeLast(); }
    }
  }
}
