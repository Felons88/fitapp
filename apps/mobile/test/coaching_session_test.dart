import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:repsense_mobile/features/pose/domain/exercise_rules.dart';
import 'package:repsense_mobile/features/pose/domain/pose.dart';
import 'package:repsense_mobile/features/pose/domain/rep_counter.dart';
import 'package:repsense_mobile/features/pose/pipeline/coaching_session.dart';
import 'package:repsense_mobile/features/pose/pipeline/pose_estimator.dart';

// Same synthetic knee-angle fixture pattern as rep_counter_test.dart.

/// Builds a hip-knee-ankle frame whose interior knee angle equals [deg].
PoseFrame frame(int t, double deg, {double vis = 0.95}) {
  final rad = deg * math.pi / 180;
  return PoseFrame(
    tMs: t,
    landmarks: {
      Joint.hip: Landmark(0, -1, vis),
      Joint.knee: Landmark(0, 0, vis),
      Joint.ankle: Landmark(math.sin(rad), -math.cos(rad), vis),
    },
  );
}

/// Synthetic knee-angle trace: cosine between [lo] and [hi] with [period] ms, at ~30 fps.
List<PoseFrame> trace({required int reps, required int periodMs, double lo = 85, double hi = 175, int startMs = 0, double vis = 0.95}) {
  final out = <PoseFrame>[];
  final total = reps * periodMs;
  for (var t = 0; t <= total; t += 33) {
    final phase = t / periodMs * 2 * math.pi;
    final deg = (hi + lo) / 2 + (hi - lo) / 2 * math.cos(phase);
    out.add(frame(startMs + t, deg, vis: vis));
  }
  return out;
}

final squatRule = exerciseRuleRegistry.ruleFor('bodyweight-squat')!;

ExerciseRule ruleWith(List<FeedbackRule> feedback) => ExerciseRule(
      profile: bodyweightSquat,
      version: 1,
      views: squatRule.views,
      feedback: feedback,
    );

CoachingSession sessionOn(FakePoseEstimator est,
        {ExerciseRule? rule, int cueCooldownMs = 4000}) =>
    CoachingSession(
      rule: rule ?? squatRule,
      estimator: est,
      cueCooldownMs: cueCooldownMs,
    );

RepEvent rep({int dur = 2000, double minA = 100, double conf = 0.9}) =>
    RepEvent(seq: 1, tMs: 0, durationMs: dur, minAngle: minA, confidence: conf);

void main() {
  group('PoseEstimator seam', () {
    test('FakePoseEstimator replays its script on listen', () async {
      final est = FakePoseEstimator(script: [frame(0, 170), frame(33, 160)]);
      final got = <PoseFrame>[];
      est.frames().listen(got.add);
      await Future<void>.delayed(Duration.zero);
      expect(got, hasLength(2));
      expect(est.modelVersion, 'fake-pose/1');
      await est.dispose();
    });

    test('FakePoseEstimator emit pushes frames synchronously', () async {
      final est = FakePoseEstimator();
      final got = <PoseFrame>[];
      est.frames().listen(got.add);
      est.emit(frame(0, 170));
      est.emit(frame(33, 160));
      expect(got, hasLength(2)); // sync:true — no flush needed
      await est.dispose();
      expect(() => est.emit(frame(66, 150)), throwsStateError);
    });

    test('NoCameraPoseEstimator emits nothing and reports unavailable', () async {
      const est = NoCameraPoseEstimator();
      expect(est.status, 'unavailable');
      expect(est.modelVersion, 'none');
      expect(await est.frames().isEmpty, isTrue);
      await est.dispose();
    });
  });

  group('CoachingSession', () {
    test('counts scripted squat reps and streams CoachFrames', () async {
      final est = FakePoseEstimator();
      final session = sessionOn(est);
      final got = <CoachFrame>[];
      session.frames.listen(got.add);
      session.start();
      // Initial frame before any pose data: unarmed, zero reps.
      expect(got.single.repCount, 0);
      expect(got.single.tracking, TrackingState.unarmed);

      for (final f in trace(reps: 5, periodMs: 2500)) {
        est.emit(f);
      }
      expect(session.repCount, 5);
      expect(got.last.repCount, 5);
      expect(got.last.exerciseId, 'bodyweight-squat');
      expect(got.last.modelVersion, 'fake-pose/1');
      await session.dispose();
    });

    test('surfaces LOST tracking state after occlusion', () {
      final est = FakePoseEstimator();
      final session = sessionOn(est);
      final got = <CoachFrame>[];
      session.frames.listen(got.add);
      session.start();

      for (final f in trace(reps: 2, periodMs: 2500)) { est.emit(f); }
      expect(session.repCount, 2);
      // Body leaves frame for >600ms (default lostAfterMs).
      for (var t = 6000; t < 7000; t += 33) {
        est.emit(frame(t, 90, vis: 0.2));
      }
      expect(got.last.phase, RepPhase.lost);
      expect(got.last.tracking, TrackingState.lost);
      expect(got.last.repCount, 2); // lost never erases counted reps
      session.dispose();
    });

    test('cues fire from rule.cuesFor on completed reps', () {
      final est = FakePoseEstimator();
      final session = sessionOn(est,
          cueCooldownMs: 0,
          rule: ruleWith([
            FeedbackRule(id: 'always', when: (_) => true, cue: 'Coach cue A'),
          ]));
      final got = <CoachFrame>[];
      session.frames.listen(got.add);
      session.start();
      for (final f in trace(reps: 1, periodMs: 2500)) { est.emit(f); }
      expect(session.repCount, 1);
      expect(got.last.lastCue, 'Coach cue A');
      expect(got.where((f) => f.cueFired), hasLength(1));
      session.dispose();
    });

    test('identical consecutive cues are deduped', () {
      final est = FakePoseEstimator();
      final session = sessionOn(est,
          cueCooldownMs: 0,
          rule: ruleWith([
            FeedbackRule(id: 'same', when: (_) => true, cue: 'Same cue'),
          ]));
      session.frames.listen((_) {});
      session.start();
      for (final f in trace(reps: 4, periodMs: 2500)) { est.emit(f); }
      expect(session.repCount, 4);
      expect(session.issuedCues, ['Same cue']); // fired once, never repeated
      session.dispose();
    });

    test('throttle limits cues to one per cooldown window', () {
      // Four distinct per-rep cues (never identical, so only throttle applies).
      final est = FakePoseEstimator();
      final session = sessionOn(est,
          cueCooldownMs: 4000, // > the 2500ms rep period
          rule: ruleWith([
            for (var i = 1; i <= 4; i++)
              FeedbackRule(
                  id: 'c$i', when: (e) => e.seq == i, cue: 'Cue $i'),
          ]));
      session.frames.listen((_) {});
      session.start();
      for (final f in trace(reps: 4, periodMs: 2500)) { est.emit(f); }
      expect(session.repCount, 4);
      // Reps land ~2500ms apart: rep 2 and rep 4 fall inside the cooldown of
      // the previously issued cue and are suppressed.
      expect(session.issuedCues, ['Cue 1', 'Cue 3']);
      session.dispose();
    });

    test('summary reports reps, mean confidence and provisional consistency', () {
      final est = FakePoseEstimator();
      final session = sessionOn(est);
      session.frames.listen((_) {});
      session.start();
      for (final f in trace(reps: 5, periodMs: 2500)) { est.emit(f); }

      final s = session.summary();
      expect(s.exerciseId, 'bodyweight-squat');
      expect(s.reps, 5);
      expect(s.meanConfidence, closeTo(0.95, 0.01));
      expect(s.consistency.provisional, isTrue);
      expect(s.consistency.score, isNotNull);
      expect(s.consistency.score!, greaterThanOrEqualTo(90)); // steady trace
      session.dispose();
    });

    test('a session on NoCameraPoseEstimator only ever emits unarmed state', () {
      final session = CoachingSession(
          rule: squatRule, estimator: const NoCameraPoseEstimator());
      final got = <CoachFrame>[];
      session.frames.listen(got.add);
      session.start();
      expect(got.single.tracking, TrackingState.unarmed);
      expect(session.summary().reps, 0);
      session.dispose();
    });
  });

  group('analyzeConsistency (provisional port of packages/domain)', () {
    test('steady reps score 100; erratic reps flag tempo and depth', () {
      final steady = analyzeConsistency([for (var i = 0; i < 5; i++) rep()]);
      expect(steady.score, 100);
      expect(steady.reps, 5);
      expect(steady.meanConfidence, 0.9);

      final erratic = analyzeConsistency([
        rep(dur: 1000, minA: 90),
        rep(dur: 3000, minA: 130),
        rep(dur: 800, minA: 85),
        rep(dur: 4000, minA: 140),
      ]);
      expect(erratic.score!, lessThan(60));
      expect(erratic.flags, contains('tempo varies a lot between reps'));
      expect(erratic.flags, contains('depth varies between reps'));
    });

    test('low-confidence reps are excluded; abstains under 3 usable', () {
      final r = analyzeConsistency([
        rep(dur: 1000, minA: 90, conf: 0.3),
        rep(dur: 1000, minA: 90, conf: 0.8),
      ]);
      expect(r.score, isNull);
      expect(r.flags.join(), contains('excluded'));
      expect(r.flags.join(), contains('too few confident reps'));
      expect(r.provisional, isTrue);
      expect(r.reps, 1); // usable count, matching the TS report shape
    });

    test('cv returns null under 3 usable reps or zero mean', () {
      final two = analyzeConsistency([rep(), rep()]);
      expect(two.tempoCv, isNull);
      expect(two.romCv, isNull);
      final flat = analyzeConsistency([
        rep(dur: 0, minA: 0),
        rep(dur: 0, minA: 0),
        rep(dur: 0, minA: 0),
      ]);
      expect(flat.tempoCv, isNull); // zero mean, like the TS cv()
    });
  });
}
