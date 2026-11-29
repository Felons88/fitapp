import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:repsense_mobile/features/pose/domain/pose.dart';
import 'package:repsense_mobile/features/pose/domain/rep_counter.dart';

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

int run(RepCounter c, Iterable<PoseFrame> frames) {
  for (final f in frames) { c.update(f); }
  return c.count;
}

void main() {
  test('angle helper: right angle and straight line', () {
    expect(jointAngle(const Landmark(0, 1, 1), const Landmark(0, 0, 1), const Landmark(1, 0, 1)), closeTo(90, 1e-9));
    expect(jointAngle(const Landmark(0, 1, 1), const Landmark(0, 0, 1), const Landmark(0, -1, 1)), closeTo(180, 1e-9));
  });

  test('counts each full cycle exactly once', () {
    final c = RepCounter(bodyweightSquat);
    expect(run(c, trace(reps: 10, periodMs: 2500)), 10);
    expect(c.events.map((e) => e.seq), List.generate(10, (i) => i + 1));
    expect(c.events.every((e) => e.provenance == 'camera' && e.confidence > 0.9 && e.minAngle < 100), isTrue);
  });

  test('does not count partial reps that never reach the bottom', () {
    final c = RepCounter(bodyweightSquat);
    expect(run(c, trace(reps: 5, periodMs: 2000, lo: 130, hi: 175)), 0);
  });

  test('ignores jitter around the top threshold', () {
    final c = RepCounter(bodyweightSquat);
    final jitter = [for (var i = 0; i < 100; i++) frame(i * 33, 163 + (i.isEven ? 4 : -4))];
    expect(run(c, jitter), 0);
  });

  test('rejects impossibly fast cycles (bounce) and over-long cycles', () {
    expect(run(RepCounter(bodyweightSquat), trace(reps: 6, periodMs: 500)), 0);
    final slow = RepCounter(bodyweightSquat, lostAfterMs: 100000);
    expect(run(slow, trace(reps: 1, periodMs: 20000)), 0);
  });

  test('low-visibility frames never create or erase reps; tracking goes LOST and must re-arm', () {
    final c = RepCounter(bodyweightSquat);
    run(c, trace(reps: 3, periodMs: 2500));
    expect(c.count, 3);
    // occlusion: body leaves frame for 2s while the athlete keeps moving
    for (var t = 8000; t < 10000; t += 33) { c.update(frame(t, 90, vis: 0.2)); }
    expect(c.phase, RepPhase.lost);
    expect(c.count, 3);
    // visible again mid-squat: no rep until it re-arms at the top
    for (final f in trace(reps: 1, periodMs: 2500, startMs: 10000).skip(20)) { c.update(f); }
    expect(c.count, 3);
    expect(run(c, trace(reps: 2, periodMs: 2500, startMs: 13000)), 5);
  });

  test('missing landmarks are treated as zero confidence', () {
    final c = RepCounter(bodyweightSquat);
    c.update(frame(0, 170));
    c.update(const PoseFrame(tMs: 40, landmarks: {Joint.hip: Landmark(0, -1, 1)}));
    expect(c.count, 0);
  });

  test('user edits override the count and are recorded with provenance', () {
    final c = RepCounter(bodyweightSquat);
    run(c, trace(reps: 4, periodMs: 2500));
    c.adjust(2, tMs: 99999);
    expect(c.count, 6);
    expect(c.events.where((e) => e.provenance == 'user_edit'), hasLength(2));
    c.adjust(-10, tMs: 99999);
    expect(c.count, 0);
  });

  test('a push-up profile is independent of squat thresholds', () {
    final c = RepCounter(pushUp);
    expect(c.profile.id, 'push-up');
    expect(run(c, trace(reps: 0, periodMs: 1000)), 0);
  });

  group('commercial validation gate', () {
    const gate = CameraCoachGate();
    test('research-status exercises can preview counts but never enable live coaching', () {
      expect(bodyweightSquat.status, ValidationStatus.research);
      expect(gate.coachingAllowed(bodyweightSquat), isFalse);
      expect(gate.countingPreviewAllowed(bodyweightSquat), isTrue);
    });
    test('only validated profiles are coachable; unsupported are not even previewed', () {
      const validated = ExerciseProfile(id: 'x', joints: (Joint.hip, Joint.knee, Joint.ankle), topAngle: 160, bottomAngle: 100, minVisibility: .6, minCycleMs: 900, maxCycleMs: 8000, supportedView: 'side', status: ValidationStatus.validated);
      const unsupported = ExerciseProfile(id: 'y', joints: (Joint.hip, Joint.knee, Joint.ankle), topAngle: 160, bottomAngle: 100, minVisibility: .6, minCycleMs: 900, maxCycleMs: 8000, supportedView: 'side', status: ValidationStatus.unsupported);
      expect(gate.coachingAllowed(validated), isTrue);
      expect(gate.coachingAllowed(unsupported), isFalse);
      expect(gate.countingPreviewAllowed(unsupported), isFalse);
    });
  });
}
