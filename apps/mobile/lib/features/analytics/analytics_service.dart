/// F23/F24 — typed access for strength progression and training volume
/// analytics: `GET /v1/analytics/progression?exercise_id=` and
/// `GET /v1/analytics/volume` (apps/api/src/routes-insights.ts,
/// packages/domain/src/analytics.ts).
///
/// Every method unwraps the `{data, version, request_id}` envelope into typed
/// models so widgets never touch raw JSON. Reads throw [ApiError] on non-2xx.
///
/// Honesty notes mirrored from the server: progression points are the
/// *best-set estimated 1RM per session date* (Epley) over the caller's own
/// confirmed sets — estimated, labeled as such, never extrapolated. Volume
/// buckets are kg-normalized `weight × reps` summed per ISO week per
/// exercise; bodyweight and unweighted sets contribute reps but zero load.
library;

import '../../core/api/repsense_api.dart';

/// One point of `GET /v1/analytics/progression` — `ProgressPoint` in
/// packages/domain: `{date, e1rm, bestWeightKg, reps}`, chronological.
class ProgressionPoint {
  const ProgressionPoint({
    required this.date,
    required this.e1rm,
    required this.bestWeightKg,
    required this.reps,
  });

  /// `YYYY-MM-DD` session day this best set came from.
  final String date;

  /// Estimated 1-rep max in kg (Epley), server-computed and labeled estimate.
  final double e1rm;

  /// The actual best loaded weight lifted that day, kg-normalized.
  final double bestWeightKg;
  final int reps;

  DateTime? get day => DateTime.tryParse(date);

  factory ProgressionPoint.fromJson(Map<String, dynamic> j) =>
      ProgressionPoint(
        date: j['date'] as String? ?? '',
        e1rm: (j['e1rm'] as num?)?.toDouble() ?? 0,
        bestWeightKg: (j['bestWeightKg'] as num?)?.toDouble() ?? 0,
        reps: (j['reps'] as num?)?.toInt() ?? 0,
      );
}

/// One bucket of `GET /v1/analytics/volume` — `VolumeBucket` in
/// packages/domain: `{weekStart, exerciseId, sets, totalReps, volumeKg}`.
class VolumeBucket {
  const VolumeBucket({
    required this.weekStart,
    required this.exerciseId,
    required this.sets,
    required this.totalReps,
    required this.volumeKg,
  });

  /// `YYYY-MM-DD` Monday of the ISO week.
  final String weekStart;
  final String exerciseId;
  final int sets;
  final int totalReps;

  /// `weight × reps` summed over the week's loaded sets, kg-normalized.
  final double volumeKg;

  factory VolumeBucket.fromJson(Map<String, dynamic> j) => VolumeBucket(
        weekStart: j['weekStart'] as String? ?? '',
        exerciseId: j['exerciseId'] as String? ?? '',
        sets: (j['sets'] as num?)?.toInt() ?? 0,
        totalReps: (j['totalReps'] as num?)?.toInt() ?? 0,
        volumeKg: (j['volumeKg'] as num?)?.toDouble() ?? 0,
      );
}

/// Typed read access to the analytics endpoints. Throws [ApiError] on
/// non-2xx; the screen owns retry.
class AnalyticsService {
  AnalyticsService(this._api);

  final RepSenseApi _api;

  /// `GET /v1/analytics/progression?exercise_id=<uuid>` — per-day best-set
  /// e1RM series for one exercise. The server 422s a non-uuid id; the screen
  /// only sends ids straight from the exercise catalog.
  Future<List<ProgressionPoint>> fetchProgression(String exerciseId) async {
    final body = await _api
        .getJson('/v1/analytics/progression?exercise_id=$exerciseId');
    final j = body['data'] is Map
        ? Map<String, dynamic>.from(body['data'] as Map)
        : const <String, dynamic>{};
    return [
      for (final e in (j['points'] as List? ?? const []))
        if (e is Map) ProgressionPoint.fromJson(Map<String, dynamic>.from(e)),
    ];
  }

  /// `GET /v1/analytics/volume` — weekly volume buckets per exercise,
  /// optionally narrowed with `?exercise_id=<uuid>`.
  Future<List<VolumeBucket>> fetchVolume({String? exerciseId}) async {
    final q = exerciseId == null ? '' : '?exercise_id=$exerciseId';
    final body = await _api.getJson('/v1/analytics/volume$q');
    final j = body['data'] is Map
        ? Map<String, dynamic>.from(body['data'] as Map)
        : const <String, dynamic>{};
    return [
      for (final e in (j['weeks'] as List? ?? const []))
        if (e is Map) VolumeBucket.fromJson(Map<String, dynamic>.from(e)),
    ];
  }
}
