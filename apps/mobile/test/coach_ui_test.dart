import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:repsense_mobile/design/theme.dart';
import 'package:repsense_mobile/features/pose/domain/exercise_rules.dart';
import 'package:repsense_mobile/features/pose/domain/pose.dart';
import 'package:repsense_mobile/features/pose/domain/rep_counter.dart';
import 'package:repsense_mobile/features/pose/pipeline/coaching_session.dart';
import 'package:repsense_mobile/features/pose/pipeline/pose_estimator.dart';
import 'package:repsense_mobile/features/pose/presentation/coach_overlay.dart';
import 'package:repsense_mobile/features/pose/presentation/coach_screen.dart';

// Same synthetic knee-angle fixture pattern as rep_counter_test.dart.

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

CoachFrame coachFrame({
  int reps = 0,
  RepPhase phase = RepPhase.unarmed,
  String? cue,
}) =>
    CoachFrame(
      exerciseId: 'bodyweight-squat',
      repCount: reps,
      phase: phase,
      lastCue: cue,
      modelVersion: 'test-model/1',
    );

Widget overlayApp(Widget child) => MaterialApp(
      theme: buildTheme(),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

void main() {
  group('CoachOverlay', () {
    testWidgets('unarmed shows position hint and calibration card', (tester) async {
      await tester.pumpWidget(overlayApp(
          CoachOverlay(frame: coachFrame(), rule: squatRule)));
      expect(find.text('0'), findsOneWidget);
      expect(find.text('Reps'), findsOneWidget);
      expect(find.text('Position yourself in frame'), findsOneWidget);
      // Calibration card: view guidance + required-landmark checklist.
      expect(find.text('Camera setup'), findsOneWidget);
      expect(
          find.text(
              'side view — Stand sideways to the camera, full body in frame'),
          findsOneWidget);
      expect(find.text('Required landmarks'), findsOneWidget);
      expect(find.text('Hip'), findsOneWidget);
      expect(find.text('Knee'), findsOneWidget);
      expect(find.text('Ankle'), findsOneWidget);
    });

    testWidgets('tracking shows phase detail and the last cue banner',
        (tester) async {
      await tester.pumpWidget(overlayApp(CoachOverlay(
          frame: coachFrame(
              reps: 3, phase: RepPhase.descending, cue: 'Control the descent'),
          rule: squatRule)));
      expect(find.text('3'), findsOneWidget);
      expect(find.text('Tracking'), findsOneWidget);
      expect(find.text('lowering'), findsOneWidget);
      expect(find.text('Control the descent'), findsOneWidget);
      expect(find.text('Coach cue — provisional'), findsOneWidget);
      // Armed: calibration card no longer shown.
      expect(find.text('Camera setup'), findsNothing);
    });

    testWidgets('lost shows the step-back state', (tester) async {
      await tester.pumpWidget(overlayApp(CoachOverlay(
          frame: coachFrame(reps: 2, phase: RepPhase.lost), rule: squatRule)));
      expect(find.text('Tracking lost — step back into frame'), findsOneWidget);
      expect(find.text('2'), findsOneWidget); // count preserved, not erased
    });
  });

  group('CoachScreen', () {
    testWidgets('null estimator renders the honest not-connected state',
        (tester) async {
      await tester.pumpWidget(
          MaterialApp(theme: buildTheme(), home: const CoachScreen()));
      expect(find.text('Camera coach not connected'), findsOneWidget);
      expect(find.text('Start session'), findsNothing);
    });

    testWidgets('NoCameraPoseEstimator renders camera-unavailable',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
          theme: buildTheme(),
          home: const CoachScreen(estimator: NoCameraPoseEstimator())));
      expect(find.text('Camera unavailable'), findsOneWidget);
      expect(find.text('Start session'), findsNothing);
    });

    testWidgets('picker lists registry exercises with research badges',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
          theme: buildTheme(), home: CoachScreen(estimator: FakePoseEstimator())));
      expect(find.text('Bodyweight squat'), findsOneWidget);
      expect(find.text('Push up'), findsOneWidget);
      // Every entry is provisional — nothing is clip-validated.
      expect(find.text('research — provisional thresholds'), findsNWidgets(2));
      // Honest permission placeholder, not a fake grant.
      expect(find.text('Camera permission'), findsOneWidget);
      expect(
          find.textContaining(
              'The system permission prompt appears when the on-device pose plugin is connected'),
          findsOneWidget);
      // Pre-start calibration preview for the default selection.
      expect(find.text('Camera setup'), findsOneWidget);
    });

    testWidgets('start drives scripted frames; stop shows provisional summary',
        (tester) async {
      final est = FakePoseEstimator(script: trace(reps: 3, periodMs: 2500));
      await tester.pumpWidget(
          MaterialApp(theme: buildTheme(), home: CoachScreen(estimator: est)));

      await tester.tap(find.text('Start session'));
      await tester.pumpAndSettle();

      expect(find.text('3'), findsOneWidget); // rep count from the script
      expect(find.text('Tracking'), findsOneWidget);

      await tester.scrollUntilVisible(find.text('End session'), 200);
      await tester.pumpAndSettle();
      await tester.tap(find.text('End session'));
      // _stop awaits subscription cancel + session dispose — a few pumps let
      // those microtasks drain before the rebuild.
      await tester.pump();
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('Start session'), findsOneWidget); // session ended
      await tester.scrollUntilVisible(find.text('Session summary'), 200);
      expect(find.text('Session summary'), findsOneWidget);
      expect(find.text('3 reps counted'), findsOneWidget);
      expect(find.textContaining('provisional'), findsWidgets);
      // NB: no est.dispose() here — awaiting the controller close inside the
      // fake-async test body would deadlock against the still-detaching
      // session subscription.
    });
  });
}
