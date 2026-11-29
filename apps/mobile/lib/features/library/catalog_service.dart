/// Read service for the published exercise catalog (`GET /v1/exercises`).
///
/// The API answers the `{data, version, request_id}` envelope; [fetchExercises]
/// unwraps `data` into typed models so widgets never touch raw JSON.
library;

import '../../core/api/repsense_api.dart';

/// One muscle on an exercise (`role` is `primary` or `secondary`).
class ExerciseMuscle {
  const ExerciseMuscle({required this.muscle, required this.role});

  final String muscle;
  final String role;

  factory ExerciseMuscle.fromJson(Map<String, dynamic> j) => ExerciseMuscle(
        muscle: j['muscle'] as String? ?? '',
        role: j['role'] as String? ?? 'primary',
      );
}

/// A published catalog exercise — mirrors the `Exercise` contract
/// (packages/contracts/src/catalog.ts).
class Exercise {
  const Exercise({
    required this.id,
    required this.slug,
    required this.name,
    required this.pattern,
    required this.equipment,
    required this.difficulty,
    required this.instructions,
    required this.cameraTrackingStatus,
    required this.muscles,
  });

  final String id;
  final String slug;
  final String name;
  final String pattern;
  final List<String> equipment;
  final String difficulty;
  final String instructions;

  /// `unsupported` | `research` | `validated`.
  final String cameraTrackingStatus;
  final List<ExerciseMuscle> muscles;

  List<String> get primaryMuscles =>
      [for (final m in muscles) if (m.role == 'primary') m.muscle];

  factory Exercise.fromJson(Map<String, dynamic> j) => Exercise(
        id: j['id'] as String? ?? '',
        slug: j['slug'] as String? ?? '',
        name: j['name'] as String? ?? 'Unnamed exercise',
        pattern: j['pattern'] as String? ?? 'other',
        equipment: [
          for (final e in (j['equipment'] as List? ?? const [])) '$e'
        ],
        difficulty: j['difficulty'] as String? ?? 'beginner',
        instructions: j['instructions'] as String? ?? '',
        cameraTrackingStatus:
            j['camera_tracking_status'] as String? ?? 'unsupported',
        muscles: [
          for (final m in (j['muscles'] as List? ?? const []))
            if (m is Map) ExerciseMuscle.fromJson(Map<String, dynamic>.from(m)),
        ],
      );
}

/// Typed read access to `GET /v1/exercises`. Throws [ApiError] on non-2xx;
/// the screen owns retry.
class CatalogService {
  CatalogService(this._api);

  final RepSenseApi _api;

  /// Fetches up to [limit] published exercises (server default is 50, max 100).
  /// Filtering is intentionally client-side so search/chips respond instantly
  /// and stay consistent with the single fetched page.
  Future<List<Exercise>> fetchExercises({int limit = 100}) async {
    final body = await _api.getJson('/v1/exercises?limit=$limit');
    final data = body['data'];
    return [
      for (final e in (data as List? ?? const []))
        if (e is Map) Exercise.fromJson(Map<String, dynamic>.from(e)),
    ];
  }
}
