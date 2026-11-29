/// F14 — typed read access for the interactive muscle anatomy map:
/// `GET /v1/muscles` and `GET /v1/muscles/:m/exercises`
/// (apps/api/src/routes-insights.ts).
///
/// `/v1/muscles` returns one row per (muscle, role) pair —
/// `{muscle, role, exercises}` where `exercises` is a count of published
/// exercises. [MuscleSummary] aggregates those rows so the map shows one tap
/// target per muscle with primary/secondary counts kept distinct (the F14
/// contract requires distinguishing them).
///
/// `/v1/muscles/:m/exercises` returns the published exercises for a muscle,
/// already ordered primary-role-first by the server; each row carries only
/// `{id, slug, name, pattern, difficulty, role}` — no instructions, equipment
/// or media — so detail UI must show exactly those fields and never pretend
/// the fuller catalog row was fetched.
library;

import '../../core/api/repsense_api.dart';

/// Muscle roles as the `exercise_muscles.role` enum writes them.
abstract final class MuscleRoles {
  static const primary = 'primary';
  static const secondary = 'secondary';
}

/// One muscle on the map: aggregated across the server's (muscle, role) rows
/// so primary vs secondary exercise counts stay visible separately.
class MuscleSummary {
  const MuscleSummary({
    required this.muscle,
    required this.primaryExercises,
    required this.secondaryExercises,
  });

  /// Lowercase muscle slug (`[a-z_]{2,40}` per the route's param validation).
  final String muscle;
  final int primaryExercises;
  final int secondaryExercises;

  int get totalExercises => primaryExercises + secondaryExercises;
}

/// One published exercise that targets a muscle — the slim row the route
/// returns (`{id, slug, name, pattern, difficulty, role}`).
class MuscleExercise {
  const MuscleExercise({
    required this.id,
    required this.slug,
    required this.name,
    required this.pattern,
    required this.difficulty,
    required this.role,
  });

  final String id;
  final String slug;
  final String name;
  final String pattern;
  final String difficulty;

  /// `primary` | `secondary` — this exercise's role on the queried muscle.
  final String role;

  bool get isPrimary => role == MuscleRoles.primary;

  factory MuscleExercise.fromJson(Map<String, dynamic> j) => MuscleExercise(
        id: j['id'] as String? ?? '',
        slug: j['slug'] as String? ?? '',
        name: j['name'] as String? ?? 'Unnamed exercise',
        pattern: j['pattern'] as String? ?? 'other',
        difficulty: j['difficulty'] as String? ?? 'beginner',
        role: j['role'] as String? ?? MuscleRoles.primary,
      );
}

/// Typed read access to the F14 muscle endpoints. Throws [ApiError] on
/// non-2xx; the screen owns retry.
class AnatomyService {
  AnatomyService(this._api);

  final RepSenseApi _api;

  /// `GET /v1/muscles` → aggregated [MuscleSummary] list sorted by name.
  Future<List<MuscleSummary>> fetchMuscles() async {
    final body = await _api.getJson('/v1/muscles');
    final j = body['data'] is Map
        ? Map<String, dynamic>.from(body['data'] as Map)
        : const <String, dynamic>{};
    final byMuscle = <String, MuscleSummary>{};
    for (final row in (j['muscles'] as List? ?? const [])) {
      if (row is! Map) continue;
      final m = Map<String, dynamic>.from(row);
      final muscle = m['muscle'] as String? ?? '';
      if (muscle.isEmpty) continue;
      final count = (m['exercises'] as num?)?.toInt() ?? 0;
      final role = m['role'] as String? ?? MuscleRoles.primary;
      final cur = byMuscle[muscle];
      byMuscle[muscle] = MuscleSummary(
        muscle: muscle,
        primaryExercises: (cur?.primaryExercises ?? 0) +
            (role == MuscleRoles.primary ? count : 0),
        secondaryExercises: (cur?.secondaryExercises ?? 0) +
            (role == MuscleRoles.secondary ? count : 0),
      );
    }
    return byMuscle.values.toList()
      ..sort((a, b) => a.muscle.compareTo(b.muscle));
  }

  /// `GET /v1/muscles/:m/exercises` — published exercises for [muscle],
  /// primary role first (server ordering). [muscle] must match the route's
  /// `[a-z_]{2,40}` slug validation.
  Future<List<MuscleExercise>> fetchMuscleExercises(String muscle) async {
    final body = await _api.getJson('/v1/muscles/$muscle/exercises');
    final j = body['data'] is Map
        ? Map<String, dynamic>.from(body['data'] as Map)
        : const <String, dynamic>{};
    return [
      for (final e in (j['exercises'] as List? ?? const []))
        if (e is Map) MuscleExercise.fromJson(Map<String, dynamic>.from(e)),
    ];
  }
}
