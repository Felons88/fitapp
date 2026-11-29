/// F18 — typed access for the workout calendar:
/// `GET /v1/calendar?month=YYYY-MM`, `POST /v1/calendar/schedule`,
/// `PATCH /v1/calendar/:id` and `DELETE /v1/calendar/:id`
/// (apps/api/src/routes-calendar.ts, packages/contracts/src/calendar.ts).
///
/// Every method unwraps the `{data, version, request_id}` envelope into typed
/// models so widgets never touch raw JSON. Writes throw [ApiError] on non-2xx;
/// a 409 carries the server's `current` row on [ApiError.conflictCurrent].
///
/// PATCH/DELETE note: [RepSenseApi] exposes GET/POST/PUT conveniences only
/// (its transport seam is POST-only), so [patchEntry] and [deleteEntry] send
/// their verbs over the same policy — Bearer token, `Idempotency-Key`, quoted
/// `If-Match`, refresh-once-on-401, problem+json into [ApiError] — exactly as
/// PhotosService does for DELETE. They need the session's [AuthClient]; when
/// none is wired [canMutate] is false and the screen disables mutation
/// actions honestly instead of pretending to edit.
///
/// Honesty note: scheduled entries are planning metadata only — streaks and
/// analytics read `workout_sessions`, so nothing here counts until it is
/// linked to a real workout (server-side rule in routes-calendar.ts).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/api/repsense_api.dart';
import '../../core/auth/auth.dart';
import '../offline/journal.dart' show newUuid;
import '../offline/sync.dart' show ApiResponse, TransportException;

/// A `scheduled_sessions` row as `GET /v1/calendar` returns it (`entryOut` in
/// routes-calendar.ts). `localDate` is the contract `DateOnly` `YYYY-MM-DD`
/// in the owner's timezone — the server never shifts it.
class ScheduledEntry {
  const ScheduledEntry({
    required this.id,
    required this.ownerId,
    this.planId,
    this.workoutSessionId,
    required this.localDate,
    required this.title,
    required this.status,
    this.reminderMinutesBefore,
    required this.version,
  });

  final String id;
  final String ownerId;
  final String? planId;

  /// Set when the entry was completed against a real `workout_sessions` row.
  final String? workoutSessionId;

  /// `YYYY-MM-DD` (contract `DateOnly`).
  final String localDate;
  final String title;

  /// `planned` | `completed` | `skipped` | `rescheduled`.
  final String status;
  final int? reminderMinutesBefore;

  /// Row version for optimistic concurrency (`If-Match: "<version>"`).
  final int version;

  /// Server-side rule: only `planned` entries accept PATCH/DELETE; every
  /// other status is immutable and its actions render disabled.
  bool get isPlanned => status == 'planned';

  DateTime? get date => DateTime.tryParse(localDate);

  factory ScheduledEntry.fromJson(Map<String, dynamic> j) => ScheduledEntry(
        id: j['id'] as String? ?? '',
        ownerId: j['owner_id'] as String? ?? '',
        planId: j['plan_id'] as String?,
        workoutSessionId: j['workout_session_id'] as String?,
        localDate: j['local_date'] as String? ?? '',
        title: j['title'] as String? ?? 'Scheduled session',
        status: j['status'] as String? ?? 'planned',
        reminderMinutesBefore: (j['reminder_minutes_before'] as num?)?.toInt(),
        version: (j['version'] as num?)?.toInt() ?? 0,
      );
}

/// A `workout_sessions` row as embedded in the month payload (`workoutOut` in
/// routes-calendar.ts) — the actually-trained sessions shown alongside the
/// plan so the calendar never implies a planned day was trained.
class CalendarWorkout {
  const CalendarWorkout({
    required this.id,
    required this.ownerId,
    required this.title,
    required this.status,
    this.startedAt,
    this.endedAt,
    required this.version,
  });

  final String id;
  final String ownerId;
  final String title;

  /// `active` | `paused` | `completed` | `abandoned`.
  final String status;

  /// Parsed ISO instants; null when unparseable or absent (`ended_at`).
  final DateTime? startedAt;
  final DateTime? endedAt;
  final int version;

  /// Local calendar day (`YYYY-MM-DD`) this workout's `started_at` falls on —
  /// used to pin the marker onto a month-grid cell.
  String? get localDateKey {
    final s = startedAt?.toLocal();
    if (s == null) return null;
    return '${s.year.toString().padLeft(4, '0')}-'
        '${s.month.toString().padLeft(2, '0')}-'
        '${s.day.toString().padLeft(2, '0')}';
  }

  factory CalendarWorkout.fromJson(Map<String, dynamic> j) => CalendarWorkout(
        id: j['id'] as String? ?? '',
        ownerId: j['owner_id'] as String? ?? '',
        title: j['title'] as String? ?? 'Workout',
        status: j['status'] as String? ?? 'completed',
        startedAt: DateTime.tryParse(j['started_at'] as String? ?? ''),
        endedAt: DateTime.tryParse(j['ended_at'] as String? ?? ''),
        version: (j['version'] as num?)?.toInt() ?? 0,
      );
}

/// The `GET /v1/calendar` month payload (`CalendarMonth` contract):
/// `{month: 'YYYY-MM', scheduled: [...], workouts: [...]}`.
class CalendarMonth {
  const CalendarMonth({
    required this.month,
    required this.scheduled,
    required this.workouts,
  });

  /// Echo of the requested `YYYY-MM` window.
  final String month;
  final List<ScheduledEntry> scheduled;
  final List<CalendarWorkout> workouts;

  /// Scheduled entries whose `local_date` equals [dateKey] (`YYYY-MM-DD`).
  List<ScheduledEntry> scheduledOn(String dateKey) =>
      [for (final e in scheduled) if (e.localDate == dateKey) e];

  /// Workouts whose local `started_at` day equals [dateKey].
  List<CalendarWorkout> workoutsOn(String dateKey) =>
      [for (final w in workouts) if (w.localDateKey == dateKey) w];
}

/// Statuses a `planned` entry may transition to (`ScheduledTransition`).
abstract final class ScheduledTransitions {
  static const completed = 'completed';
  static const skipped = 'skipped';
  static const rescheduled = 'rescheduled';
}

/// Typed access to the calendar endpoints. Reads and the schedule write go
/// through [_api]; PATCH/DELETE use the private authenticated transport
/// documented at the top of this file.
class CalendarService {
  CalendarService(
    this._api, {
    this.auth,
    HttpClient Function()? clientFactory,
  }) : _clientFactory = clientFactory ?? HttpClient.new;

  final RepSenseApi _api;

  /// Needed only for PATCH/DELETE (see library doc); reads and scheduling go
  /// through [_api] like every other feature service.
  final AuthClient? auth;
  final HttpClient Function() _clientFactory;
  HttpClient? _http;

  /// False when no [AuthClient] was wired — skip/reschedule/complete/delete
  /// then render disabled with an honest reason instead of doing nothing.
  bool get canMutate => auth != null;

  /// `GET /v1/calendar?month=YYYY-MM` — scheduled entries plus the month's
  /// real workouts in one payload. [month] must match `^\d{4}-\d{2}$`
  /// (contract `MonthParam`).
  Future<CalendarMonth> fetchMonth(String month) async {
    final body = await _api.getJson('/v1/calendar?month=$month');
    final j = body['data'] is Map
        ? Map<String, dynamic>.from(body['data'] as Map)
        : const <String, dynamic>{};
    return CalendarMonth(
      month: j['month'] as String? ?? month,
      scheduled: [
        for (final e in (j['scheduled'] as List? ?? const []))
          if (e is Map) ScheduledEntry.fromJson(Map<String, dynamic>.from(e)),
      ],
      workouts: [
        for (final e in (j['workouts'] as List? ?? const []))
          if (e is Map) CalendarWorkout.fromJson(Map<String, dynamic>.from(e)),
      ],
    );
  }

  /// `POST /v1/calendar/schedule` — strict contract body `{id, plan_id?,
  /// local_date, title, reminder_minutes_before?}`; [localDate] is
  /// `YYYY-MM-DD` and [title] is trimmed to 1–120 chars server-side. The
  /// server dedupes retries by `Idempotency-Key` (added by `postJson`) and by
  /// `client_operation_id` = that same key.
  Future<ScheduledEntry> schedule({
    String? id,
    String? planId,
    required String localDate,
    required String title,
    int? reminderMinutesBefore,
  }) async {
    final body = await _api.postJson('/v1/calendar/schedule', {
      'id': id ?? newUuid(),
      'plan_id': ?planId,
      'local_date': localDate,
      'title': title,
      'reminder_minutes_before': ?reminderMinutesBefore,
    });
    final j = body['data'] is Map
        ? Map<String, dynamic>.from(body['data'] as Map)
        : const <String, dynamic>{};
    return ScheduledEntry.fromJson(j);
  }

  /// `PATCH /v1/calendar/:id` with `If-Match: "<entry.version>"` — the caller
  /// shows the row version it decided to edit, so a changed-elsewhere write
  /// is a visible 409 (with `current` on [ApiError.conflictCurrent]) rather
  /// than a silent clobber. Only non-null fields are sent, matching the
  /// strict `PatchScheduledSession` contract; the server only accepts
  /// transitions out of `planned`.
  ///
  /// Server rules (routes-calendar.ts): `completed` requires
  /// [workoutSessionId] pointing at a real, visible workout; `rescheduled`
  /// requires [localDate] and updates the same row — never a duplicate.
  Future<ScheduledEntry> patchEntry(
    ScheduledEntry entry, {
    String? title,
    String? localDate,
    int? reminderMinutesBefore,
    String? status,
    String? workoutSessionId,
  }) async {
    final patch = <String, dynamic>{
      'title': ?title,
      'local_date': ?localDate,
      'reminder_minutes_before': ?reminderMinutesBefore,
      'status': ?status,
      'workout_session_id': ?workoutSessionId,
    };
    if (patch.isEmpty) {
      throw ApiError(
        status: 0,
        code: 'validation_failed',
        message: 'At least one field is required to update a scheduled entry.',
      );
    }
    final res = await _sendAuthed(
      'PATCH',
      '/v1/calendar/${entry.id}',
      patch,
      {
        'Idempotency-Key': newUuid(),
        'If-Match': '"${entry.version}"',
      },
    );
    if (!res.ok) throw ApiError.fromProblem(res.status, res.body);
    final j = res.body['data'] is Map
        ? Map<String, dynamic>.from(res.body['data'] as Map)
        : const <String, dynamic>{};
    return ScheduledEntry.fromJson(j);
  }

  /// `DELETE /v1/calendar/:id` with `If-Match: "<entry.version>"` — planned
  /// entries only. A 404/409 surfaces as [ApiError]; the screen reloads
  /// server truth after success.
  Future<void> deleteEntry(ScheduledEntry entry) async {
    final res = await _sendAuthed(
      'DELETE',
      '/v1/calendar/${entry.id}',
      null,
      {
        'Idempotency-Key': newUuid(),
        'If-Match': '"${entry.version}"',
      },
    );
    if (!res.ok) throw ApiError.fromProblem(res.status, res.body);
  }

  // ---------- PATCH/DELETE transport ----------
  //
  // Mirrors RepSenseApi._send/_attempt for the two verbs that class cannot
  // send (same approach as PhotosService._sendDelete). Kept private and
  // narrow: same refresh-once policy, same problem+json decoding, and an auth
  // failure folds into an [ApiError] so callers get one error type.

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
        message: 'Editing the calendar requires a signed-in connection.',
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
