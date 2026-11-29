/// Real HTTP transport for the RepSense API (local default base:
/// `http://127.0.0.1:3000`).
///
/// Implements the offline [ApiTransport] seam: the [SyncEngine] supplies
/// `Idempotency-Key` (= op id) and `If-Match` in the `headers` map; this class
/// injects `Authorization` and owns the 401 → refresh → retry-once policy.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../features/offline/journal.dart' show newUuid;
import '../../features/offline/sync.dart';
import '../auth/auth_client.dart';

/// Typed API error parsed from an `application/problem+json` body of the form
/// `{code, message, field_errors}` (plus `current` on 409).
class ApiError implements Exception {
  ApiError({
    required this.status,
    required this.code,
    required this.message,
    this.fieldErrors = const {},
    this.conflictCurrent,
  });

  final int status;
  final String code;
  final String message;

  /// `field_errors` flattened to `field -> "reason, reason"`.
  final Map<String, String> fieldErrors;

  /// The server's `current` resource from a 409 problem response — the
  /// server-authoritative state for last-write-wins resolution.
  final Map<String, dynamic>? conflictCurrent;

  factory ApiError.fromProblem(int status, Map<String, dynamic> body) {
    final fields = <String, String>{};
    final raw = body['field_errors'];
    if (raw is Map) {
      raw.forEach((k, v) {
        fields[k.toString()] = v is List ? v.join(', ') : '$v';
      });
    }
    final current = body['current'];
    return ApiError(
      status: status,
      code: body['code'] as String? ?? 'http_$status',
      message: body['message'] as String? ?? 'Request failed (HTTP $status).',
      fieldErrors: Map.unmodifiable(fields),
      conflictCurrent:
          current is Map ? Map<String, dynamic>.from(current) : null,
    );
  }

  @override
  String toString() => 'ApiError($status $code): $message';
}

/// [ApiTransport] over `dart:io` HttpClient. Attaches
/// `Authorization: Bearer <token>` plus every caller-supplied header
/// (`Idempotency-Key`, `If-Match`), auto-refreshes once on 401 and retries
/// exactly once, and surfaces network failures as [TransportException] so the
/// engine can apply bounded backoff.
class RepSenseApi implements ApiTransport {
  RepSenseApi({
    required this.baseUrl,
    required this._auth,
    HttpClient Function()? clientFactory,
    this.requestTimeout = const Duration(seconds: 15),
  }) : _clientFactory = clientFactory ?? HttpClient.new;

  /// API base URL; paths from the journal append directly, e.g.
  /// `/v1/workouts/<id>/sets`.
  final String baseUrl;
  final Duration requestTimeout;

  final AuthClient _auth;
  final HttpClient Function() _clientFactory;
  HttpClient? _http;

  /// Journal-replay seam for [SyncEngine]. Returns an [ApiResponse] for ANY
  /// status received — the engine owns retry/conflict policy. An auth failure
  /// folds into a synthetic 401 so the drain halts `auth_denied` instead of
  /// burning retry attempts.
  @override
  Future<ApiResponse> post(
    String path,
    Map<String, dynamic> body,
    Map<String, String> headers,
  ) =>
      _send('POST', path, body, headers);

  /// Read-side convenience (additive alongside [postJson]): sends a GET with
  /// the same auth/refresh-once policy and throws a typed [ApiError] on any
  /// non-2xx. The `{data, version, request_id}` envelope is returned whole —
  /// feature services unwrap `data`.
  Future<Map<String, dynamic>> getJson(
    String path, {
    Map<String, String> headers = const {},
  }) async {
    final res = await _send('GET', path, null, headers);
    if (!res.ok) throw ApiError.fromProblem(res.status, res.body);
    return res.body;
  }

  /// Convenience for feature code outside the journal: supplies an
  /// `Idempotency-Key` when the caller didn't, then throws a typed [ApiError]
  /// on any non-2xx (check [ApiError.conflictCurrent] for 409).
  Future<Map<String, dynamic>> postJson(
    String path,
    Map<String, dynamic> body, {
    Map<String, String> headers = const {},
  }) async {
    final merged = {'Idempotency-Key': newUuid(), ...headers};
    final res = await _send('POST', path, body, merged);
    if (!res.ok) throw ApiError.fromProblem(res.status, res.body);
    return res.body;
  }

  /// Full-replace convenience for optimistic-concurrency resources (e.g.
  /// `PUT /v1/notifications/preferences`): supplies an `Idempotency-Key` when
  /// the caller didn't, passes a caller-supplied `If-Match` through `headers`,
  /// and throws a typed [ApiError] on any non-2xx — a 409 surfaces the
  /// server's `current` on [ApiError.conflictCurrent] for the reload-latest
  /// path.
  Future<Map<String, dynamic>> putJson(
    String path,
    Map<String, dynamic> body, {
    Map<String, String> headers = const {},
  }) async {
    final merged = {'Idempotency-Key': newUuid(), ...headers};
    final res = await _send('PUT', path, body, merged);
    if (!res.ok) throw ApiError.fromProblem(res.status, res.body);
    return res.body;
  }

  /// Refresh-before-expiry via [AuthClient.validAccessToken], send, then on
  /// 401 refresh once and retry once. A persistent 401 returns the response
  /// (transport seam) so the engine halts `auth_denied`; [getJson]/[postJson]
  /// turn it into a typed [ApiError] — either way it fails clearly.
  Future<ApiResponse> _send(
    String method,
    String path,
    Map<String, dynamic>? body,
    Map<String, String> headers,
  ) async {
    String token;
    try {
      token = await _auth.validAccessToken();
    } on AuthException catch (e) {
      return ApiResponse(401, {'code': e.code, 'message': e.message});
    }
    var res = await _attempt(method, path, body, headers, token);
    if (res.status == 401) {
      try {
        await _auth.refresh();
      } on AuthException catch (e) {
        return ApiResponse(401, {'code': e.code, 'message': e.message});
      }
      res =
          await _attempt(method, path, body, headers, _auth.session!.accessToken);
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
      req = await http.openUrl(method, Uri.parse('$baseUrl$path'));
    } on SocketException catch (e) {
      throw TransportException('cannot reach API at $baseUrl: ${e.message}');
    }
    req.headers.set(HttpHeaders.contentTypeHeader, ContentType.json.value);
    req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    headers.forEach(req.headers.set);
    if (body != null) req.write(jsonEncode(body));
    HttpClientResponse res;
    try {
      res = await req.close().timeout(requestTimeout);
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
