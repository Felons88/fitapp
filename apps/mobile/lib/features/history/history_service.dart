/// Read service for past workouts (`GET /v1/workouts`, `GET /v1/workouts/:id`).
library;

import '../../core/api/repsense_api.dart';

/// One row of `GET /v1/workouts`. NOTE: the list payload carries no set
/// count — the screens show exactly what the API returns and never invent it.
class WorkoutSummary {
  const WorkoutSummary({
    required this.id,
    required this.title,
    required this.status,
    required this.startedAt,
    this.endedAt,
    required this.version,
  });

  final String id;
  final String title;

  /// `active` | `paused` | `completed` | `abandoned`.
  final String status;
  final DateTime? startedAt;
  final DateTime? endedAt;
  final int version;

  factory WorkoutSummary.fromJson(Map<String, dynamic> j) => WorkoutSummary(
        id: j['id'] as String? ?? '',
        title: j['title'] as String? ?? 'Workout',
        status: j['status'] as String? ?? 'completed',
        startedAt: DateTime.tryParse('${j['started_at']}'),
        endedAt: DateTime.tryParse('${j['ended_at']}'),
        version: (j['version'] as num?)?.toInt() ?? 0,
      );
}

/// One logged set (`GET /v1/workouts/:id` → `sets[]`).
class WorkoutSet {
  const WorkoutSet({
    required this.id,
    required this.exerciseId,
    required this.setIndex,
    this.reps,
    this.weight,
    this.unit,
    this.rpe,
    this.source,
  });

  final String id;
  final String exerciseId;
  final int setIndex;
  final int? reps;
  final double? weight;
  final String? unit;
  final double? rpe;
  final String? source;

  /// Locally computed Epley estimate (kg-side only when unit is kg — the
  /// estimate is reported in the set's own unit either way).
  double? get estimatedOneRepMax {
    final w = weight, r = reps;
    if (w == null || r == null || r <= 0) return null;
    return w * (1 + r / 30);
  }

  factory WorkoutSet.fromJson(Map<String, dynamic> j) => WorkoutSet(
        id: j['id'] as String? ?? '',
        exerciseId: j['exercise_id'] as String? ?? '',
        setIndex: (j['set_index'] as num?)?.toInt() ?? 0,
        reps: (j['reps'] as num?)?.toInt(),
        weight: (j['weight'] as num?)?.toDouble(),
        unit: j['unit'] as String?,
        rpe: (j['rpe'] as num?)?.toDouble(),
        source: j['source'] as String?,
      );
}

/// Full workout detail: the session plus its sets.
class WorkoutDetail {
  const WorkoutDetail({required this.workout, required this.sets});
  final WorkoutSummary workout;
  final List<WorkoutSet> sets;
}

/// Typed read access for history screens. Throws [ApiError] on non-2xx.
class HistoryService {
  HistoryService(this._api);

  final RepSenseApi _api;

  Future<List<WorkoutSummary>> fetchWorkouts() async {
    final body = await _api.getJson('/v1/workouts');
    final data = body['data'];
    return [
      for (final w in (data as List? ?? const []))
        if (w is Map) WorkoutSummary.fromJson(Map<String, dynamic>.from(w)),
    ];
  }

  Future<WorkoutDetail> fetchWorkout(String id) async {
    final body = await _api.getJson('/v1/workouts/$id');
    final data = body['data'];
    final j = data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{};
    return WorkoutDetail(
      workout: WorkoutSummary.fromJson(j),
      sets: [
        for (final s in (j['sets'] as List? ?? const []))
          if (s is Map) WorkoutSet.fromJson(Map<String, dynamic>.from(s)),
      ],
    );
  }
}
