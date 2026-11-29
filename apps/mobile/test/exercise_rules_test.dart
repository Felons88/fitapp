import 'package:flutter_test/flutter_test.dart';
import 'package:repsense_mobile/features/pose/domain/exercise_rules.dart';
import 'package:repsense_mobile/features/pose/domain/pose.dart';
import 'package:repsense_mobile/features/pose/domain/rep_counter.dart';

void main() {
  group('ExerciseRuleRegistry (F06)', () {
    test('catalog registered, versioned, all provisional research status', () {
      expect(exerciseRuleRegistry.registeredIds, containsAll(['bodyweight-squat', 'push-up']));
      for (final id in exerciseRuleRegistry.registeredIds) {
        final r = exerciseRuleRegistry.ruleFor(id)!;
        expect(r.version, greaterThanOrEqualTo(1));
        expect(r.profile.status, ValidationStatus.research); // provisional until clip-validated
        expect(r.views, isNotEmpty);
      }
    });
    test('unknown exercise returns null rule (manual logging path)', () {
      expect(exerciseRuleRegistry.ruleFor('muscle-up'), isNull);
    });
    test('shallow squat fires a cue; deep rep does not', () {
      final rule = exerciseRuleRegistry.ruleFor('bodyweight-squat')!;
      final shallow = RepEvent(seq: 1, tMs: 2000, durationMs: 2000, minAngle: 130, confidence: 0.9);
      final deep = RepEvent(seq: 2, tMs: 4000, durationMs: 2000, minAngle: 95, confidence: 0.9);
      expect(rule.cuesFor(shallow), isNotEmpty);
      expect(rule.cuesFor(deep), isEmpty);
    });
    test('low-confidence rep suppresses all feedback', () {
      final rule = exerciseRuleRegistry.ruleFor('bodyweight-squat')!;
      final noisy = RepEvent(seq: 1, tMs: 2000, durationMs: 900, minAngle: 130, confidence: 0.4);
      expect(rule.cuesFor(noisy), isEmpty);
    });
    test('supportsView honors the declared camera views', () {
      final rule = exerciseRuleRegistry.ruleFor('push-up')!;
      expect(rule.supportsView('side'), isTrue);
      expect(rule.supportsView('front'), isFalse);
    });
  });
}
