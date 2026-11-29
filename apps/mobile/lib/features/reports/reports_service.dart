/// F29 — typed access for weekly AI performance reports:
/// `GET /v1/reports/weekly?limit&offset`, `GET /v1/reports/weekly/:weekStart`
/// and `POST /v1/reports/weekly/generate` (apps/api/src/routes-reports.ts,
/// packages/contracts/src/reports.ts).
///
/// Every method unwraps the `{data, version, request_id}` envelope into typed
/// models so widgets never touch raw JSON. Writes throw [ApiError] on non-2xx.
///
/// Honesty note: `generate_weekly_report` is a deterministic SQL rollup —
/// `narrative` is null in this environment because no AI-assisted pipeline is
/// wired (routes-reports.ts returns metrics-only rather than fabricating
/// text). Screens render the metrics and state 'Narrative summary not
/// available yet'; never invent a narrative.
library;

import '../../core/api/repsense_api.dart';

/// One row of `metrics.top_exercises` (`TopExercise` contract).
class TopExercise {
  const TopExercise({
    required this.exerciseId,
    required this.name,
    required this.sets,
    required this.reps,
    required this.volumeKg,
  });

  final String exerciseId;
  final String name;
  final int sets;
  final int reps;
  final double volumeKg;

  factory TopExercise.fromJson(Map<String, dynamic> j) => TopExercise(
        exerciseId: j['exercise_id'] as String? ?? '',
        name: j['name'] as String? ?? 'Exercise',
        sets: (j['sets'] as num?)?.toInt() ?? 0,
        reps: (j['reps'] as num?)?.toInt() ?? 0,
        volumeKg: (j['volume_kg'] as num?)?.toDouble() ?? 0,
      );
}

/// The deterministic `metrics` jsonb (`WeeklyMetrics` contract) — computed
/// by the server's rollup, never by the client.
class WeeklyMetrics {
  const WeeklyMetrics({
    required this.weekStart,
    required this.workouts,
    required this.sets,
    required this.reps,
    required this.volumeKg,
    required this.streakWeeks,
    required this.prCount,
    required this.topExercises,
  });

  /// Echo of the report week (`YYYY-MM-DD`).
  final String weekStart;
  final int workouts;
  final int sets;
  final int reps;
  final double volumeKg;
  final int streakWeeks;
  final int prCount;
  final List<TopExercise> topExercises;

  factory WeeklyMetrics.fromJson(Map<String, dynamic> j) => WeeklyMetrics(
        weekStart: j['week_start'] as String? ?? '',
        workouts: (j['workouts'] as num?)?.toInt() ?? 0,
        sets: (j['sets'] as num?)?.toInt() ?? 0,
        reps: (j['reps'] as num?)?.toInt() ?? 0,
        volumeKg: (j['volume_kg'] as num?)?.toDouble() ?? 0,
        streakWeeks: (j['streak_weeks'] as num?)?.toInt() ?? 0,
        prCount: (j['pr_count'] as num?)?.toInt() ?? 0,
        topExercises: [
          for (final e in (j['top_exercises'] as List? ?? const []))
            if (e is Map) TopExercise.fromJson(Map<String, dynamic>.from(e)),
        ],
      );
}

/// A `weekly_reports` row as the reports routes return it (`reportOut` in
/// routes-reports.ts).
class WeeklyReport {
  const WeeklyReport({
    required this.id,
    required this.ownerId,
    required this.weekStart,
    required this.metrics,
    this.narrative,
    required this.source,
    this.generatedAt,
    required this.version,
  });

  final String id;
  final String ownerId;

  /// ISO week Monday, `YYYY-MM-DD`.
  final String weekStart;
  final WeeklyMetrics metrics;

  /// Null until an AI-assisted pipeline writes one — metrics-only is the
  /// honest current state, not missing data.
  final String? narrative;

  /// `deterministic` | `ai_assisted`.
  final String source;
  final DateTime? generatedAt;
  final int version;

  factory WeeklyReport.fromJson(Map<String, dynamic> j) => WeeklyReport(
        id: j['id'] as String? ?? '',
        ownerId: j['owner_id'] as String? ?? '',
        weekStart: j['week_start'] as String? ?? '',
        metrics: j['metrics'] is Map
            ? WeeklyMetrics.fromJson(
                Map<String, dynamic>.from(j['metrics'] as Map))
            : const WeeklyMetrics(
                weekStart: '',
                workouts: 0,
                sets: 0,
                reps: 0,
                volumeKg: 0,
                streakWeeks: 0,
                prCount: 0,
                topExercises: []),
        narrative: j['narrative'] as String?,
        source: j['source'] as String? ?? 'deterministic',
        generatedAt: DateTime.tryParse(j['generated_at'] as String? ?? ''),
        version: (j['version'] as num?)?.toInt() ?? 0,
      );
}

/// Typed access to the weekly-reports endpoints. All verbs go through [_api]
/// (GET/POST conveniences cover the surface — there is nothing to PATCH or
/// DELETE).
class ReportsService {
  ReportsService(this._api);

  final RepSenseApi _api;

  /// `GET /v1/reports/weekly?limit&offset` — newest week first.
  Future<List<WeeklyReport>> fetchWeekly({
    int limit = 20,
    int offset = 0,
  }) async {
    final body = await _api
        .getJson('/v1/reports/weekly?limit=$limit&offset=$offset');
    return [
      for (final e in (body['data'] as List? ?? const []))
        if (e is Map) WeeklyReport.fromJson(Map<String, dynamic>.from(e)),
    ];
  }

  /// `POST /v1/reports/weekly/generate` — idempotent deterministic
  /// generation for the last completed ISO week (empty body) or the week of
  /// [weekStart] (`YYYY-MM-DD`, normalized to its ISO Monday server-side).
  /// `postJson` supplies the `Idempotency-Key`. The result is metrics-only in
  /// this environment — `narrative` is null.
  Future<WeeklyReport> generate({String? weekStart}) async {
    final res = await _api.postJson('/v1/reports/weekly/generate', {
      'week_start': ?weekStart,
    });
    final j = res['data'] is Map
        ? Map<String, dynamic>.from(res['data'] as Map)
        : const <String, dynamic>{};
    return WeeklyReport.fromJson(j);
  }
}
