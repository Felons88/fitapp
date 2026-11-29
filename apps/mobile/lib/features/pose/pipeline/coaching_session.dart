/// F01/F03/F04 — the live-coaching orchestrator.
///
/// [CoachingSession] wires an [ExerciseRule] + [PoseEstimator] + [RepCounter]
/// together and exposes exactly one thing upward: a broadcast stream of
/// [CoachFrame] value objects — rep counts, tracking state, throttled cues and
/// rep stats. Raw landmarks NEVER appear on [CoachFrame] or [SessionSummary];
/// the privacy boundary is structured events only (ai/01-pose.md, F04).
///
/// Cue policy (ai/04-form.md): at most one cue per [cueCooldownMs] of *frame
/// time* (deterministic, not wall-clock), and identical consecutive cues are
/// deduped. Uncertainty suppresses feedback — `rule.cuesFor` already gates on
/// rep confidence, and this layer never invents its own cues.
library;

import 'dart:async';
import 'dart:math' as math;

import '../domain/exercise_rules.dart';
import '../domain/pose.dart';
import '../domain/rep_counter.dart';
import 'pose_estimator.dart';

/// Coarse tracking state surfaced to the overlay.
enum TrackingState { unarmed, tracking, lost }

/// Everything the overlay may know about one instant of the session.
/// Immutable; deliberately carries no landmark data.
class CoachFrame {
  const CoachFrame({
    required this.exerciseId,
    required this.repCount,
    required this.phase,
    this.lastCue,
    this.cueFired = false,
    this.lastRepDurationMs,
    this.lastRepConfidence,
    this.modelVersion = 'unknown',
  });

  final String exerciseId;
  final int repCount;
  final RepPhase phase;

  /// The most recent cue that survived dedupe + throttle; null when none has
  /// fired yet or when tracking confidence suppressed feedback.
  final String? lastCue;

  /// True only on the frame where a new cue was issued (vs the persistent
  /// [lastCue] banner). Lets the overlay/tests distinguish fresh speech.
  final bool cueFired;

  /// Duration/confidence of the latest counted rep (null before rep 1).
  final int? lastRepDurationMs;
  final double? lastRepConfidence;
  final String modelVersion;

  TrackingState get tracking => switch (phase) {
        RepPhase.unarmed => TrackingState.unarmed,
        RepPhase.lost => TrackingState.lost,
        _ => TrackingState.tracking,
      };
}

/// PROVISIONAL port of `packages/domain/src/consistencyAnalysis.ts`
/// (F07). Same formula, same thresholds, same flag strings — kept in sync by
/// hand until the Dart/TS domain layers share codegen. NOT validated:
/// thresholds are placeholders pending labeled-clip evaluation
/// (ai/11-evaluation.md).
class ConsistencyReport {
  const ConsistencyReport({
    required this.reps,
    required this.tempoCv,
    required this.romCv,
    required this.meanConfidence,
    required this.score,
    required this.flags,
  });

  /// Usable reps (confidence >= 0.5) — matches the TS `reps` field.
  final int reps;

  /// Coefficient of variation of rep duration / bottom angle; null under 3
  /// usable reps or zero mean, as in the TS `cv()`.
  final double? tempoCv;
  final double? romCv;
  final double meanConfidence;

  /// 0..100, null when too little data to judge.
  final int? score;
  final List<String> flags;

  /// Always true: scoring is provisional pending clip validation.
  final bool provisional = true;
}

double? _cv(List<double> xs) {
  if (xs.length < 3) return null;
  final mean = xs.fold<double>(0, (a, b) => a + b) / xs.length;
  if (mean == 0) return null;
  final sd =
      math.sqrt(xs.fold<double>(0, (a, b) => a + (b - mean) * (b - mean)) / xs.length);
  return sd / mean;
}

/// PROVISIONAL Dart port of `analyzeConsistency` from
/// `packages/domain/src/consistencyAnalysis.ts`. See [ConsistencyReport].
ConsistencyReport analyzeConsistency(List<RepEvent> reps) {
  final usable = reps.where((r) => r.confidence >= 0.5).toList();
  final flags = <String>[];
  final tempoCv = _cv([for (final r in usable) r.durationMs.toDouble()]);
  final romCv = _cv([for (final r in usable) r.minAngle]);
  final meanConf = usable.isEmpty
      ? 0.0
      : usable.fold<double>(0, (a, r) => a + r.confidence) / usable.length;
  final excluded = reps.length - usable.length;
  if (excluded > 0) {
    flags.add('$excluded rep(s) excluded — low tracking confidence');
  }

  int? score;
  if (usable.length < 3) {
    flags.add('too few confident reps to judge consistency');
  } else {
    final t = tempoCv ?? 0, r = romCv ?? 0;
    score = math.max(0, math.min(100, (100 - t * 150 - r * 120).round()));
    if (t > 0.25) flags.add('tempo varies a lot between reps');
    if (r > 0.2) flags.add('depth varies between reps');
  }
  return ConsistencyReport(
    reps: usable.length,
    tempoCv: tempoCv,
    romCv: romCv,
    meanConfidence: (meanConf * 100).round() / 100,
    score: score,
    flags: flags,
  );
}

/// End-of-session rollup. Structured stats only — no landmark data.
class SessionSummary {
  const SessionSummary({
    required this.exerciseId,
    required this.reps,
    required this.meanConfidence,
    required this.consistency,
    required this.modelVersion,
  });

  final String exerciseId;
  final int reps;
  final double meanConfidence;
  final ConsistencyReport consistency;
  final String modelVersion;
}

/// One coaching session: estimator frames in, [CoachFrame]s out.
///
/// Lifecycle: construct → [start] → consume [frames] → [stop] (keeps the
/// summary readable) → [dispose]. The caller owns the [PoseEstimator]
/// lifecycle — [dispose] detaches but does NOT dispose the estimator.
class CoachingSession {
  CoachingSession({
    required this.rule,
    required this.estimator,
    RepCounter? counter,
    this.cueCooldownMs = 4000,
  }) : counter = counter ?? RepCounter(rule.profile);

  final ExerciseRule rule;
  final PoseEstimator estimator;
  final RepCounter counter;

  /// Minimum frame-time gap between cues (ai/04-form.md "throttle repeated
  /// feedback").
  final int cueCooldownMs;

  final StreamController<CoachFrame> _out =
      StreamController<CoachFrame>.broadcast(sync: true);
  StreamSubscription<PoseFrame>? _sub;
  String? _lastCue;
  int? _lastCueAtMs;
  bool _disposed = false;

  /// Broadcast stream of structured coach state — safe to listen to before or
  /// after [start]. Emits one frame per estimator frame plus one on [start].
  Stream<CoachFrame> get frames => _out.stream;

  bool get running => _sub != null;
  int get repCount => counter.count;
  List<RepEvent> get repEvents => counter.events;

  /// Cues actually issued so far, in order (after dedupe + throttle).
  final List<String> issuedCues = [];

  CoachFrame _snapshot({bool cueFired = false}) => CoachFrame(
        exerciseId: rule.profile.id,
        repCount: counter.count,
        phase: counter.phase,
        lastCue: _lastCue,
        cueFired: cueFired,
        lastRepDurationMs:
            counter.events.isEmpty ? null : counter.events.last.durationMs,
        lastRepConfidence:
            counter.events.isEmpty ? null : counter.events.last.confidence,
        modelVersion: estimator.modelVersion,
      );

  /// Subscribes to the estimator and emits an initial frame.
  void start() {
    if (_disposed || running) return;
    _sub = estimator.frames().listen(
      _onPoseFrame,
      onError: _out.addError, // surface sensor/plugin failures, don't fake state
    );
    _emit();
  }

  void _onPoseFrame(PoseFrame f) {
    final ev = counter.update(f);
    final fired = ev != null && _maybeCue(ev);
    _emit(cueFired: fired);
  }

  /// At most one cue per [cueCooldownMs] of frame time; identical consecutive
  /// cues are suppressed entirely. Returns true when a cue was issued.
  bool _maybeCue(RepEvent ev) {
    final candidates = rule.cuesFor(ev);
    if (candidates.isEmpty) return false;
    final candidate = candidates.first;
    if (candidate == _lastCue) return false; // dedupe identical consecutive cues
    final last = _lastCueAtMs;
    if (last != null && ev.tMs - last < cueCooldownMs) return false; // throttle
    _lastCue = candidate;
    _lastCueAtMs = ev.tMs;
    issuedCues.add(candidate);
    return true;
  }

  void _emit({bool cueFired = false}) {
    if (!_out.isClosed) _out.add(_snapshot(cueFired: cueFired));
  }

  /// Detaches from the estimator. The session's summary stays readable.
  Future<void> stop() async {
    final sub = _sub;
    _sub = null;
    await sub?.cancel();
  }

  /// End-of-session stats; cheap to call any time.
  SessionSummary summary() {
    final events = counter.events;
    final meanConf = events.isEmpty
        ? 0.0
        : events.fold<double>(0, (a, e) => a + e.confidence) / events.length;
    return SessionSummary(
      exerciseId: rule.profile.id,
      reps: events.length,
      meanConfidence: (meanConf * 100).round() / 100,
      consistency: analyzeConsistency(events),
      modelVersion: estimator.modelVersion,
    );
  }

  /// Cancels the estimator subscription and closes the coach stream. The
  /// broadcast stream's `done` is delivered on a later event-loop turn, so
  /// [dispose] deliberately does not await it — callers must not block on
  /// stream teardown (it can deadlock against pending subscription work in
  /// Flutter's fake-async test loop).
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await stop();
    unawaited(_out.close());
  }
}
