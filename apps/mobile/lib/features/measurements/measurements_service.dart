/// F27 — body measurement tracking: typed access for
/// `GET /v1/measurements`, `GET /v1/measurements/latest`,
/// `POST /v1/measurements`, `PATCH /v1/measurements/:id` and
/// `DELETE /v1/measurements/:id` (apps/api/src/routes-body.ts).
///
/// Reads thin-delegate to [PhotosService] — it already owns the
/// `GET /v1/measurements` contract and the [Measurement] model used by the
/// photo-compare delta view; this service adds the write side so the model
/// stays single-sourced.
///
/// The stored `unit` is server-derived from the owner's profile unit
/// system — the client supplies `kind` and `value` only, never a unit, and
/// renders whatever unit the server stored. Implausible values 422
/// server-side with a field-level message surfaced verbatim.
///
/// PATCH/DELETE note: [RepSenseApi] exposes GET/POST/PUT conveniences only
/// (its transport seam is POST-only), so [updateMeasurement] and
/// [deleteMeasurement] send their verbs over the same policy as
/// JournalService — Bearer token, `Idempotency-Key`, quoted `If-Match`,
/// refresh-once-on-401, problem+json into [ApiError]. They need the
/// session's [AuthClient]; when none is wired [canMutate] is false and the
/// screen hides edit/delete honestly.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/api/repsense_api.dart';
import '../../core/auth/auth.dart';
import '../offline/journal.dart' show newUuid;
import '../offline/sync.dart' show ApiResponse, TransportException;
import '../photos/photos_service.dart';

export '../photos/photos_service.dart' show Measurement;

/// The `MeasurementKind` contract enum
/// (packages/contracts/src/body.ts) — the only kinds the server accepts.
const kMeasurementKinds = [
  'weight',
  'waist',
  'chest',
  'hip',
  'thigh',
  'arm',
  'neck',
  'bodyfat_pct',
];

/// Display label for a contract kind (wire values stay snake_case).
String measurementKindLabel(String kind) => switch (kind) {
      'weight' => 'Weight',
      'waist' => 'Waist',
      'chest' => 'Chest',
      'hip' => 'Hip',
      'thigh' => 'Thigh',
      'arm' => 'Arm',
      'neck' => 'Neck',
      'bodyfat_pct' => 'Body fat %',
      _ => kind,
    };

/// Typed access to the measurement endpoints. Reads delegate to
/// [PhotosService]; writes use [_api] (POST) and the private authenticated
/// transport (PATCH/DELETE) documented at the top of this file.
class MeasurementsService {
  MeasurementsService(
    this._api, {
    this.auth,
    HttpClient Function()? clientFactory,
  })  : _photos = PhotosService(_api),
        _clientFactory = clientFactory ?? HttpClient.new;

  final RepSenseApi _api;
  final PhotosService _photos;

  /// Needed only for PATCH/DELETE (see library doc); reads and create go
  /// through [_api] like every other feature service.
  final AuthClient? auth;
  final HttpClient Function() _clientFactory;
  HttpClient? _http;

  /// False when no [AuthClient] was wired — edit/delete then stay hidden
  /// with an honest reason instead of pretending to mutate.
  bool get canMutate => auth != null;

  /// `GET /v1/measurements` — optional `kind`/`from`/`to` filters matching
  /// `MeasurementQuery` (dates `YYYY-MM-DD`); newest first.
  Future<List<Measurement>> fetchMeasurements({
    String? kind,
    String? from,
    String? to,
  }) =>
      _photos.fetchMeasurements(kind: kind, from: from, to: to);

  /// `GET /v1/measurements/latest` — the most recent row per kind, for the
  /// "current" summary chips.
  Future<List<Measurement>> fetchLatest() async {
    final body = await _api.getJson('/v1/measurements/latest');
    return [
      for (final e in (body['data'] as List? ?? const []))
        if (e is Map) Measurement.fromJson(Map<String, dynamic>.from(e)),
    ];
  }

  /// `POST /v1/measurements` — strict contract body `{id, measured_on,
  /// kind, value, notes?}`; [measuredOn] is `YYYY-MM-DD`. [id] defaults to
  /// a fresh uuid and `postJson` supplies the `Idempotency-Key`, so a
  /// retried submit dedupes server-side. The stored unit is server-derived
  /// from the owner's unit system.
  Future<Measurement> addMeasurement({
    String? id,
    required String kind,
    required double value,
    required String measuredOn,
    String? notes,
  }) async {
    final res = await _api.postJson('/v1/measurements', {
      'id': id ?? newUuid(),
      'measured_on': measuredOn,
      'kind': kind,
      'value': value,
      if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
    });
    final j = res['data'] is Map
        ? Map<String, dynamic>.from(res['data'] as Map)
        : const <String, dynamic>{};
    return Measurement.fromJson(j);
  }

  /// `PATCH /v1/measurements/:id` `{measured_on?, value?, notes?}` with
  /// `If-Match: "<m.version>"` — the caller shows the row version it
  /// decided to edit, so a changed-elsewhere write is a visible 409 (with
  /// `current` on [ApiError.conflictCurrent]) rather than a silent clobber.
  /// Only provided fields are sent; [clearNotes] stores notes = NULL.
  Future<Measurement> updateMeasurement(
    Measurement m, {
    double? value,
    String? measuredOn,
    String? notes,
    bool clearNotes = false,
  }) async {
    final res = await _sendAuthed(
      'PATCH',
      '/v1/measurements/${m.id}',
      {
        'value': ?value,
        'measured_on': ?measuredOn,
        if (notes != null) 'notes': notes.trim(),
        if (notes == null && clearNotes) 'notes': null,
      },
      {
        'Idempotency-Key': newUuid(),
        'If-Match': '"${m.version}"',
      },
    );
    if (!res.ok) throw ApiError.fromProblem(res.status, res.body);
    final j = res.body['data'] is Map
        ? Map<String, dynamic>.from(res.body['data'] as Map)
        : const <String, dynamic>{};
    return Measurement.fromJson(j);
  }

  /// `DELETE /v1/measurements/:id` — the route does not take `If-Match`, so
  /// only the `Idempotency-Key` rides along. A 404 surfaces as [ApiError];
  /// the screen reloads server truth after success.
  Future<void> deleteMeasurement(Measurement m) async {
    final res = await _sendAuthed(
      'DELETE',
      '/v1/measurements/${m.id}',
      null,
      {'Idempotency-Key': newUuid()},
    );
    if (!res.ok) throw ApiError.fromProblem(res.status, res.body);
  }

  // ---------- PATCH/DELETE transport ----------
  //
  // Mirrors JournalService._sendAuthed/_attempt for the verbs RepSenseApi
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
        message: 'Editing measurements requires a signed-in connection.',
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
