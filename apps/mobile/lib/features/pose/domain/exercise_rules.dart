import 'pose.dart';
import 'rep_counter.dart';

/// Camera setup guidance for one supported view (ai/12-exercises.md).
class ViewGuidance {
  const ViewGuidance({required this.view, required this.hint, required this.requiredLandmarks});
  final String view;
  final String hint;
  final List<Joint> requiredLandmarks;
}

/// A deterministic technique-feedback rule evaluated on a completed rep.
/// Text is a cue, not a diagnosis; rules fire only when rep confidence is high.
class FeedbackRule {
  const FeedbackRule({required this.id, required this.when, required this.cue, this.minConfidence = 0.7});
  final String id;
  final bool Function(RepEvent e) when;
  final String cue;
  final double minConfidence;
}

/// Versioned per-exercise rule set. Thresholds are PROVISIONAL until evaluated
/// against labeled recordings (ai/11-evaluation.md); [version] bumps on any change.
class ExerciseRule {
  const ExerciseRule({
    required this.profile,
    required this.version,
    required this.views,
    this.feedback = const [],
  });
  final ExerciseProfile profile;
  final int version;
  final List<ViewGuidance> views;
  final List<FeedbackRule> feedback;

  bool supportsView(String v) => views.any((x) => x.view == v);

  /// Cues triggered by this rep; empty when confidence is insufficient to speak.
  List<String> cuesFor(RepEvent e) => [
        for (final r in feedback)
          if (e.confidence >= r.minConfidence && r.when(e)) r.cue,
      ];
}

/// Registry: UI and coaching code look rules up here, never embed per-exercise logic.
class ExerciseRuleRegistry {
  ExerciseRuleRegistry(Map<String, ExerciseRule> rules) : _rules = Map.unmodifiable(rules);
  final Map<String, ExerciseRule> _rules;

  ExerciseRule? ruleFor(String exerciseId) => _rules[exerciseId];
  Iterable<String> get registeredIds => _rules.keys;
}

/// Provisional catalog — every entry stays `research` until clip-validated.
final exerciseRuleRegistry = ExerciseRuleRegistry({
  bodyweightSquat.id: ExerciseRule(
    profile: bodyweightSquat,
    version: 1,
    views: const [
      ViewGuidance(
        view: 'side',
        hint: 'Stand sideways to the camera, full body in frame',
        requiredLandmarks: [Joint.hip, Joint.knee, Joint.ankle],
      ),
    ],
    feedback: [
      FeedbackRule(
        id: 'squat-shallow',
        when: (e) => e.minAngle > 120,
        cue: 'Rep depth looked shallow — check you are reaching your target depth',
      ),
      FeedbackRule(
        id: 'squat-fast',
        when: (e) => e.durationMs < 1200,
        cue: 'That rep was quick — a slower, controlled rep tracks more reliably',
      ),
    ],
  ),
  pushUp.id: ExerciseRule(
    profile: pushUp,
    version: 1,
    views: const [
      ViewGuidance(
        view: 'side',
        hint: 'Place the camera to your side at hip height',
        requiredLandmarks: [Joint.shoulder, Joint.elbow, Joint.wrist],
      ),
    ],
    feedback: [
      FeedbackRule(
        id: 'pushup-shallow',
        when: (e) => e.minAngle > 115,
        cue: 'Elbow bend looked partial — lower further if that matches your plan',
      ),
    ],
  ),
});
