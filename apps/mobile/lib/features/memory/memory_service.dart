/// F10 — typed access for the personalized AI coaching memory:
/// `GET /v1/me/memory`, `PUT /v1/me/memory/:key` and
/// `DELETE /v1/me/memory/:key` (apps/api/src/routes-memory.ts,
/// packages/contracts/src/memory.ts).
///
/// Every method unwraps the `{data, version, request_id}` envelope into typed
/// models so widgets never touch raw JSON. Writes throw [ApiError] on non-2xx;
/// a 409 carries the server's `current` memory row (full `memOut` payload) on
/// [ApiError.conflictCurrent], and a 403 means personalization consent is not
/// granted — the screen surfaces the server message rather than retrying.
///
/// DELETE note: [RepSenseApi] exposes GET/POST/PUT conveniences only (its
/// transport seam is POST-only), so [deleteMemory] sends the verb itself over
/// the same policy — Bearer token, `Idempotency-Key`, quoted `If-Match`,
/// refresh-once-on-401, problem+json into [ApiError] — exactly as
/// CalendarService does. It needs the session's [AuthClient]; when none is
/// wired [canMutate] is false and the screen disables delete honestly.
/// (Upsert rides `putJson`, which authenticates through [_api] itself.)
///
/// Provenance honesty: the server pins every client write to
/// `user_stated` — `ai_inferred` and `system_derived` rows only ever come
/// from the backend, and `ai_inferred` rows are provisional by contract.
/// The client can never mint them, and the screen badges them accordingly.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/api/repsense_api.dart';
import '../../core/auth/auth.dart';
import '../offline/journal.dart' show newUuid;
import '../offline/sync.dart' show ApiResponse, TransportException;

/// The `MemoryKey` contract regex — lowercase snake, 1–64 chars, starting
/// with a letter.
final RegExp _memoryKeyPattern = RegExp(r'^[a-z][a-z0-9_]{0,63}$');

/// True when [key] satisfies the `MemoryKey` contract; the server validates
/// authoritatively, this just fails fast with a field-level error.
bool isValidMemoryKey(String key) => _memoryKeyPattern.hasMatch(key);

/// Consent purposes a user-stated memory may carry (`MemoryPurpose`
/// contract). `personalization` means the memory may serve every purpose.
abstract final class MemoryPurposes {
  static const personalization = 'personalization';
  static const coaching = 'coaching';
  static const reports = 'reports';
  static const nutrition = 'nutrition';

  static const all = [personalization, coaching, reports, nutrition];
}

/// Provenance values (`MemoryProvenance` contract).
abstract final class MemoryProvenance {
  static const userStated = 'user_stated';
  static const aiInferred = 'ai_inferred';
  static const systemDerived = 'system_derived';
}

/// A `coach_memory` row as `GET /v1/me/memory` returns it (`memOut` in
/// routes-memory.ts).
class CoachMemory {
  const CoachMemory({
    required this.key,
    required this.value,
    required this.provenance,
    required this.confidence,
    required this.provisional,
    required this.consentBasis,
    this.updatedAt,
    required this.version,
  });

  /// `MemoryKey` slug, e.g. `goal`, `preferred_split`.
  final String key;

  /// Free-form jsonb value — anything the row stores. [valueText] renders it
  /// faithfully.
  final Object? value;

  /// `user_stated` | `ai_inferred` | `system_derived`.
  final String provenance;

  /// 0–1; `ai_inferred` rows are always < 1 by DB rule.
  final double confidence;

  /// Server-computed: true exactly when [provenance] is `ai_inferred` — such
  /// rows are never certain and must be confirmed before treated as fact.
  final bool provisional;

  /// `personalization` (all purposes) or a single purpose the row may serve.
  final String consentBasis;
  final DateTime? updatedAt;
  final int version;

  /// Faithful rendering of the jsonb value: strings as-is, other shapes
  /// json-encoded — never a fabricated summary.
  String get valueText {
    final v = value;
    if (v is String) return v;
    if (v == null) return 'null';
    try {
      return jsonEncode(v);
    } on JsonUnsupportedObjectError {
      return '$v';
    }
  }

  factory CoachMemory.fromJson(Map<String, dynamic> j) => CoachMemory(
        key: j['key'] as String? ?? '',
        value: j['value'],
        provenance: j['provenance'] as String? ?? MemoryProvenance.userStated,
        confidence: (j['confidence'] as num?)?.toDouble() ?? 1,
        provisional: j['provisional'] as bool? ??
            j['provenance'] == MemoryProvenance.aiInferred,
        consentBasis:
            j['consent_basis'] as String? ?? MemoryPurposes.personalization,
        updatedAt: DateTime.tryParse(j['updated_at'] as String? ?? ''),
        version: (j['version'] as num?)?.toInt() ?? 0,
      );
}

/// Typed access to the coaching-memory endpoints. Reads and upserts go
/// through [_api]; DELETE uses the private authenticated transport documented
/// at the top of this file.
class MemoryService {
  MemoryService(
    this._api, {
    this.auth,
    HttpClient Function()? clientFactory,
  }) : _clientFactory = clientFactory ?? HttpClient.new;

  final RepSenseApi _api;

  /// Needed only for DELETE (see library doc); reads and upserts go through
  /// [_api] like every other feature service.
  final AuthClient? auth;
  final HttpClient Function() _clientFactory;
  HttpClient? _http;

  /// False when no [AuthClient] was wired — delete then renders disabled with
  /// an honest reason instead of pretending to remove the row.
  bool get canMutate => auth != null;

  /// `GET /v1/me/memory` — every key the coach remembers, ordered by key.
  /// Owner inspection is never consent-gated server-side.
  Future<List<CoachMemory>> fetchMemories() async {
    final body = await _api.getJson('/v1/me/memory');
    return [
      for (final e in (body['data'] as List? ?? const []))
        if (e is Map) CoachMemory.fromJson(Map<String, dynamic>.from(e)),
    ];
  }

  /// `PUT /v1/me/memory/:key` — upsert `{value, consent_basis}`. A new key
  /// sends no `If-Match`; editing an existing row sends
  /// `If-Match: "<expectedVersion>"` (the server 409s without it). The server
  /// pins provenance to `user_stated` on every client write and requires
  /// personalization consent — a 403 surfaces its message as-is.
  Future<CoachMemory> upsert({
    required String key,
    required Object? value,
    String? consentBasis,
    int? expectedVersion,
  }) async {
    final headers = <String, String>{
      if (expectedVersion != null) 'If-Match': '"$expectedVersion"',
    };
    final res = await _api.putJson(
      '/v1/me/memory/$key',
      {
        'value': value,
        'consent_basis': ?consentBasis,
      },
      headers: headers,
    );
    final j = res['data'] is Map
        ? Map<String, dynamic>.from(res['data'] as Map)
        : const <String, dynamic>{};
    return CoachMemory.fromJson(j);
  }

  /// `DELETE /v1/me/memory/:key` — removes the key and its retrieval
  /// eligibility for coaching context. Sends `If-Match: "<version>"` for the
  /// same optimistic-concurrency discipline as the other features; a 404
  /// surfaces as [ApiError].
  Future<void> deleteMemory(CoachMemory memory) async {
    final res = await _sendAuthed(
      'DELETE',
      '/v1/me/memory/${memory.key}',
      null,
      {
        'Idempotency-Key': newUuid(),
        'If-Match': '"${memory.version}"',
      },
    );
    if (!res.ok) throw ApiError.fromProblem(res.status, res.body);
  }

  // ---------- DELETE transport ----------
  //
  // Mirrors RepSenseApi._send/_attempt for the one verb that class cannot
  // send (same approach as CalendarService._sendAuthed). Kept private and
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
        message: 'Editing coach memory requires a signed-in connection.',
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
