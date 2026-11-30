import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:repsense_mobile/app/app.dart';
import 'package:repsense_mobile/design/tokens.dart';
import 'package:repsense_mobile/features/train/domain/rest_timer.dart';
import 'package:repsense_mobile/features/train/domain/workout_draft.dart';
import 'package:repsense_mobile/features/recovery/recovery_screen.dart';

ExerciseDraft draft() => ExerciseDraft(name: 'Bench', unit: WeightUnit.kg, sets: const [SetEntry(index: 1, weight: 60, reps: 5), SetEntry(index: 2, weight: 60, reps: 5)]);

void main() {
  group('design tokens', () {
    test('text and lime meet WCAG AA against surfaces', () {
      expect(contrastRatio(Rs.text, Rs.bg), greaterThanOrEqualTo(4.5));
      expect(contrastRatio(Rs.textSecondary, Rs.bg), greaterThanOrEqualTo(4.5));
      expect(contrastRatio(Rs.textSecondary, Rs.surface), greaterThanOrEqualTo(4.5));
      expect(contrastRatio(Rs.lime, Rs.bg), greaterThanOrEqualTo(4.5));
      expect(contrastRatio(Rs.onLime, Rs.lime), greaterThanOrEqualTo(4.5));
    });
  });

  group('workout draft', () {
    test('confirming sets drives progress and volume; undo restores', () {
      var d = draft().toggleConfirm(0);
      expect(d.progress, 0.5);
      expect(d.volume, 300);
      d = d.adjustWeight(0, 2.5);
      expect(d.sets[0].weight, 62.5);
      d = d.undo().undo();
      expect(d.confirmedCount, 0);
      expect(d.canUndo, isFalse);
    });
    test('values are clamped', () {
      final d = draft().adjustReps(0, -99).adjustWeight(0, -999);
      expect(d.sets[0].reps, 0);
      expect(d.sets[0].weight, 0);
    });
    test('unit switching converts with 0.5 rounding and round-trips closely', () {
      final lb = draft().switchUnit(WeightUnit.lb);
      expect(lb.sets[0].weight, 132.5);
      expect((lb.switchUnit(WeightUnit.kg).sets[0].weight - 60).abs(), lessThanOrEqualTo(0.5));
    });
  });

  group('rest timer', () {
    test('counts down, pauses, resumes and skips on an injected clock', () {
      var now = Duration.zero;
      final t = RestTimer(const Duration(seconds: 60), () => now)..start();
      now = const Duration(seconds: 20);
      expect(t.remaining, const Duration(seconds: 40));
      t.pause();
      now = const Duration(seconds: 50);
      expect(t.remaining, const Duration(seconds: 40));
      t.resume();
      now = const Duration(seconds: 70);
      expect(t.remaining, const Duration(seconds: 20));
      now = const Duration(seconds: 500);
      expect(t.active, isFalse);
      t.start();
      t.skip();
      expect(t.active, isFalse);
    });
  });

  group('app shell', () {
    testWidgets('canonical five-tab navigation and Home empty state', (tester) async {
      await tester.pumpWidget(const RepSenseApp());
      await tester.pumpAndSettle();
      for (final l in ['Home', 'Train', 'Explore', 'Progress', 'Profile']) {
        expect(find.text(l), findsWidgets);
      }
      expect(find.text('Choose your workout'), findsOneWidget);
      expect(find.textContaining('87%'), findsNothing); // no fabricated readiness
    });

    testWidgets('start workout opens tracker; confirming a set updates progress and starts rest', (tester) async {
      await tester.pumpWidget(const RepSenseApp());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start Workout'));
      await tester.pumpAndSettle();
      expect(find.text('Upper Body Strength'), findsOneWidget);
      expect(find.text('0%'), findsOneWidget);
      await tester.tap(find.byTooltip('Confirm set 1'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('25%'), findsOneWidget);
      expect(find.textContaining('1:2'), findsOneWidget); // rest countdown running
      await tester.tap(find.byTooltip('Increase Set 3 reps'));
      await tester.pump();
      expect(find.text('11'), findsOneWidget);
      await tester.ensureVisible(find.byTooltip('Skip rest'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Skip rest'));
      await tester.pumpAndSettle();
      expect(find.text('--:--'), findsOneWidget);
    });

    testWidgets('Home toolkit opens recovery without inventing a readiness score', (tester) async {
      await tester.pumpWidget(const RepSenseApp());
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Recovery'), 250);
      await tester.drag(find.byType(ListView).first, const Offset(0, -180));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Recovery'));
      await tester.pumpAndSettle();
      expect(find.textContaining('87%'), findsNothing);
      expect(find.byType(RecoveryScreen), findsOneWidget);
    });

    testWidgets('interactive controls meet 48dp touch targets', (tester) async {
      await tester.pumpWidget(const RepSenseApp());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start Workout'));
      await tester.pumpAndSettle();
      final size = tester.getSize(find.byTooltip('Confirm set 1'));
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    });
  });
}
