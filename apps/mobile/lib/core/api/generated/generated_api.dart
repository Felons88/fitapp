// GENERATED from openapi/openapi.json — do not edit.
// Regenerate: `pnpm openapi` then `node tools/gen-dart-client.mjs`.
/// Typed Dart client for the RepSense API — see `GeneratedApi`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../repsense_api.dart';
import '../../../features/offline/journal.dart' show newUuid;
import '../../../features/offline/sync.dart'
    show ApiResponse, TransportException;
import '../../auth/auth.dart';

/// Coerces a decoded JSON value to a string-keyed map (empty when not a
/// JSON object) so generated `fromJson` parsers stay total.
Map<String, dynamic> _asMap(Object? v) =>
    v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

/// Unwraps the `{data, version, request_id}` envelope `data` object.
Map<String, dynamic> _dataMap(Map<String, dynamic> env) => _asMap(env['data']);

/// Unwraps the envelope `data` array into JSON objects.
List<Map<String, dynamic>> _dataList(Map<String, dynamic> env) => [
  for (final e in (env['data'] is List ? env['data'] as List : const []))
    if (e is Map) Map<String, dynamic>.from(e),
];

/// Builds a `?a=b` query string, skipping null values.
String _qs(Map<String, Object?> params) {
  final parts = <String>[];
  params.forEach((k, v) {
    if (v != null) parts.add('$k=${Uri.encodeQueryComponent('$v')}');
  });
  return parts.isEmpty ? '' : '?${parts.join('&')}';
}

/// Typed client generated from `openapi/openapi.json`. Each method
/// sends the spec-derived path/verb through [RepSenseApi] and unwraps
/// the `{data, version, request_id}` envelope into the DTOs below.
///
/// `Idempotency-Key` is supplied automatically on mutations.
/// PATCH/DELETE verbs ride the same authed transport policy as
/// CalendarService (Bearer + refresh-once-401); wire [auth] (and a
/// shared [clientFactory] in tests) to enable them — [canMutate] is
/// false without a session and mutations fail honestly.
class GeneratedApi {
  GeneratedApi(this._api, {this.auth, HttpClient Function()? clientFactory})
    : _clientFactory = clientFactory ?? HttpClient.new;

  final RepSenseApi _api;

  /// Session used for PATCH/DELETE (verbs [RepSenseApi] cannot send).
  final AuthClient? auth;
  final HttpClient Function() _clientFactory;
  HttpClient? _http;

  /// False when no session is wired — callers should disable
  /// mutation affordances instead of hitting `not_connected`.
  bool get canMutate => auth != null;

  /// `POST /v1/workouts` — `data` unwraps to `Workout`.
  Future<Workout> createWorkout(Map<String, dynamic> body) async {
    final env = await _api.postJson('/v1/workouts', body);
    return Workout.fromJson(_dataMap(env));
  }

  /// `GET /v1/workouts` — `data` unwraps to `List<Workout>`.
  Future<List<Workout>> getWorkouts() async {
    final env = await _api.getJson('/v1/workouts');
    return [for (final j in _dataList(env)) Workout.fromJson(j)];
  }

  /// `PATCH /v1/workouts/{id}` — `data` unwraps to `Workout`.
  /// Sends `If-Match: "<version>"`; a stale write surfaces a 409 [ApiError].
  Future<Workout> patchWorkout(
    String workoutId,
    Map<String, dynamic> body, {
    required int version,
  }) async {
    final env = await _patchJson(
      '/v1/workouts/$workoutId',
      body: body,
      headers: {'If-Match': '"$version"'},
    );
    return Workout.fromJson(_dataMap(env));
  }

  /// `GET /v1/workouts/{id}` — `data` unwraps to `WorkoutDetail`.
  Future<WorkoutDetail> getWorkout(String workoutId) async {
    final env = await _api.getJson('/v1/workouts/$workoutId');
    return WorkoutDetail.fromJson(_dataMap(env));
  }

  /// `POST /v1/workouts/{id}/sets` — `data` unwraps to `WorkoutSet`.
  Future<WorkoutSet> createWorkoutSet(
    String workoutId,
    Map<String, dynamic> body,
  ) async {
    final env = await _api.postJson('/v1/workouts/$workoutId/sets', body);
    return WorkoutSet.fromJson(_dataMap(env));
  }

  /// `GET /v1/exercises` — `data` unwraps to `List<Exercise>`.
  Future<List<Exercise>> getExercises({
    String? q,
    String? equipment,
    String? difficulty,
    int? limit,
  }) async {
    final env = await _api.getJson(
      '/v1/exercises${_qs({'q': q, 'equipment': equipment, 'difficulty': difficulty, 'limit': limit})}',
    );
    return [for (final j in _dataList(env)) Exercise.fromJson(j)];
  }

  /// `GET /v1/me/entitlement` — `data` unwraps to `EntitlementView`.
  Future<EntitlementView> getMeEntitlement() async {
    final env = await _api.getJson('/v1/me/entitlement');
    return EntitlementView.fromJson(_dataMap(env));
  }

  /// `POST /v1/privacy/consents` — `data` unwraps to `ConsentState`.
  Future<ConsentState> createPrivacyConsent(Map<String, dynamic> body) async {
    final env = await _api.postJson('/v1/privacy/consents', body);
    return ConsentState.fromJson(_dataMap(env));
  }

  /// `GET /v1/privacy/consents` — `data` unwraps to `List<ConsentState>`.
  Future<List<ConsentState>> getPrivacyConsents() async {
    final env = await _api.getJson('/v1/privacy/consents');
    return [for (final j in _dataList(env)) ConsentState.fromJson(j)];
  }

  /// `GET /v1/privacy/export` — no response schema in the spec; returns the raw decoded body.
  Future<Map<String, dynamic>> getPrivacyExport() =>
      _api.getJson('/v1/privacy/export');

  /// `POST /v1/privacy/deletions` — `data` unwraps to `DeletionStatus`.
  Future<DeletionStatus> createPrivacyDeletion(
    Map<String, dynamic> body,
  ) async {
    final env = await _api.postJson('/v1/privacy/deletions', body);
    return DeletionStatus.fromJson(_dataMap(env));
  }

  /// `POST /v1/plans` — `data` unwraps to `Plan`.
  Future<Plan> createPlan(Map<String, dynamic> body) async {
    final env = await _api.postJson('/v1/plans', body);
    return Plan.fromJson(_dataMap(env));
  }

  /// `GET /v1/plans` — `data` unwraps to `List<Plan>`.
  Future<List<Plan>> getPlans() async {
    final env = await _api.getJson('/v1/plans');
    return [for (final j in _dataList(env)) Plan.fromJson(j)];
  }

  /// `GET /v1/plans/{id}` — `data` unwraps to `Plan`.
  Future<Plan> getPlan(String planId) async {
    final env = await _api.getJson('/v1/plans/$planId');
    return Plan.fromJson(_dataMap(env));
  }

  /// `PATCH /v1/plans/{id}` — `data` unwraps to `Plan`.
  /// Sends `If-Match: "<version>"`; a stale write surfaces a 409 [ApiError].
  Future<Plan> patchPlan(
    String planId,
    Map<String, dynamic> body, {
    required int version,
  }) async {
    final env = await _patchJson(
      '/v1/plans/$planId',
      body: body,
      headers: {'If-Match': '"$version"'},
    );
    return Plan.fromJson(_dataMap(env));
  }

  /// `GET /v1/progress` — `data` unwraps to `ProgressSummary`.
  Future<ProgressSummary> getProgress() async {
    final env = await _api.getJson('/v1/progress');
    return ProgressSummary.fromJson(_dataMap(env));
  }

  /// `GET /healthz` — no response schema in the spec; returns the raw decoded body.
  Future<Map<String, dynamic>> getHealthz() => _api.getJson('/healthz');

  // ---------- PATCH/DELETE transport ----------
  //
  // Mirrors RepSenseApi._send/_attempt for the verbs that class cannot
  // send (same approach as CalendarService._sendAuthed): Bearer token,
  // refresh-once-on-401, problem+json into [ApiError].

  /// `PATCH` with the same idempotency policy as [RepSenseApi.postJson]:
  /// supplies `Idempotency-Key` when the caller did not and throws a
  /// typed [ApiError] on any non-2xx.
  Future<Map<String, dynamic>> _patchJson(
    String path, {
    Map<String, dynamic>? body,
    Map<String, String> headers = const {},
  }) => _sendAuthedJson('PATCH', path, body, headers);

  Future<Map<String, dynamic>> _sendAuthedJson(
    String method,
    String path,
    Map<String, dynamic>? body,
    Map<String, String> headers,
  ) async {
    final merged = {'Idempotency-Key': newUuid(), ...headers};
    final res = await _sendAuthed(method, path, body, merged);
    if (!res.ok) throw ApiError.fromProblem(res.status, res.body);
    return res.body;
  }

  Future<ApiResponse> _sendAuthed(
    String method,
    String path,
    Map<String, dynamic>? body,
    Map<String, String> headers,
  ) async {
    final auth = this.auth;
    if (auth == null) {
      throw ApiError(
        status: 0,
        code: 'not_connected',
        message: 'This call requires a signed-in connection.',
      );
    }
    String token;
    try {
      token = await auth.validAccessToken();
    } on AuthException catch (e) {
      throw ApiError(status: 401, code: e.code, message: e.message);
    }
    var res = await _attempt(method, path, body, headers, token);
    if (res.status == 401) {
      try {
        await auth.refresh();
      } on AuthException catch (e) {
        throw ApiError(status: 401, code: e.code, message: e.message);
      }
      res = await _attempt(
        method,
        path,
        body,
        headers,
        auth.session!.accessToken,
      );
    }
    return res;
  }

  Future<ApiResponse> _attempt(
    String method,
    String path,
    Map<String, dynamic>? body,
    Map<String, String> headers,
    String token,
  ) async {
    final http = _http ??= _clientFactory();
    HttpClientRequest req;
    try {
      req = await http.openUrl(method, Uri.parse('${_api.baseUrl}$path'));
    } on SocketException catch (e) {
      throw TransportException(
        'cannot reach API at ${_api.baseUrl}: ${e.message}',
      );
    }
    req.headers.set(HttpHeaders.contentTypeHeader, ContentType.json.value);
    req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    headers.forEach(req.headers.set);
    if (body != null) req.write(jsonEncode(body));
    HttpClientResponse res;
    try {
      res = await req.close().timeout(_api.requestTimeout);
    } on SocketException catch (e) {
      throw TransportException('API request to $path failed: ${e.message}');
    } on TimeoutException {
      throw TransportException('API request to $path timed out');
    } on HttpException catch (e) {
      throw TransportException('API request to $path failed: ${e.message}');
    }
    final String text;
    try {
      text = await utf8.decodeStream(res);
    } on FormatException catch (e) {
      throw TransportException('failed reading API response: ${e.message}');
    }
    Map<String, dynamic> decoded;
    try {
      final raw = text.isEmpty ? null : jsonDecode(text);
      decoded = raw is Map
          ? Map<String, dynamic>.from(raw)
          : <String, dynamic>{'data': raw};
    } on FormatException {
      decoded = <String, dynamic>{};
    }
    return ApiResponse(res.statusCode, decoded);
  }

  Future<void> dispose() async => _http?.close(force: true);
}

/// `Workout` as returned in an endpoint's `data` payload.
class Workout {
  const Workout({
    required this.id,
    required this.ownerId,
    required this.title,
    required this.status,
    required this.startedAt,
    this.endedAt,
    required this.version,
  });

  final String id;
  final String ownerId;
  final String title;

  /// one of: active | paused | completed | abandoned
  final String status;

  /// ISO-8601 date-time as sent by the server.
  final String startedAt;

  /// ISO-8601 date-time as sent by the server.
  final String? endedAt;
  final int version;

  factory Workout.fromJson(Map<String, dynamic> j) => Workout(
    id: j['id'] as String? ?? '',
    ownerId: j['owner_id'] as String? ?? '',
    title: j['title'] as String? ?? '',
    status: j['status'] as String? ?? '',
    startedAt: j['started_at'] as String? ?? '',
    endedAt: j['ended_at'] as String?,
    version: (j['version'] as num?)?.toInt() ?? 0,
  );
}

/// `GET /v1/workouts/{id}` `data` payload — composed response object.
class WorkoutDetail {
  const WorkoutDetail({required this.workout, required this.sets});

  final Workout workout;
  final List<WorkoutSet> sets;

  factory WorkoutDetail.fromJson(Map<String, dynamic> j) => WorkoutDetail(
    workout: Workout.fromJson(j),
    sets: [
      for (final e in (j['sets'] as List? ?? const []))
        if (e is Map) WorkoutSet.fromJson(_asMap(e)),
    ],
  );
}

/// `WorkoutSet` as returned in an endpoint's `data` payload.
class WorkoutSet {
  const WorkoutSet({
    required this.id,
    required this.workoutId,
    required this.exerciseId,
    required this.setIndex,
    required this.reps,
    this.weight,
    required this.unit,
    this.rpe,
    required this.source,
    required this.version,
  });

  final String id;
  final String workoutId;
  final String exerciseId;
  final int setIndex;
  final int reps;
  final double? weight;

  /// one of: kg | lb
  final String unit;
  final double? rpe;

  /// one of: manual | voice | camera
  final String source;
  final int version;

  factory WorkoutSet.fromJson(Map<String, dynamic> j) => WorkoutSet(
    id: j['id'] as String? ?? '',
    workoutId: j['workout_id'] as String? ?? '',
    exerciseId: j['exercise_id'] as String? ?? '',
    setIndex: (j['set_index'] as num?)?.toInt() ?? 0,
    reps: (j['reps'] as num?)?.toInt() ?? 0,
    weight: (j['weight'] as num?)?.toDouble(),
    unit: j['unit'] as String? ?? '',
    rpe: (j['rpe'] as num?)?.toDouble(),
    source: j['source'] as String? ?? '',
    version: (j['version'] as num?)?.toInt() ?? 0,
  );
}

/// `Exercise` as returned in an endpoint's `data` payload.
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

  /// one of: beginner | intermediate | advanced
  final String difficulty;
  final String instructions;

  /// one of: unsupported | research | validated
  final String cameraTrackingStatus;
  final List<ExerciseMuscle> muscles;

  factory Exercise.fromJson(Map<String, dynamic> j) => Exercise(
    id: j['id'] as String? ?? '',
    slug: j['slug'] as String? ?? '',
    name: j['name'] as String? ?? '',
    pattern: j['pattern'] as String? ?? '',
    equipment: [for (final e in (j['equipment'] as List? ?? const [])) '$e'],
    difficulty: j['difficulty'] as String? ?? '',
    instructions: j['instructions'] as String? ?? '',
    cameraTrackingStatus: j['camera_tracking_status'] as String? ?? '',
    muscles: [
      for (final e in (j['muscles'] as List? ?? const []))
        if (e is Map) ExerciseMuscle.fromJson(_asMap(e)),
    ],
  );
}

/// `ExerciseMuscle` as returned in an endpoint's `data` payload.
class ExerciseMuscle {
  const ExerciseMuscle({required this.muscle, required this.role});

  final String muscle;

  /// one of: primary | secondary
  final String role;

  factory ExerciseMuscle.fromJson(Map<String, dynamic> j) => ExerciseMuscle(
    muscle: j['muscle'] as String? ?? '',
    role: j['role'] as String? ?? '',
  );
}

/// `EntitlementView` as returned in an endpoint's `data` payload.
class EntitlementView {
  const EntitlementView({
    required this.tier,
    required this.source,
    this.expiresAt,
    required this.limits,
    required this.used,
    required this.period,
  });

  /// one of: free | pro | elite
  final String tier;
  final String source;
  final String? expiresAt;
  final EntitlementViewLimits limits;
  final EntitlementViewUsed used;
  final String period;

  factory EntitlementView.fromJson(Map<String, dynamic> j) => EntitlementView(
    tier: j['tier'] as String? ?? '',
    source: j['source'] as String? ?? '',
    expiresAt: j['expires_at'] as String?,
    limits: EntitlementViewLimits.fromJson(_asMap(j['limits'])),
    used: EntitlementViewUsed.fromJson(_asMap(j['used'])),
    period: j['period'] as String? ?? '',
  );
}

/// `EntitlementViewLimits` as returned in an endpoint's `data` payload.
class EntitlementViewLimits {
  const EntitlementViewLimits({
    this.voiceSeconds,
    this.coachTextTurns,
    this.foodPhotoRequests,
    this.videoReviewMinutes,
    this.equipmentScans,
  });

  final double? voiceSeconds;
  final double? coachTextTurns;
  final double? foodPhotoRequests;
  final double? videoReviewMinutes;
  final double? equipmentScans;

  factory EntitlementViewLimits.fromJson(Map<String, dynamic> j) =>
      EntitlementViewLimits(
        voiceSeconds: (j['voice_seconds'] as num?)?.toDouble(),
        coachTextTurns: (j['coach_text_turns'] as num?)?.toDouble(),
        foodPhotoRequests: (j['food_photo_requests'] as num?)?.toDouble(),
        videoReviewMinutes: (j['video_review_minutes'] as num?)?.toDouble(),
        equipmentScans: (j['equipment_scans'] as num?)?.toDouble(),
      );
}

/// `EntitlementViewUsed` as returned in an endpoint's `data` payload.
class EntitlementViewUsed {
  const EntitlementViewUsed({
    this.voiceSeconds,
    this.coachTextTurns,
    this.foodPhotoRequests,
    this.videoReviewMinutes,
    this.equipmentScans,
  });

  final double? voiceSeconds;
  final double? coachTextTurns;
  final double? foodPhotoRequests;
  final double? videoReviewMinutes;
  final double? equipmentScans;

  factory EntitlementViewUsed.fromJson(Map<String, dynamic> j) =>
      EntitlementViewUsed(
        voiceSeconds: (j['voice_seconds'] as num?)?.toDouble(),
        coachTextTurns: (j['coach_text_turns'] as num?)?.toDouble(),
        foodPhotoRequests: (j['food_photo_requests'] as num?)?.toDouble(),
        videoReviewMinutes: (j['video_review_minutes'] as num?)?.toDouble(),
        equipmentScans: (j['equipment_scans'] as num?)?.toDouble(),
      );
}

/// `ConsentState` as returned in an endpoint's `data` payload.
class ConsentState {
  const ConsentState({
    required this.purpose,
    required this.granted,
    required this.policyVersion,
    required this.recordedAt,
  });

  /// one of: camera_local | voice_cloud | food_photo_cloud | video_cloud | coach_memory | personalization | analytics | trainer_share | wearable_sync
  final String purpose;
  final bool granted;
  final String policyVersion;

  /// ISO-8601 date-time as sent by the server.
  final String recordedAt;

  factory ConsentState.fromJson(Map<String, dynamic> j) => ConsentState(
    purpose: j['purpose'] as String? ?? '',
    granted: j['granted'] as bool? ?? false,
    policyVersion: j['policy_version'] as String? ?? '',
    recordedAt: j['recorded_at'] as String? ?? '',
  );
}

/// `DeletionStatus` as returned in an endpoint's `data` payload.
class DeletionStatus {
  const DeletionStatus({
    required this.id,
    required this.status,
    required this.requestedAt,
    this.completedAt,
  });

  final String id;

  /// one of: tombstoned | processing | completed | failed
  final String status;

  /// ISO-8601 date-time as sent by the server.
  final String requestedAt;

  /// ISO-8601 date-time as sent by the server.
  final String? completedAt;

  factory DeletionStatus.fromJson(Map<String, dynamic> j) => DeletionStatus(
    id: j['id'] as String? ?? '',
    status: j['status'] as String? ?? '',
    requestedAt: j['requested_at'] as String? ?? '',
    completedAt: j['completed_at'] as String?,
  );
}

/// `Plan` as returned in an endpoint's `data` payload.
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

  /// one of: strength | hypertrophy | endurance | general
  final String? goal;
  final bool archived;
  final int version;
  final List<PlanDay> days;

  factory Plan.fromJson(Map<String, dynamic> j) => Plan(
    id: j['id'] as String? ?? '',
    name: j['name'] as String? ?? '',
    goal: j['goal'] as String?,
    archived: j['archived'] as bool? ?? false,
    version: (j['version'] as num?)?.toInt() ?? 0,
    days: [
      for (final e in (j['days'] as List? ?? const []))
        if (e is Map) PlanDay.fromJson(_asMap(e)),
    ],
  );
}

/// `PlanDay` as returned in an endpoint's `data` payload.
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
  final List<PlanDayExercise> exercises;

  factory PlanDay.fromJson(Map<String, dynamic> j) => PlanDay(
    id: j['id'] as String? ?? '',
    position: (j['position'] as num?)?.toInt() ?? 0,
    name: j['name'] as String? ?? '',
    exercises: [
      for (final e in (j['exercises'] as List? ?? const []))
        if (e is Map) PlanDayExercise.fromJson(_asMap(e)),
    ],
  );
}

/// `PlanDayExercise` as returned in an endpoint's `data` payload.
class PlanDayExercise {
  const PlanDayExercise({
    required this.id,
    required this.exerciseId,
    required this.position,
    required this.targetSets,
    required this.repMin,
    required this.repMax,
    required this.restSeconds,
  });

  final String id;
  final String exerciseId;
  final int position;
  final int targetSets;
  final int repMin;
  final int repMax;
  final int restSeconds;

  factory PlanDayExercise.fromJson(Map<String, dynamic> j) => PlanDayExercise(
    id: j['id'] as String? ?? '',
    exerciseId: j['exercise_id'] as String? ?? '',
    position: (j['position'] as num?)?.toInt() ?? 0,
    targetSets: (j['target_sets'] as num?)?.toInt() ?? 0,
    repMin: (j['rep_min'] as num?)?.toInt() ?? 0,
    repMax: (j['rep_max'] as num?)?.toInt() ?? 0,
    restSeconds: (j['rest_seconds'] as num?)?.toInt() ?? 0,
  );
}

/// `ProgressSummary` as returned in an endpoint's `data` payload.
class ProgressSummary {
  const ProgressSummary({required this.weeklyVolume, required this.records});

  final List<ProgressSummaryWeeklyVolume> weeklyVolume;
  final List<ProgressSummaryRecord> records;

  factory ProgressSummary.fromJson(Map<String, dynamic> j) => ProgressSummary(
    weeklyVolume: [
      for (final e in (j['weekly_volume'] as List? ?? const []))
        if (e is Map) ProgressSummaryWeeklyVolume.fromJson(_asMap(e)),
    ],
    records: [
      for (final e in (j['records'] as List? ?? const []))
        if (e is Map) ProgressSummaryRecord.fromJson(_asMap(e)),
    ],
  );
}

/// `ProgressSummaryWeeklyVolume` as returned in an endpoint's `data` payload.
class ProgressSummaryWeeklyVolume {
  const ProgressSummaryWeeklyVolume({
    required this.weekStart,
    required this.sets,
    required this.volumeKg,
  });

  final String weekStart;
  final int sets;
  final double volumeKg;

  factory ProgressSummaryWeeklyVolume.fromJson(Map<String, dynamic> j) =>
      ProgressSummaryWeeklyVolume(
        weekStart: j['week_start'] as String? ?? '',
        sets: (j['sets'] as num?)?.toInt() ?? 0,
        volumeKg: (j['volume_kg'] as num?)?.toDouble() ?? 0,
      );
}

/// `ProgressSummaryRecord` as returned in an endpoint's `data` payload.
class ProgressSummaryRecord {
  const ProgressSummaryRecord({
    required this.exerciseId,
    required this.bestWeightKg,
    this.bestE1rmKg,
    required this.bestSetVolumeKg,
    required this.achievedAt,
  });

  final String exerciseId;
  final double bestWeightKg;
  final double? bestE1rmKg;
  final double bestSetVolumeKg;
  final String achievedAt;

  factory ProgressSummaryRecord.fromJson(Map<String, dynamic> j) =>
      ProgressSummaryRecord(
        exerciseId: j['exercise_id'] as String? ?? '',
        bestWeightKg: (j['best_weight_kg'] as num?)?.toDouble() ?? 0,
        bestE1rmKg: (j['best_e1rm_kg'] as num?)?.toDouble(),
        bestSetVolumeKg: (j['best_set_volume_kg'] as num?)?.toDouble() ?? 0,
        achievedAt: j['achieved_at'] as String? ?? '',
      );
}
