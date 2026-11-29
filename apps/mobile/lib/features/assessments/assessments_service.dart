/// F30 — fitness assessments: typed access for
/// `GET /v1/assessments/protocols`, `GET /v1/assessments[?protocol=]`,
/// `POST /v1/assessments`, `GET /v1/assessments/:protocol/compare` and
/// `DELETE /v1/assessments/:id` (apps/api/src/routes-assessments.ts).
///
/// The protocol catalog is the server's fixed list — this client never
/// invents protocols, never compares across protocols (the server only
/// ever compares within one), and surfaces the compare `caveat` verbatim.
/// `GET .../compare` 404s when a protocol has no results; the screen maps
/// that to an honest empty state rather than an error.
///
/// Every method unwraps the `{data, version, request_id}` envelope into
/// typed models so widgets never touch raw JSON. Writes throw [ApiError]
/// on non-2xx.
///
/// DELETE note: [RepSenseApi] exposes GET/POST/PUT conveniences only (its
/// transport seam is POST-only), so [deleteResult] sends the DELETE itself
/// over the same policy — Bearer token, `Idempotency-Key`, refresh-once-on-401,
/// problem+json into [ApiError] — exactly as JournalService/PhotosService do.
/// It needs the session's [AuthClient]; when none is wired [canDelete] is
/// false and the screen hides the action honestly.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/api/repsense_api.dart';
import '../../core/auth/auth.dart';
import '../offline/journal.dart' show newUuid;
import '../offline/sync.dart' show ApiResponse, TransportException;

/// One approved benchmark protocol from the server's fixed catalog
/// (`PROTOCOLS` in packages/domain/src/assessments.ts). `metric` is the
/// display unit (`reps` | `seconds` | `cm`); `direction` decides whether a
/// higher or lower number is an improvement.
class AssessmentProtocol {
  const AssessmentProtocol({
    required this.code,
    required this.name,
    required this.metric,
    required this.direction,
    required this.min,
    required this.max,
    required this.instructions,
  });

  final String code;
  final String name;

  /// `reps` | `seconds` | `cm`.
  final String metric;

  /// `higher` | `lower` — which direction counts as improvement.
  final String direction;
  final double min;
  final double max;
  final String instructions;

  String get rangeLabel =>
      '${_fmt(min)}–${_fmt(max)} $metric, $_directionLabel is better';

  String get _directionLabel => direction == 'higher' ? 'higher' : 'lower';

  static String _fmt(double v) =>
      v == v.roundToDouble() ? '${v.toInt()}' : v.toStringAsFixed(1);

  factory AssessmentProtocol.fromJson(Map<String, dynamic> j) =>
      AssessmentProtocol(
        code: j['code'] as String? ?? '',
        name: j['name'] as String? ?? '',
        metric: j['metric'] as String? ?? 'reps',
        direction: j['direction'] as String? ?? 'higher',
        min: (j['min'] as num?)?.toDouble() ?? 0,
        max: (j['max'] as num?)?.toDouble() ?? 0,
        instructions: j['instructions'] as String? ?? '',
      );
}

/// An `assessment_results` row as `rowOut` returns it:
/// `{id, protocol, value, metric, conditions, local_date, created_at, version}`.
class AssessmentResult {
  const AssessmentResult({
    required this.id,
    required this.protocol,
    required this.value,
    required this.metric,
    this.fatigued = false,
    this.notes,
    required this.localDate,
    this.createdAt,
    required this.version,
  });

  final String id;
  final String protocol;
  final double value;

  /// Server-stamped metric for this row (`reps` | `seconds` | `cm`).
  final String metric;

  /// `conditions.fatigued` — recorded while fatigued; weakens comparisons.
  final bool fatigued;

  /// `conditions.notes`.
  final String? notes;

  /// `YYYY-MM-DD` (contract `local_date`).
  final String localDate;

  /// Parsed ISO instant; null when unparseable or absent.
  final DateTime? createdAt;
  final int version;

  factory AssessmentResult.fromJson(Map<String, dynamic> j) {
    final conds =
        j['conditions'] is Map ? Map<String, dynamic>.from(j['conditions'] as Map) : const <String, dynamic>{};
    return AssessmentResult(
      id: j['id'] as String? ?? '',
      protocol: j['protocol'] as String? ?? '',
      value: (j['value'] as num?)?.toDouble() ?? 0,
      metric: j['metric'] as String? ?? 'reps',
      fatigued: conds['fatigued'] as bool? ?? false,
      notes: conds['notes'] as String?,
      localDate: j['local_date'] as String? ?? '',
      createdAt: DateTime.tryParse(j['created_at'] as String? ?? ''),
      version: (j['version'] as num?)?.toInt() ?? 0,
    );
  }
}

/// The `compare()` domain output for one protocol (`GET
/// /v1/assessments/:protocol/compare` → `data`). Only the two non-error
/// statuses reach the client — `invalid` (no results / unknown protocol)
/// arrives as a 404 [ApiError].
class AssessmentComparison {
  const AssessmentComparison._({
    required this.status,
    required this.protocol,
    this.value,
    this.latest,
    this.previous,
    this.delta,
    this.improved,
    this.caveat,
  });

  /// `baseline` (one result so far) | `compared` (latest vs previous).
  final String status;
  final String protocol;

  /// Baseline value when [status] is `baseline`.
  final double? value;

  /// Compared fields when [status] is `compared`.
  final double? latest;
  final double? previous;
  final double? delta;

  /// Direction-aware verdict computed server-side.
  final bool? improved;

  /// Server caveat (e.g. a fatigued recording weakening the comparison);
  /// rendered verbatim, never reworded.
  final String? caveat;

  bool get isBaseline => status == 'baseline';
  bool get isCompared => status == 'compared';

  factory AssessmentComparison.fromJson(Map<String, dynamic> j) =>
      AssessmentComparison._(
        status: j['status'] as String? ?? '',
        protocol: j['protocol'] as String? ?? '',
        value: (j['value'] as num?)?.toDouble(),
        latest: (j['latest'] as num?)?.toDouble(),
        previous: (j['previous'] as num?)?.toDouble(),
        delta: (j['delta'] as num?)?.toDouble(),
        improved: j['improved'] as bool?,
        caveat: j['caveat'] as String?,
      );
}

/// Typed access to the assessment endpoints. Reads and create go through
/// [_api]; DELETE uses the private authenticated transport documented at
/// the top of this file.
class AssessmentsService {
  AssessmentsService(
    this._api, {
    this.auth,
    HttpClient Function()? clientFactory,
  }) : _clientFactory = clientFactory ?? HttpClient.new;

  final RepSenseApi _api;

  /// Needed only for DELETE (see library doc); reads and the record POST go
  /// through [_api] like every other feature service.
  final AuthClient? auth;
  final HttpClient Function() _clientFactory;
  HttpClient? _http;

  /// False when no [AuthClient] was wired — delete then stays hidden with an
  /// honest reason instead of pretending to mutate.
  bool get canDelete => auth != null;

  /// `GET /v1/assessments/protocols` — the fixed catalog; `data.protocols`.
  Future<List<AssessmentProtocol>> fetchProtocols() async {
    final body = await _api.getJson('/v1/assessments/protocols');
    final j = body['data'] is Map
        ? Map<String, dynamic>.from(body['data'] as Map)
        : const <String, dynamic>{};
    return [
      for (final p in (j['protocols'] as List? ?? const []))
        if (p is Map)
          AssessmentProtocol.fromJson(Map<String, dynamic>.from(p)),
    ];
  }

  /// `GET /v1/assessments[?protocol=]` — the caller's recorded results,
  /// oldest first (server ordering: `local_date, created_at`).
  Future<List<AssessmentResult>> fetchResults({String? protocol}) async {
    final body = await _api.getJson(
        '/v1/assessments${protocol == null ? '' : '?protocol=$protocol'}');
    final j = body['data'] is Map
        ? Map<String, dynamic>.from(body['data'] as Map)
        : const <String, dynamic>{};
    return [
      for (final r in (j['results'] as List? ?? const []))
        if (r is Map)
          AssessmentResult.fromJson(Map<String, dynamic>.from(r)),
    ];
  }

  /// `POST /v1/assessments` — strict contract body `{id, protocol, value,
  /// local_date, conditions?}`; [localDate] is `YYYY-MM-DD`. [id] defaults to
  /// a fresh uuid and `postJson` supplies the `Idempotency-Key` (stored as
  /// `client_operation_id`), so a retried submit dedupes server-side.
  /// Range validation is server-side — a 422 surfaces verbatim.
  Future<AssessmentResult> recordResult({
    String? id,
    required String protocol,
    required double value,
    required String localDate,
    bool fatigued = false,
    String? notes,
  }) async {
    final res = await _api.postJson('/v1/assessments', {
      'id': id ?? newUuid(),
      'protocol': protocol,
      'value': value,
      'local_date': localDate,
      'conditions': {
        'fatigued': fatigued,
        if (notes != null && notes.trim().isNotEmpty)
          'notes': notes.trim(),
      },
    });
    final j = res['data'] is Map
        ? Map<String, dynamic>.from(res['data'] as Map)
        : const <String, dynamic>{};
    return AssessmentResult.fromJson(j);
  }

  /// `GET /v1/assessments/:protocol/compare` — throws [ApiError] 404 when the
  /// protocol has no results yet (screen renders the empty state).
  Future<AssessmentComparison> fetchCompare(String protocol) async {
    final body = await _api.getJson('/v1/assessments/$protocol/compare');
    final j = body['data'] is Map
        ? Map<String, dynamic>.from(body['data'] as Map)
        : const <String, dynamic>{};
    return AssessmentComparison.fromJson(j);
  }

  /// `DELETE /v1/assessments/:id` — the route does not take `If-Match`, so
  /// only the `Idempotency-Key` rides along. A 404 surfaces as [ApiError];
  /// the screen reloads server truth after success.
  Future<void> deleteResult(AssessmentResult result) async {
    final res = await _sendAuthed(
      'DELETE',
      '/v1/assessments/${result.id}',
      null,
      {'Idempotency-Key': newUuid()},
    );
    if (!res.ok) throw ApiError.fromProblem(res.status, res.body);
  }

  // ---------- DELETE transport ----------
  //
  // Mirrors JournalService._sendAuthed/_attempt for the verb RepSenseApi
  // cannot send. Kept private and narrow: same refresh-once-on-401 policy,
  // same problem+json decoding, and a missing session folds into an
  // [ApiError] so callers get one error type.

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
        message: 'Deleting results requires a signed-in connection.',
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
