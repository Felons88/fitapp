/// F45 — typed access for the private AI fitness journal:
/// `POST /v1/journal`, `GET /v1/journal?limit&offset`, `GET /v1/journal/:id`,
/// `PATCH /v1/journal/:id` and `DELETE /v1/journal/:id`
/// (apps/api/src/routes-journal.ts).
///
/// Every method unwraps the `{data, version, request_id}` envelope into typed
/// models so widgets never touch raw JSON. Writes throw [ApiError] on non-2xx;
/// a 409 carries the server's `current` version on [ApiError.conflictCurrent]
/// (`{'current': <int>}` — the journal route returns the version number, not
/// the row, so the reload-latest path refetches the entry by id).
///
/// PATCH/DELETE note: [RepSenseApi] exposes GET/POST/PUT conveniences only
/// (its transport seam is POST-only), so [patchEntry] and [deleteEntry] send
/// their verbs over the same policy — Bearer token, `Idempotency-Key`, quoted
/// `If-Match`, refresh-once-on-401, problem+json into [ApiError] — exactly as
/// CalendarService does. They need the session's [AuthClient]; when none is
/// wired [canMutate] is false and the screen disables edit/delete honestly.
///
/// Honesty note: `ai_summary` is always null in this environment — there is
/// no consented, labeled summarizer wired (routes-journal.ts keeps the field
/// null rather than stamping a fake one). Screens show 'AI summary
/// unavailable' and must never invent a summary.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/api/repsense_api.dart';
import '../../core/auth/auth.dart';
import '../offline/journal.dart' show newUuid;
import '../offline/sync.dart' show ApiResponse, TransportException;

/// The kinds `entry_kind` accepts (`CreateEntry` contract).
abstract final class JournalEntryKinds {
  static const written = 'written';
  static const dictated = 'dictated';
}

/// A `journal_entries` row as the journal routes return it (`rowOut` in
/// routes-journal.ts). `localDate` is the contract `YYYY-MM-DD` in the
/// owner's timezone — the server never shifts it.
class JournalEntry {
  const JournalEntry({
    required this.id,
    required this.localDate,
    required this.body,
    required this.entryKind,
    this.aiSummary,
    this.aiSummarySource,
    this.createdAt,
    this.updatedAt,
    required this.version,
  });

  final String id;

  /// `YYYY-MM-DD` (contract `DateOnly`).
  final String localDate;
  final String body;

  /// `written` | `dictated`.
  final String entryKind;

  /// Always null until a consented summarizer exists — display honestly.
  final String? aiSummary;
  final String? aiSummarySource;

  /// Parsed ISO instants; null when unparseable or absent.
  final DateTime? createdAt;
  final DateTime? updatedAt;

  /// Row version for optimistic concurrency (`If-Match: "<version>"`).
  final int version;

  DateTime? get date => DateTime.tryParse(localDate);

  factory JournalEntry.fromJson(Map<String, dynamic> j) => JournalEntry(
        id: j['id'] as String? ?? '',
        localDate: j['local_date'] as String? ?? '',
        body: j['body'] as String? ?? '',
        entryKind: j['entry_kind'] as String? ?? JournalEntryKinds.written,
        aiSummary: j['ai_summary'] as String?,
        aiSummarySource: j['ai_summary_source'] as String?,
        createdAt: DateTime.tryParse(j['created_at'] as String? ?? ''),
        updatedAt: DateTime.tryParse(j['updated_at'] as String? ?? ''),
        version: (j['version'] as num?)?.toInt() ?? 0,
      );
}

/// Typed access to the journal endpoints. Reads and create go through [_api];
/// PATCH/DELETE use the private authenticated transport documented at the top
/// of this file.
class JournalService {
  JournalService(
    this._api, {
    this.auth,
    HttpClient Function()? clientFactory,
  }) : _clientFactory = clientFactory ?? HttpClient.new;

  final RepSenseApi _api;

  /// Needed only for PATCH/DELETE (see library doc); reads and create go
  /// through [_api] like every other feature service.
  final AuthClient? auth;
  final HttpClient Function() _clientFactory;
  HttpClient? _http;

  /// False when no [AuthClient] was wired — edit/delete then render disabled
  /// with an honest reason instead of pretending to mutate.
  bool get canMutate => auth != null;

  /// `GET /v1/journal?limit&offset` — newest first (server ordering:
  /// `local_date desc, created_at desc`).
  Future<List<JournalEntry>> listEntries({
    int limit = 50,
    int offset = 0,
  }) async {
    final body =
        await _api.getJson('/v1/journal?limit=$limit&offset=$offset');
    final j = body['data'] is Map
        ? Map<String, dynamic>.from(body['data'] as Map)
        : const <String, dynamic>{};
    return [
      for (final e in (j['entries'] as List? ?? const []))
        if (e is Map) JournalEntry.fromJson(Map<String, dynamic>.from(e)),
    ];
  }

  /// `GET /v1/journal/:id` — a single entry, used by the 409 reload-latest
  /// flow (the conflict payload only carries the version, not the row).
  Future<JournalEntry> fetchEntry(String id) async {
    final body = await _api.getJson('/v1/journal/$id');
    final j = body['data'] is Map
        ? Map<String, dynamic>.from(body['data'] as Map)
        : const <String, dynamic>{};
    return JournalEntry.fromJson(j);
  }

  /// `POST /v1/journal` — strict contract body
  /// `{id, local_date, body, entry_kind}`. [id] defaults to a fresh uuid so a
  /// retried submit dedupes server-side; `postJson` also supplies the
  /// `Idempotency-Key` (stored as `client_operation_id`).
  Future<JournalEntry> createEntry({
    String? id,
    required String localDate,
    required String body,
    String entryKind = JournalEntryKinds.written,
  }) async {
    final res = await _api.postJson('/v1/journal', {
      'id': id ?? newUuid(),
      'local_date': localDate,
      'body': body,
      'entry_kind': entryKind,
    });
    final j = res['data'] is Map
        ? Map<String, dynamic>.from(res['data'] as Map)
        : const <String, dynamic>{};
    return JournalEntry.fromJson(j);
  }

  /// `PATCH /v1/journal/:id` `{body}` with `If-Match: "<entry.version>"` —
  /// the caller shows the row version it decided to edit, so a
  /// changed-elsewhere write is a visible 409 (with `{'current': version}` on
  /// [ApiError.conflictCurrent]) rather than a silent clobber.
  Future<JournalEntry> patchEntry(
    JournalEntry entry, {
    required String body,
  }) async {
    final res = await _sendAuthed(
      'PATCH',
      '/v1/journal/${entry.id}',
      {'body': body},
      {
        'Idempotency-Key': newUuid(),
        'If-Match': '"${entry.version}"',
      },
    );
    if (!res.ok) throw ApiError.fromProblem(res.status, res.body);
    final j = res.body['data'] is Map
        ? Map<String, dynamic>.from(res.body['data'] as Map)
        : const <String, dynamic>{};
    return JournalEntry.fromJson(j);
  }

  /// `DELETE /v1/journal/:id` with `If-Match: "<entry.version>"`. A 404/409
  /// surfaces as [ApiError]; the screen reloads server truth after success.
  Future<void> deleteEntry(JournalEntry entry) async {
    final res = await _sendAuthed(
      'DELETE',
      '/v1/journal/${entry.id}',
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
        message: 'Editing the journal requires a signed-in connection.',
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
