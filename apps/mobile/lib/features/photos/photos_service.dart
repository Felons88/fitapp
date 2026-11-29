/// F25/F26 — typed access for private progress photos and body measurements:
/// `GET /v1/photos`, `POST /v1/photos/upload-intent`, `GET /v1/photos/compare`,
/// `DELETE /v1/photos/:id` and `GET /v1/measurements`
/// (apps/api/src/routes-body.ts, packages/contracts/src/body.ts).
///
/// Every method unwraps the `{data, version, request_id}` envelope into typed
/// models so widgets never touch raw JSON. Writes throw [ApiError] on non-2xx.
///
/// Sandbox honesty: the API's storage adapter is `SandboxStorage` — upload
/// intents return `upload_url: null` and photo rows carry `is_sandbox: true`.
/// Nothing here fabricates bytes or URLs; screens surface the sandbox state.
///
/// DELETE note: [RepSenseApi] exposes GET/POST/PUT conveniences only (its
/// transport seam is POST-only), so [deletePhoto] sends the DELETE itself over
/// the same policy — Bearer token, `Idempotency-Key`, quoted `If-Match`,
/// refresh-once-on-401, problem+json into [ApiError]. It needs the session's
/// [AuthClient]; when none is wired [canDelete] is false and the screen
/// disables the action honestly instead of pretending to delete.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/api/repsense_api.dart';
import '../../core/auth/auth.dart';
import '../offline/journal.dart' show newUuid;
import '../offline/sync.dart' show ApiResponse, TransportException;

/// A `progress_photos` row as `GET /v1/photos` returns it (`photoOut` in
/// routes-body.ts). `url` is a short-lived signed download URL in production;
/// it is honestly `null` under the sandbox adapter — no public URL exists.
class ProgressPhoto {
  const ProgressPhoto({
    required this.id,
    required this.ownerId,
    required this.takenOn,
    this.storageKey,
    this.url,
    required this.status,
    required this.visibility,
    this.width,
    this.height,
    this.caption,
    required this.isSandbox,
    required this.version,
  });

  final String id;
  final String ownerId;

  /// `YYYY-MM-DD` (contract `DateOnly`).
  final String takenOn;
  final String? storageKey;

  /// Signed download URL — always null while the sandbox adapter is wired.
  final String? url;

  /// `pending_upload` | `uploaded`.
  final String status;

  /// Always `private` — progress photos are owner-only.
  final String visibility;
  final int? width;
  final int? height;
  final String? caption;

  /// Row was recorded while the sandbox storage adapter is active — i.e. no
  /// real object-storage backing exists for it.
  final bool isSandbox;
  final int version;

  bool get isPendingUpload => status == 'pending_upload';

  /// Image bytes are only displayable when the server minted a signed [url];
  /// under sandbox this is never the case and screens show a labeled
  /// placeholder instead of a fake image.
  bool get hasImage => url != null;

  DateTime? get takenOnDate => DateTime.tryParse(takenOn);

  factory ProgressPhoto.fromJson(Map<String, dynamic> j) => ProgressPhoto(
        id: j['id'] as String? ?? '',
        ownerId: j['owner_id'] as String? ?? '',
        takenOn: j['taken_on'] as String? ?? '',
        storageKey: j['storage_key'] as String?,
        url: j['url'] as String?,
        status: j['status'] as String? ?? 'pending_upload',
        visibility: j['visibility'] as String? ?? 'private',
        width: (j['width'] as num?)?.toInt(),
        height: (j['height'] as num?)?.toInt(),
        caption: j['caption'] as String?,
        isSandbox: j['is_sandbox'] as bool? ?? false,
        version: (j['version'] as num?)?.toInt() ?? 0,
      );
}

/// The `{a, b}` pair `GET /v1/photos/compare` returns (raw metadata only —
/// the server does not render a comparison).
class PhotoPair {
  const PhotoPair({required this.a, required this.b});
  final ProgressPhoto a;
  final ProgressPhoto b;
}

/// Response data of `POST /v1/photos/upload-intent`:
/// `{photo_id, upload_url, status, provider}`.
class UploadIntentResult {
  const UploadIntentResult({
    required this.photoId,
    this.uploadUrl,
    required this.status,
    this.provider,
  });

  /// The metadata row id the server persisted (`pending_upload`).
  final String photoId;

  /// Signed PUT URL for image bytes — `null` under the sandbox adapter, so
  /// recording an intent is never an upload.
  final String? uploadUrl;

  /// Storage adapter label reported by the server (`sandbox` in this env).
  final String status;
  final String? provider;

  /// True only when the server minted a URL the client could PUT bytes to.
  bool get canUploadBytes => uploadUrl != null;
}

/// A `body_measurements` row (`measurementOut` in routes-body.ts):
/// `{id, owner_id, measured_on, kind, value, unit, notes, version}`.
class Measurement {
  const Measurement({
    required this.id,
    required this.measuredOn,
    required this.kind,
    required this.value,
    required this.unit,
    this.notes,
    required this.version,
  });

  final String id;

  /// `YYYY-MM-DD` (contract `DateOnly`).
  final String measuredOn;

  /// `weight` | `waist` | `chest` | `hip` | `thigh` | `arm` | `neck` |
  /// `bodyfat_pct`.
  final String kind;
  final double value;

  /// Server-derived stored unit: `kg` | `lb` | `cm` | `in` | `pct`.
  final String unit;
  final String? notes;
  final int version;

  DateTime? get measuredOnDate => DateTime.tryParse(measuredOn);

  factory Measurement.fromJson(Map<String, dynamic> j) => Measurement(
        id: j['id'] as String? ?? '',
        measuredOn: j['measured_on'] as String? ?? '',
        kind: j['kind'] as String? ?? '',
        value: (j['value'] as num?)?.toDouble() ?? 0,
        unit: j['unit'] as String? ?? '',
        notes: j['notes'] as String?,
        version: (j['version'] as num?)?.toInt() ?? 0,
      );
}

/// How close a measurement must be to a photo date to pair them in the
/// before/after delta (F26: measured data clearly labeled with its source).
const kCompareWindowDays = 14;

/// The measurement of [kind] recorded nearest to [date], within
/// [maxDays] either way. Null when nothing is close enough — callers say so
/// rather than comparing across an arbitrary gap.
Measurement? nearestMeasurement(
  Iterable<Measurement> measurements,
  String kind,
  DateTime date, {
  int maxDays = kCompareWindowDays,
}) {
  Measurement? best;
  var bestDays = maxDays + 1;
  for (final m in measurements) {
    if (m.kind != kind) continue;
    final d = m.measuredOnDate;
    if (d == null) continue;
    final days = d.difference(date).inDays.abs();
    if (days < bestDays) {
      best = m;
      bestDays = days;
    }
  }
  return best;
}

/// The measured change of one [kind] between two photo dates: nearest record
/// to each date (within [kCompareWindowDays]), `after - before`. Null when
/// either side has no nearby measurement or the units differ.
class MeasurementDelta {
  const MeasurementDelta({
    required this.kind,
    required this.unit,
    required this.before,
    required this.after,
  });

  final String kind;
  final String unit;
  final Measurement before;
  final Measurement after;

  double get delta => after.value - before.value;
}

MeasurementDelta? measurementDelta(
  Iterable<Measurement> measurements,
  String kind,
  DateTime beforeDate,
  DateTime afterDate, {
  int maxDays = kCompareWindowDays,
}) {
  final before =
      nearestMeasurement(measurements, kind, beforeDate, maxDays: maxDays);
  final after =
      nearestMeasurement(measurements, kind, afterDate, maxDays: maxDays);
  if (before == null || after == null || before.unit != after.unit) {
    return null;
  }
  return MeasurementDelta(
      kind: kind, unit: before.unit, before: before, after: after);
}

/// Typed access to the photos/measurements endpoints.
class PhotosService {
  PhotosService(
    this._api, {
    this.auth,
    HttpClient Function()? clientFactory,
  }) : _clientFactory = clientFactory ?? HttpClient.new;

  final RepSenseApi _api;

  /// Needed only for DELETE (see library doc); reads and the upload intent go
  /// through [_api] like every other feature service.
  final AuthClient? auth;
  final HttpClient Function() _clientFactory;
  HttpClient? _http;

  /// False when no [AuthClient] was wired — the delete action then renders
  /// disabled with an honest reason instead of silently doing nothing.
  bool get canDelete => auth != null;

  /// `GET /v1/photos` — my private photo metadata rows, newest first
  /// (server ordering: `taken_on desc, created_at desc`).
  Future<List<ProgressPhoto>> fetchPhotos() async {
    final body = await _api.getJson('/v1/photos');
    return [
      for (final e in (body['data'] as List? ?? const []))
        if (e is Map) ProgressPhoto.fromJson(Map<String, dynamic>.from(e)),
    ];
  }

  /// `POST /v1/photos/upload-intent` — records a `pending_upload` metadata
  /// row. The strict contract body is `{id, taken_on, width?, height?,
  /// caption?}`; [takenOn] is `YYYY-MM-DD`. The result honestly reports the
  /// storage adapter status — `upload_url` is `null` under sandbox, meaning
  /// no image bytes were (or could be) transferred.
  Future<UploadIntentResult> uploadIntent({
    String? id,
    required String takenOn,
    int? width,
    int? height,
    String? caption,
  }) async {
    final body = await _api.postJson('/v1/photos/upload-intent', {
      'id': id ?? newUuid(),
      'taken_on': takenOn,
      'width': ?width,
      'height': ?height,
      if (caption != null && caption.trim().isNotEmpty)
        'caption': caption.trim(),
    });
    final j = body['data'] is Map
        ? Map<String, dynamic>.from(body['data'] as Map)
        : const <String, dynamic>{};
    return UploadIntentResult(
      photoId: j['photo_id'] as String? ?? '',
      uploadUrl: j['upload_url'] as String?,
      status: j['status'] as String? ?? 'sandbox',
      provider: j['provider'] as String?,
    );
  }

  /// `GET /v1/photos/compare?a=&b=` — server-verified pair for the
  /// before/after view (404 without metadata leak when either id is foreign
  /// or unknown).
  Future<PhotoPair> fetchCompare(String a, String b) async {
    final body = await _api.getJson('/v1/photos/compare?a=$a&b=$b');
    final j = body['data'] is Map
        ? Map<String, dynamic>.from(body['data'] as Map)
        : const <String, dynamic>{};
    return PhotoPair(
      a: j['a'] is Map
          ? ProgressPhoto.fromJson(Map<String, dynamic>.from(j['a'] as Map))
          : const ProgressPhoto(
              id: '',
              ownerId: '',
              takenOn: '',
              status: '',
              visibility: 'private',
              isSandbox: true,
              version: 0,
            ),
      b: j['b'] is Map
          ? ProgressPhoto.fromJson(Map<String, dynamic>.from(j['b'] as Map))
          : const ProgressPhoto(
              id: '',
              ownerId: '',
              takenOn: '',
              status: '',
              visibility: 'private',
              isSandbox: true,
              version: 0,
            ),
    );
  }

  /// `GET /v1/measurements` — optional `kind`/`from`/`to` filters matching
  /// `MeasurementQuery` (all `YYYY-MM-DD` dates).
  Future<List<Measurement>> fetchMeasurements({
    String? kind,
    String? from,
    String? to,
  }) async {
    final q = [
      if (kind != null) 'kind=$kind',
      if (from != null) 'from=$from',
      if (to != null) 'to=$to',
    ].join('&');
    final body =
        await _api.getJson('/v1/measurements${q.isEmpty ? '' : '?$q'}');
    return [
      for (final e in (body['data'] as List? ?? const []))
        if (e is Map) Measurement.fromJson(Map<String, dynamic>.from(e)),
    ];
  }

  /// `DELETE /v1/photos/:id` with `If-Match: "<version>"` — the caller shows
  /// the row version it decided to delete, so a changed-elsewhere delete is
  /// a visible conflict rather than a silent one. A 404/409 surfaces as
  /// [ApiError]; the screen reloads server truth after success.
  Future<void> deletePhoto(ProgressPhoto photo) async {
    final auth = this.auth;
    if (auth == null) {
      throw ApiError(
        status: 0,
        code: 'not_connected',
        message: 'Deleting photos requires a signed-in connection.',
      );
    }
    final res = await _sendDelete(
      '/v1/photos/${photo.id}',
      {
        'Idempotency-Key': newUuid(),
        'If-Match': '"${photo.version}"',
      },
      auth,
    );
    if (!res.ok) throw ApiError.fromProblem(res.status, res.body);
  }

  // ---------- DELETE transport ----------
  //
  // Mirrors RepSenseApi._send/_attempt for the one verb that class cannot
  // send. Kept private and narrow: only DELETE, same refresh-once policy.

  Future<ApiResponse> _sendDelete(
    String path,
    Map<String, String> headers,
    AuthClient auth,
  ) async {
    String token;
    try {
      token = await auth.validAccessToken();
    } on AuthException catch (e) {
      return ApiResponse(401, {'code': e.code, 'message': e.message});
    }
    var res = await _attemptDelete(path, headers, token);
    if (res.status == 401) {
      try {
        await auth.refresh();
      } on AuthException catch (e) {
        return ApiResponse(401, {'code': e.code, 'message': e.message});
      }
      res = await _attemptDelete(path, headers, auth.session!.accessToken);
    }
    return res;
  }

  Future<ApiResponse> _attemptDelete(
    String path,
    Map<String, String> headers,
    String token,
  ) async {
    final http = _http ??= _clientFactory();
    HttpClientRequest req;
    try {
      req = await http.openUrl('DELETE', Uri.parse('${_api.baseUrl}$path'));
    } on SocketException catch (e) {
      throw TransportException(
          'cannot reach API at ${_api.baseUrl}: ${e.message}');
    }
    req.headers.set(HttpHeaders.contentTypeHeader, ContentType.json.value);
    req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    headers.forEach(req.headers.set);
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
