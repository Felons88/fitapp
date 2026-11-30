/// F12 — typed access for custom workout routines:
/// `POST /v1/routines`, `GET /v1/routines`, `GET /v1/routines/:id`,
/// `PATCH /v1/routines/:id`, `DELETE /v1/routines/:id` and
/// `POST /v1/routines/:id/copy` (apps/api/src/routes-training.ts).
///
/// Every method unwraps the `{data, version, request_id}` envelope into typed
/// models so widgets never touch raw JSON. Writes throw [ApiError] on non-2xx;
/// a 409 carries the server's `current` routine on [ApiError.conflictCurrent]
/// (routes-training returns the full row, unlike the journal route).
///
/// PATCH/DELETE note: [RepSenseApi] exposes GET/POST/PUT conveniences only,
/// so [updateRoutine] and [deleteRoutine] send their verbs over the same
/// policy — Bearer token, `Idempotency-Key`, quoted `If-Match`,
/// refresh-once-on-401, problem+json into [ApiError] — exactly as
/// JournalService/CalendarService do. They need the session's [AuthClient];
/// when none is wired [canMutate] is false and the screen disables
/// edit/archive honestly.
///
/// List note: `GET /v1/routines` returns non-archived routines only (the
/// route filters `where not archived`), so archiving a routine removes it
/// from the list on the next read — the UI says so on the confirm dialog
/// instead of pretending it stays visible.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/api/repsense_api.dart';
import '../../core/auth/auth.dart';
import '../offline/journal.dart' show newUuid;
import '../offline/sync.dart' show ApiResponse, TransportException;

/// One entry in a routine's ordered exercise list (`routine_exercises` row).
/// [position] is server-assigned (the array index) — clients never send it.
class RoutineExercise {
  const RoutineExercise({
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

  /// Contract bounds: sets 1–20, reps 1–100 with repMax >= repMin,
  /// rest 0–900 seconds.
  final int targetSets;
  final int repMin;
  final int repMax;
  final int restSeconds;

  factory RoutineExercise.fromJson(Map<String, dynamic> j) => RoutineExercise(
        id: j['id'] as String? ?? '',
        exerciseId: j['exercise_id'] as String? ?? '',
        position: (j['position'] as num?)?.toInt() ?? 0,
        targetSets: (j['target_sets'] as num?)?.toInt() ?? 0,
        repMin: (j['rep_min'] as num?)?.toInt() ?? 0,
        repMax: (j['rep_max'] as num?)?.toInt() ?? 0,
        restSeconds: (j['rest_seconds'] as num?)?.toInt() ?? 0,
      );
}

/// A `routines` row plus its ordered exercises (`loadRoutine` in
/// routes-training.ts). [version] drives the quoted `If-Match` on every
/// mutation.
class Routine {
  const Routine({
    required this.id,
    required this.name,
    required this.archived,
    required this.version,
    required this.exercises,
  });

  final String id;
  final String name;
  final bool archived;

  /// Row version for optimistic concurrency (`If-Match: "<version>"`).
  final int version;
  final List<RoutineExercise> exercises;

  factory Routine.fromJson(Map<String, dynamic> j) => Routine(
        id: j['id'] as String? ?? '',
        name: j['name'] as String? ?? 'Unnamed routine',
        archived: j['archived'] as bool? ?? false,
        version: (j['version'] as num?)?.toInt() ?? 0,
        exercises: [
          for (final e in (j['exercises'] as List? ?? const []))
            if (e is Map) RoutineExercise.fromJson(Map<String, dynamic>.from(e)),
        ],
      );
}

/// An exercise entry as the create/patch contracts take it. [id] is required
/// on create (the client supplies a uuid so retries dedupe); on patch it is
/// optional — the server regenerates missing ids while replacing the list.
class RoutineExerciseInput {
  const RoutineExerciseInput({
    this.id,
    required this.exerciseId,
    required this.targetSets,
    required this.repMin,
    required this.repMax,
    required this.restSeconds,
  });

  final String? id;
  final String exerciseId;
  final int targetSets;
  final int repMin;
  final int repMax;
  final int restSeconds;

  Map<String, dynamic> toJson({bool includeId = true}) => {
        if (includeId && id != null) 'id': id,
        'exercise_id': exerciseId,
        'target_sets': targetSets,
        'rep_min': repMin,
        'rep_max': repMax,
        'rest_seconds': restSeconds,
      };
}

/// Typed access to the routine endpoints. Reads, create and copy go through
/// [_api]; PATCH/DELETE use the private authenticated transport documented at
/// the top of this file.
class RoutinesService {
  RoutinesService(
    this._api, {
    this.auth,
    HttpClient Function()? clientFactory,
  }) : _clientFactory = clientFactory ?? HttpClient.new;

  final RepSenseApi _api;

  /// Needed only for PATCH/DELETE (see library doc); reads, create and copy
  /// go through [_api] like every other feature service.
  final AuthClient? auth;
  final HttpClient Function() _clientFactory;
  HttpClient? _http;

  /// False when no [AuthClient] was wired — edit/archive then render
  /// disabled with an honest reason instead of pretending to mutate.
  bool get canMutate => auth != null;

  /// `GET /v1/routines` — newest first, **non-archived only** (server-side
  /// filter). The `{data}` payload is a bare list of routine objects.
  Future<List<Routine>> listRoutines() async {
    final body = await _api.getJson('/v1/routines');
    return [
      for (final r in (body['data'] as List? ?? const []))
        if (r is Map) Routine.fromJson(Map<String, dynamic>.from(r)),
    ];
  }

  /// `GET /v1/routines/:id` — a single routine, used by the 409
  /// reload-latest flow and by any row the list no longer covers.
  Future<Routine> fetchRoutine(String id) async {
    final body = await _api.getJson('/v1/routines/$id');
    final j = body['data'] is Map
        ? Map<String, dynamic>.from(body['data'] as Map)
        : const <String, dynamic>{};
    return Routine.fromJson(j);
  }

  /// `POST /v1/routines` — strict `CreateRoutine` contract body
  /// `{id, name, exercises:[{id, exercise_id, target_sets, rep_min, rep_max,
  /// rest_seconds}]}`. [id] defaults to a fresh uuid so a retried submit
  /// dedupes server-side (`client_operation_id`); each exercise gets its own
  /// uuid for the same reason.
  Future<Routine> createRoutine({
    String? id,
    required String name,
    required List<RoutineExerciseInput> exercises,
  }) async {
    final res = await _api.postJson('/v1/routines', {
      'id': id ?? newUuid(),
      'name': name,
      'exercises': [
        for (final e in exercises)
          RoutineExerciseInput(
            id: e.id ?? newUuid(),
            exerciseId: e.exerciseId,
            targetSets: e.targetSets,
            repMin: e.repMin,
            repMax: e.repMax,
            restSeconds: e.restSeconds,
          ).toJson(),
      ],
    });
    final j = res['data'] is Map
        ? Map<String, dynamic>.from(res['data'] as Map)
        : const <String, dynamic>{};
    return Routine.fromJson(j);
  }

  /// `PATCH /v1/routines/:id` with `If-Match: "<routine.version>"`. Sends
  /// only the fields being changed (the contract requires at least one;
  /// `name`/`archived` coalesce server-side). Passing [exercises] replaces
  /// the whole ordered list — position is the array index.
  ///
  /// A changed-elsewhere write is a visible 409 (with the `current` routine
  /// on [ApiError.conflictCurrent]) rather than a silent clobber.
  Future<Routine> updateRoutine(
    Routine routine, {
    String? name,
    bool? archived,
    List<RoutineExerciseInput>? exercises,
  }) async {
    final body = <String, dynamic>{
      'name': ?name,
      'archived': ?archived,
      if (exercises != null)
        'exercises': [for (final e in exercises) e.toJson()],
    };
    if (body.isEmpty) {
      throw ArgumentError('updateRoutine needs at least one field to send.');
    }
    final res = await _sendAuthed(
      'PATCH',
      '/v1/routines/${routine.id}',
      body,
      {
        'Idempotency-Key': newUuid(),
        'If-Match': '"${routine.version}"',
      },
    );
    if (!res.ok) throw ApiError.fromProblem(res.status, res.body);
    final j = res.body['data'] is Map
        ? Map<String, dynamic>.from(res.body['data'] as Map)
        : const <String, dynamic>{};
    return Routine.fromJson(j);
  }

  /// Archive = `PATCH {archived: true}`. The route's list query filters
  /// archived rows out, so the routine disappears from `GET /v1/routines`
  /// after this succeeds.
  Future<Routine> archiveRoutine(Routine routine) =>
      updateRoutine(routine, archived: true);

  /// `DELETE /v1/routines/:id` with `If-Match: "<routine.version>"`. A
  /// 404/409 surfaces as [ApiError]; the screen reloads server truth after
  /// success.
  Future<void> deleteRoutine(Routine routine) async {
    final res = await _sendAuthed(
      'DELETE',
      '/v1/routines/${routine.id}',
      null,
      {
        'Idempotency-Key': newUuid(),
        'If-Match': '"${routine.version}"',
      },
    );
    if (!res.ok) throw ApiError.fromProblem(res.status, res.body);
  }

  /// `POST /v1/routines/:id/copy` `{id}` — the server names the copy
  /// `'<name> (copy)'` when [name] is omitted and duplicates the exercise
  /// rows in order. A fresh [id] makes a retried copy dedupe server-side.
  Future<Routine> copyRoutine(Routine routine, {String? name}) async {
    final res = await _api.postJson('/v1/routines/${routine.id}/copy', {
      'id': newUuid(),
      'name': ?name,
    });
    final j = res['data'] is Map
        ? Map<String, dynamic>.from(res['data'] as Map)
        : const <String, dynamic>{};
    return Routine.fromJson(j);
  }

  // ---------- PATCH/DELETE transport ----------
  //
  // Mirrors RepSenseApi._send/_attempt for the verbs that class cannot send
  // (same approach as JournalService._sendAuthed). Kept private and narrow:
  // same refresh-once policy, same problem+json decoding, and an auth failure
  // folds into an [ApiError] so callers get one error type.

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
        message: 'Editing routines requires a signed-in connection.',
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
          method, path, body, headers, auth.session!.accessToken);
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
          'cannot reach API at ${_api.baseUrl}: ${e.message}');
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
