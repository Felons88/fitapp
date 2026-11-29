import 'dart:math' as math;

enum Joint { shoulder, elbow, wrist, hip, knee, ankle }

class Landmark {
  const Landmark(this.x, this.y, this.visibility);
  final double x, y, visibility;
}

/// Normalized landmarks for one camera frame (ai/01-pose.md). Raw pixels never leave the device.
class PoseFrame {
  const PoseFrame({required this.tMs, required this.landmarks, this.modelVersion = 'unknown'});
  final int tMs;
  final Map<Joint, Landmark> landmarks;
  final String modelVersion;
}

/// Interior angle at [b] formed by a-b-c, in degrees (0..180).
double jointAngle(Landmark a, Landmark b, Landmark c) {
  final v1x = a.x - b.x, v1y = a.y - b.y, v2x = c.x - b.x, v2y = c.y - b.y;
  final dot = v1x * v2x + v1y * v2y;
  final m = math.sqrt(v1x * v1x + v1y * v1y) * math.sqrt(v2x * v2x + v2y * v2y);
  if (m == 0) return double.nan;
  return math.acos((dot / m).clamp(-1.0, 1.0)) * 180 / math.pi;
}

enum ValidationStatus { unsupported, research, validated }

/// Per-exercise tracking profile (ai/12-exercises.md). All thresholds here are PROPOSED defaults;
/// an exercise is only commercially enabled when [status] is [ValidationStatus.validated],
/// which requires labeled-clip evidence (ai/03-reps.md, ai/11-evaluation.md).
class ExerciseProfile {
  const ExerciseProfile({
    required this.id,
    required this.joints,
    required this.topAngle,
    required this.bottomAngle,
    required this.minVisibility,
    required this.minCycleMs,
    required this.maxCycleMs,
    required this.supportedView,
    this.status = ValidationStatus.research,
  });
  final String id;
  final (Joint, Joint, Joint) joints;
  final double topAngle; // extended: angle at or above this arms the rep
  final double bottomAngle; // flexed: angle at or below this completes the bottom
  final double minVisibility;
  final int minCycleMs, maxCycleMs;
  final String supportedView;
  final ValidationStatus status;
}

const bodyweightSquat = ExerciseProfile(
  id: 'bodyweight-squat',
  joints: (Joint.hip, Joint.knee, Joint.ankle),
  topAngle: 160,
  bottomAngle: 105,
  minVisibility: 0.6,
  minCycleMs: 900,
  maxCycleMs: 8000,
  supportedView: 'side',
);

const pushUp = ExerciseProfile(
  id: 'push-up',
  joints: (Joint.shoulder, Joint.elbow, Joint.wrist),
  topAngle: 155,
  bottomAngle: 100,
  minVisibility: 0.6,
  minCycleMs: 800,
  maxCycleMs: 8000,
  supportedView: 'side',
);

/// Server-flag-driven gate: unvalidated exercises never get live camera coaching (manual logging remains).
class CameraCoachGate {
  const CameraCoachGate();
  bool coachingAllowed(ExerciseProfile p) => p.status == ValidationStatus.validated;
  bool countingPreviewAllowed(ExerciseProfile p) => p.status != ValidationStatus.unsupported;
}
