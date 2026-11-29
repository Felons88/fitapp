/// F37/F38 — muscle recovery map + daily readiness check-in: typed access
/// for `GET /v1/recovery/map`, `POST /v1/recovery/checkins` and
/// `GET /v1/recovery/checkins/:date`
/// (apps/api/src/routes-insights.ts + routes-health.ts).
///
/// The recovery map is a server heuristic — estimated from the last 7 days
/// of set volume/recency plus the latest reported soreness. Its
/// `disclaimer` ('Estimated from training history and check-ins — not a
/// measurement of recovery.') is rendered verbatim; the client never
/// recomputes or upgrades an estimate into a measurement.
///
/// Check-ins compute readiness server-side; the response's `explanation`
/// and `missing` signals are rendered verbatim, and `stop_guidance` (a
/// reported pain flag) is surfaced as a warning, never hidden.
/// `GET /v1/recovery/checkins/:date` 404s when no check-in exists for the
/// day — [fetchCheckIn] maps that to `null` ("not checked in yet"), which
/// is an honest state rather than an error.
///
/// F40: `GET /v1/recovery/workout` returns deterministic exercise picks
/// (primary muscles on fatigued muscles excluded) plus the F37 disclaimer.
/// Advisory only — the screen renders notes verbatim and never auto-plans.
library;

import '../../core/api/repsense_api.dart';
import '../offline/journal.dart' show newUuid;

/// One muscle of `muscleRecoveryMap()`: `{muscle, status, score, basis}`.
/// [score] is an estimated 0–100 readiness, not a measurement.
class MuscleEstimate {
  const MuscleEstimate({
    required this.muscle,
    required this.status,
    required this.score,
    required this.basis,
  });

  /// `chest` | `back` | `shoulders` | `biceps` | `triceps` | `quads` |
  /// `hamstrings` | `glutes` | `calves` | `core`.
  final String muscle;

  /// `recovered` | `recovering` | `fatigued`.
  final String status;

  /// Estimated readiness 0–100.
  final int score;

  /// Human-readable driver, e.g. '12 sets 20h ago + soreness 3/5' or
  /// 'no recent load'. Rendered verbatim.
  final String basis;

  factory MuscleEstimate.fromJson(Map<String, dynamic> j) => MuscleEstimate(
        muscle: j['muscle'] as String? ?? '',
        status: j['status'] as String? ?? 'recovering',
        score: (j['score'] as num?)?.toInt() ?? 0,
        basis: j['basis'] as String? ?? '',
      );
}

/// `GET /v1/recovery/map` → `data`: `{muscles, disclaimer}`.
class RecoveryMapData {
  const RecoveryMapData({required this.muscles, required this.disclaimer});

  /// All ten muscle groups, in the server's canonical order.
  final List<MuscleEstimate> muscles;

  /// Server honesty label — rendered verbatim.
  final String disclaimer;
}

/// A `recovery_checkins` row (`GET /v1/recovery/checkins/:date` returns the
/// raw row). Signals are nullable — a check-in may record only some.
class RecoveryCheckIn {
  const RecoveryCheckIn({
    required this.id,
    required this.localDate,
    this.sleepHours,
    this.energy,
    this.soreness,
    required this.painReported,
    required this.version,
  });

  final String id;

  /// `YYYY-MM-DD`.
  final String localDate;
  final double? sleepHours;

  /// 1–5 self-reported scales; null when not provided.
  final int? energy;
  final int? soreness;
  final bool painReported;
  final int version;

  factory RecoveryCheckIn.fromJson(Map<String, dynamic> j) =>
      RecoveryCheckIn(
        id: j['id'] as String? ?? '',
        // `local_date` may serialize as 'YYYY-MM-DD' or a full ISO string.
        localDate: (j['local_date'] as String? ?? '').length >= 10
            ? (j['local_date'] as String).substring(0, 10)
            : j['local_date'] as String? ?? '',
        sleepHours: (j['sleep_hours'] as num?)?.toDouble(),
        energy: (j['energy'] as num?)?.toInt(),
        soreness: (j['soreness'] as num?)?.toInt(),
        painReported: j['pain_reported'] as bool? ?? false,
        version: (j['version'] as num?)?.toInt() ?? 0,
      );
}

/// The server-computed readiness inside the check-in response
/// (`ReadinessOut` contract): `{status, score?, label?, confidence,
/// missing, stop_guidance, explanation, recorded_at}`.
class ReadinessResult {
  const ReadinessResult({
    required this.status,
    this.score,
    this.label,
    required this.confidence,
    required this.missing,
    required this.stopGuidance,
    required this.explanation,
    this.recordedAt,
  });

  /// `unknown` (no usable signals) | `scored`.
  final String status;

  /// 0–100 heuristic score when [status] is `scored`.
  final int? score;

  /// `low` | `moderate` | `high` when [status] is `scored`.
  final String? label;

  /// 0–1 confidence in the score (missing signals lower it).
  final double confidence;

  /// Signal names the check-in did not provide (e.g. ['sleep']).
  final List<String> missing;

  /// True when pain was reported — stop/modify guidance; never hidden.
  final bool stopGuidance;

  /// Server explanation — rendered verbatim.
  final String explanation;
  final DateTime? recordedAt;

  bool get isScored => status == 'scored';

  factory ReadinessResult.fromJson(Map<String, dynamic> j) =>
      ReadinessResult(
        status: j['status'] as String? ?? 'unknown',
        score: (j['score'] as num?)?.toInt(),
        label: j['label'] as String?,
        confidence: (j['confidence'] as num?)?.toDouble() ?? 0,
        missing: [
          for (final m in (j['missing'] as List? ?? const [])) '$m',
        ],
        stopGuidance: j['stop_guidance'] as bool? ?? false,
        explanation: j['explanation'] as String? ?? '',
        recordedAt: DateTime.tryParse(j['recorded_at'] as String? ?? ''),
      );
}

/// `POST /v1/recovery/checkins` → `data`: `{checkin_id, readiness}`.
class CheckInOutcome {
  const CheckInOutcome({required this.checkinId, required this.readiness});

  final String checkinId;
  final ReadinessResult readiness;
}

/// Typed access to the recovery endpoints. Throws [ApiError] on non-2xx.
class RecoveryService {
  RecoveryService(this._api);

  final RepSenseApi _api;

  /// `GET /v1/recovery/map` — estimated per-muscle readiness for all ten
  /// muscle groups.
  Future<RecoveryMapData> fetchRecoveryMap() async {
    final body = await _api.getJson('/v1/recovery/map');
    final j = body['data'] is Map
        ? Map<String, dynamic>.from(body['data'] as Map)
        : const <String, dynamic>{};
    return RecoveryMapData(
      muscles: [
        for (final m in (j['muscles'] as List? ?? const []))
          if (m is Map)
            MuscleEstimate.fromJson(Map<String, dynamic>.from(m)),
      ],
      disclaimer: j['disclaimer'] as String? ?? '',
    );
  }

  /// `GET /v1/recovery/workout` — advisory picks; empty list is a valid
  /// 'everything is recovering — rest day' answer, not an error.
  Future<RecoveryWorkoutData> fetchRecoveryWorkout() async {
    final body = await _api.getJson('/v1/recovery/workout');
    final j = body['data'] is Map
        ? Map<String, dynamic>.from(body['data'] as Map)
        : const <String, dynamic>{};
    return RecoveryWorkoutData(
      exercises: [for (final e in (j['exercises'] as List? ?? const [])) if (e is Map) Map<String, dynamic>.from(e)],
      skippedMuscles: [for (final m in (j['skippedMuscles'] as List? ?? const [])) '$m'],
      notes: [for (final n in (j['notes'] as List? ?? const [])) '$n'],
      disclaimer: j['disclaimer'] as String? ?? '',
    );
  }

  /// `GET /v1/recovery/checkins/:date` — null when the date has no check-in
  /// (404 is the "not checked in yet" state, not an error).
  Future<RecoveryCheckIn?> fetchCheckIn(String localDate) async {
    try {
      final body =
          await _api.getJson('/v1/recovery/checkins/$localDate');
      final j = body['data'] is Map
          ? Map<String, dynamic>.from(body['data'] as Map)
          : const <String, dynamic>{};
      return RecoveryCheckIn.fromJson(j);
    } on ApiError catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  /// `POST /v1/recovery/checkins` — strict contract body `{id, local_date,
  /// sleep_hours?, energy?, soreness?, pain_reported}`. All signals are
  /// optional (the user can skip any); [id] defaults to a fresh uuid and
  /// `postJson` supplies the `Idempotency-Key`, so a retried submit dedupes
  /// server-side (same date upserts on `(owner_id, local_date)`).
  Future<CheckInOutcome> submitCheckIn({
    String? id,
    required String localDate,
    double? sleepHours,
    int? energy,
    int? soreness,
    bool painReported = false,
  }) async {
    final res = await _api.postJson('/v1/recovery/checkins', {
      'id': id ?? newUuid(),
      'local_date': localDate,
      'sleep_hours': ?sleepHours,
      'energy': ?energy,
      'soreness': ?soreness,
      'pain_reported': painReported,
    });
    final j = res['data'] is Map
        ? Map<String, dynamic>.from(res['data'] as Map)
        : const <String, dynamic>{};
    return CheckInOutcome(
      checkinId: j['checkin_id'] as String? ?? '',
      readiness: ReadinessResult.fromJson(j['readiness'] is Map
          ? Map<String, dynamic>.from(j['readiness'] as Map)
          : const <String, dynamic>{}),
    );
  }
}

/// F40 advisory picks from `GET /v1/recovery/workout`.
class RecoveryWorkoutData {
  const RecoveryWorkoutData({
    required this.exercises,
    required this.skippedMuscles,
    required this.notes,
    required this.disclaimer,
  });
  final List<Map<String, dynamic>> exercises;
  final List<String> skippedMuscles;
  final List<String> notes;
  final String disclaimer;
}
