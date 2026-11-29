/// F16 — smart exercise substitutions over the user's plans:
/// `GET  /v1/plans`
/// `GET  /v1/plans/:id`
/// `GET  /v1/exercises/:id/substitutes[?reason=]`
/// `POST /v1/plans/:plan_id/exercises/:entry_id/substitute` (If-Match)
/// (apps/api/src/routes-plans.ts, routes-training.ts).
///
/// A plan (`{id, name, goal, archived, version, days[]}`) nests
/// `plan_days` → `plan_exercises`. Swapping an entry POSTs
/// `{to_exercise_id, reason_code?}` guarded by `If-Match: "<plan.version>"` —
/// the PLAN aggregate version, not the entry's — so any concurrent plan
/// change 409s with `{current: {id, version}}` and the screen must refetch
/// rather than retry blindly.
///
/// Substitute candidates come only from published `exercise_substitutions`
/// rules; `provisional` flags rules without full review and must stay
/// visible. `reason_code` is one of `equipment` | `injury` | `preference` —
/// the POST accepts it only when it narrows an existing rule; the server
/// 422s a pair with no published rule.
library;

import '../../core/api/repsense_api.dart';

/// `reason_code` enum from the `SubstituteReason` contract.
abstract final class SubstituteReasons {
  static const equipment = 'equipment';
  static const injury = 'injury';
  static const preference = 'preference';
  static const all = [equipment, injury, preference];
}

/// One exercise inside a plan day (`plan_exercises` row).
class PlanExercise {
  const PlanExercise({
    required this.id,
    required this.exerciseId,
    required this.position,
    required this.targetSets,
    required this.repMin,
    required this.repMax,
    required this.restSeconds,
  });

  /// The `plan_exercises.id` — the `entry_id` path param on substitute.
  final String id;

  /// The catalog exercise currently in this slot.
  final String exerciseId;
  final int position;
  final int targetSets;
  final int repMin;
  final int repMax;
  final int restSeconds;

  PlanExercise copyWith({String? exerciseId}) => PlanExercise(
        id: id,
        exerciseId: exerciseId ?? this.exerciseId,
        position: position,
        targetSets: targetSets,
        repMin: repMin,
        repMax: repMax,
        restSeconds: restSeconds,
      );

  factory PlanExercise.fromJson(Map<String, dynamic> j) => PlanExercise(
        id: j['id'] as String? ?? '',
        exerciseId: j['exercise_id'] as String? ?? '',
        position: (j['position'] as num?)?.toInt() ?? 0,
        targetSets: (j['target_sets'] as num?)?.toInt() ?? 0,
        repMin: (j['rep_min'] as num?)?.toInt() ?? 0,
        repMax: (j['rep_max'] as num?)?.toInt() ?? 0,
        restSeconds: (j['rest_seconds'] as num?)?.toInt() ?? 0,
      );
}

/// One day of a plan (`plan_days` row plus its ordered exercises).
class PlanDay {
  const PlanDay({
    required this.id,
    required this.position,
    required this.name,
    required this.exercises,
  });

  final String id;
  final int position;
  final String name;
  final List<PlanExercise> exercises;

  PlanDay copyWith({List<PlanExercise>? exercises}) => PlanDay(
        id: id,
        position: position,
        name: name,
        exercises: exercises ?? this.exercises,
      );

  factory PlanDay.fromJson(Map<String, dynamic> j) => PlanDay(
        id: j['id'] as String? ?? '',
        position: (j['position'] as num?)?.toInt() ?? 0,
        name: j['name'] as String? ?? 'Day',
        exercises: [
          for (final e in (j['exercises'] as List? ?? const []))
            if (e is Map)
              PlanExercise.fromJson(Map<String, dynamic>.from(e)),
        ],
      );
}

/// A plan aggregate (`plans` + `plan_days` + `plan_exercises`).
/// [version] is the optimistic-lock token every substitute POST must echo.
class Plan {
  const Plan({
    required this.id,
    required this.name,
    this.goal,
    required this.archived,
    required this.version,
    required this.days,
  });

  final String id;
  final String name;
  final String? goal;
  final bool archived;
  final int version;
  final List<PlanDay> days;

  Plan copyWith({int? version, List<PlanDay>? days}) => Plan(
        id: id,
        name: name,
        goal: goal,
        archived: archived,
        version: version ?? this.version,
        days: days ?? this.days,
      );

  factory Plan.fromJson(Map<String, dynamic> j) => Plan(
        id: j['id'] as String? ?? '',
        name: j['name'] as String? ?? 'Plan',
        goal: j['goal'] as String?,
        archived: j['archived'] as bool? ?? false,
        version: (j['version'] as num?)?.toInt() ?? 0,
        days: [
          for (final d in (j['days'] as List? ?? const []))
            if (d is Map) PlanDay.fromJson(Map<String, dynamic>.from(d)),
        ],
      );
}

/// One published substitute candidate (`ExerciseSubstitute`):
/// `{id, exercise_id, name, reason_code, note, provisional}`.
class ExerciseSubstitute {
  const ExerciseSubstitute({
    required this.id,
    required this.exerciseId,
    required this.name,
    required this.reasonCode,
    this.note,
    required this.provisional,
  });

  /// The `exercise_substitutions` rule id.
  final String id;

  /// The catalog exercise this candidate swaps in (`to_exercise_id`).
  final String exerciseId;
  final String name;

  /// `equipment` | `injury` | `preference`.
  final String reasonCode;

  /// Server note explaining the difference; null when the row is empty.
  final String? note;

  /// True = published but not fully reviewed — the UI must keep the flag
  /// visible so the user knows it is a provisional suggestion.
  final bool provisional;

  factory ExerciseSubstitute.fromJson(Map<String, dynamic> j) =>
      ExerciseSubstitute(
        id: j['id'] as String? ?? '',
        exerciseId: j['exercise_id'] as String? ?? '',
        name: j['name'] as String? ?? 'Unnamed exercise',
        reasonCode: j['reason_code'] as String? ?? SubstituteReasons.preference,
        note: j['note'] as String?,
        provisional: j['provisional'] as bool? ?? false,
      );
}

/// `SubstitutionResult.substitution` — the audit row the swap recorded.
class SubstitutionAudit {
  const SubstitutionAudit({
    required this.id,
    required this.fromExerciseId,
    required this.toExerciseId,
    required this.reasonCode,
  });

  final String id;
  final String fromExerciseId;
  final String toExerciseId;
  final String reasonCode;

  factory SubstitutionAudit.fromJson(Map<String, dynamic> j) =>
      SubstitutionAudit(
        id: j['id'] as String? ?? '',
        fromExerciseId: j['from_exercise_id'] as String? ?? '',
        toExerciseId: j['to_exercise_id'] as String? ?? '',
        reasonCode: j['reason_code'] as String? ?? '',
      );
}

/// Outcome of a confirmed swap: the rewritten entry, the audit row, and the
/// plan's NEW version (the response envelope `version`) so the next swap
/// can send a fresh `If-Match`.
class SubstitutionResult {
  const SubstitutionResult({
    required this.entry,
    required this.audit,
    required this.planVersion,
  });

  final PlanExercise entry;
  final SubstitutionAudit audit;
  final int planVersion;
}

/// Typed access for the Plans screens. Throws [ApiError] on non-2xx; the
/// substitute path surfaces 409 (stale plan version) and 422 (no published
/// rule) — callers reconcile, never retry blindly.
class PlansService {
  PlansService(this._api);

  final RepSenseApi _api;

  /// `GET /v1/plans` — the caller's unarchived plans, newest first.
  Future<List<Plan>> fetchPlans() async {
    final body = await _api.getJson('/v1/plans');
    final data = body['data'];
    return [
      for (final p in (data as List? ?? const []))
        if (p is Map) Plan.fromJson(Map<String, dynamic>.from(p)),
    ];
  }

  /// `GET /v1/plans/:id` — one plan aggregate with its fresh version.
  Future<Plan> fetchPlan(String planId) async {
    final body = await _api.getJson('/v1/plans/$planId');
    final data = body['data'];
    final j = data is Map
        ? Map<String, dynamic>.from(data)
        : const <String, dynamic>{};
    return Plan.fromJson(j);
  }

  /// `GET /v1/exercises/:id/substitutes[?reason=]` — published substitution
  /// rules for [exerciseId], optionally narrowed to one reason. [reason]
  /// must be one of [SubstituteReasons.all] or the route 422s.
  Future<List<ExerciseSubstitute>> fetchSubstitutes(
    String exerciseId, {
    String? reason,
  }) async {
    final path = reason == null
        ? '/v1/exercises/$exerciseId/substitutes'
        : '/v1/exercises/$exerciseId/substitutes?reason=$reason';
    final body = await _api.getJson(path);
    final data = body['data'];
    return [
      for (final s in (data as List? ?? const []))
        if (s is Map)
          ExerciseSubstitute.fromJson(Map<String, dynamic>.from(s)),
    ];
  }

  /// `POST /v1/plans/:planId/exercises/:entryId/substitute` —
  /// `{to_exercise_id, reason_code?}` guarded by
  /// `If-Match: "<planVersion>"`. Returns the rewritten entry, the audit row
  /// and the plan's new version (envelope `version`).
  ///
  /// Throws [ApiError] 409 'Stale version' when the plan changed underneath
  /// the client — the caller must refetch `GET /v1/plans/:id`, not retry.
  /// Throws [ApiError] 422 when no published rule covers the pair.
  Future<SubstitutionResult> substitute({
    required String planId,
    required String entryId,
    required String toExerciseId,
    String? reasonCode,
    required int planVersion,
  }) async {
    final body = await _api.postJson(
      '/v1/plans/$planId/exercises/$entryId/substitute',
      {
        'to_exercise_id': toExerciseId,
        'reason_code': ?reasonCode,
      },
      headers: {'If-Match': '"$planVersion"'},
    );
    final data = body['data'];
    final j = data is Map
        ? Map<String, dynamic>.from(data)
        : const <String, dynamic>{};
    return SubstitutionResult(
      entry: j['entry'] is Map
          ? PlanExercise.fromJson(
              Map<String, dynamic>.from(j['entry'] as Map))
          : PlanExercise.fromJson(const {}),
      audit: j['substitution'] is Map
          ? SubstitutionAudit.fromJson(
              Map<String, dynamic>.from(j['substitution'] as Map))
          : SubstitutionAudit.fromJson(const {}),
      planVersion: (body['version'] as num?)?.toInt() ?? planVersion,
    );
  }
}
