/// F15 — typed access for equipment recognition:
/// `GET /v1/equipment`, `POST /v1/equipment/scan`,
/// `GET /v1/equipment/scans` and
/// `POST /v1/equipment/scans/:id/confirm` (apps/api/src/routes-equipment.ts).
///
/// Every method unwraps the `{data, version, request_id}` envelope into
/// typed models so widgets never touch raw JSON. The scan POST returns
/// `{scan, classifier}` — `classifier.adapter` is `'sandbox'` in this
/// environment, meaning zero real detections; the UI must label that and let
/// the user pick from the catalog instead of showing fabricated candidates.
///
/// Confirm sends `{equipment_id, confirmed}` with `If-Match: "<version>"`
/// through [RepSenseApi.postJson] (which supplies the `Idempotency-Key`);
/// the server 409s a stale version or an already-resolved scan, and the
/// current resource surfaces on [ApiError.conflictCurrent].
library;

import '../../core/api/repsense_api.dart';
import '../offline/journal.dart' show newUuid;

/// Equipment scan lifecycle (`equipment_scans.status`).
abstract final class ScanStatuses {
  static const unconfirmed = 'unconfirmed';
  static const confirmed = 'confirmed';
  static const rejected = 'rejected';
}

/// One classifier candidate label (`{label, confidence}`). Always empty in
/// the sandbox — never displayed as a detection unless the wire says so.
class ScanCandidate {
  const ScanCandidate({required this.label, required this.confidence});

  final String label;
  final double confidence;

  factory ScanCandidate.fromJson(Map<String, dynamic> j) => ScanCandidate(
        label: j['label'] as String? ?? '',
        confidence: (j['confidence'] as num?)?.toDouble() ?? 0,
      );
}

/// An `equipment_scans` row as `scanOut` serializes it.
class EquipmentScan {
  const EquipmentScan({
    required this.id,
    required this.imageRef,
    required this.candidates,
    required this.classifierSource,
    this.confirmedEquipmentId,
    required this.status,
    this.createdAt,
    required this.version,
  });

  final String id;
  final String imageRef;
  final List<ScanCandidate> candidates;

  /// `sandbox` | `vision_model` — which classifier produced [candidates].
  final String classifierSource;

  /// The catalog equipment the user confirmed; null until confirmed.
  final String? confirmedEquipmentId;

  /// `unconfirmed` | `confirmed` | `rejected`.
  final String status;
  final DateTime? createdAt;

  /// Row version for optimistic concurrency (`If-Match: "<version>"`).
  final int version;

  bool get isUnconfirmed => status == ScanStatuses.unconfirmed;
  bool get isConfirmed => status == ScanStatuses.confirmed;

  factory EquipmentScan.fromJson(Map<String, dynamic> j) => EquipmentScan(
        id: j['id'] as String? ?? '',
        imageRef: j['image_ref'] as String? ?? '',
        candidates: [
          for (final c in (j['candidates'] as List? ?? const []))
            if (c is Map)
              ScanCandidate.fromJson(Map<String, dynamic>.from(c)),
        ],
        classifierSource: j['classifier_source'] as String? ?? 'sandbox',
        confirmedEquipmentId: j['confirmed_equipment_id'] as String?,
        status: j['status'] as String? ?? ScanStatuses.unconfirmed,
        createdAt: DateTime.tryParse(j['created_at'] as String? ?? ''),
        version: (j['version'] as num?)?.toInt() ?? 0,
      );
}

/// Provider status the scan endpoint echoes back (`classifier.status()`):
/// `{adapter, provider, note}`. `adapter == 'sandbox'` means no real vision
/// calls happened — the UI must say so.
class ClassifierStatus {
  const ClassifierStatus({
    required this.adapter,
    required this.provider,
    required this.note,
  });

  /// `sandbox` | `live`.
  final String adapter;
  final String provider;
  final String note;

  bool get isSandbox => adapter == 'sandbox';

  factory ClassifierStatus.fromJson(Map<String, dynamic> j) =>
      ClassifierStatus(
        adapter: j['adapter'] as String? ?? 'sandbox',
        provider: j['provider'] as String? ?? '',
        note: j['note'] as String? ?? '',
      );
}

/// The `POST /v1/equipment/scan` response body: the persisted scan plus the
/// classifier's own status disclosure.
class ScanResult {
  const ScanResult({required this.scan, required this.classifier});

  final EquipmentScan scan;
  final ClassifierStatus classifier;
}

/// One published catalog equipment row (`{id, slug, name, category}`).
class EquipmentItem {
  const EquipmentItem({
    required this.id,
    required this.slug,
    required this.name,
    required this.category,
  });

  final String id;
  final String slug;
  final String name;
  final String category;

  factory EquipmentItem.fromJson(Map<String, dynamic> j) => EquipmentItem(
        id: j['id'] as String? ?? '',
        slug: j['slug'] as String? ?? '',
        name: j['name'] as String? ?? 'Unnamed equipment',
        category: j['category'] as String? ?? 'other',
      );
}

/// Typed access to the F15 equipment endpoints. All verbs ride
/// [RepSenseApi]'s authed GET/POST transport — confirm supplies its
/// `If-Match` through `headers`. Throws [ApiError] on non-2xx.
class EquipmentService {
  EquipmentService(this._api);

  final RepSenseApi _api;

  /// `GET /v1/equipment` — the published catalog, grouped client-side.
  Future<List<EquipmentItem>> fetchEquipment() async {
    final body = await _api.getJson('/v1/equipment');
    final j = body['data'] is Map
        ? Map<String, dynamic>.from(body['data'] as Map)
        : const <String, dynamic>{};
    return [
      for (final e in (j['equipment'] as List? ?? const []))
        if (e is Map) EquipmentItem.fromJson(Map<String, dynamic>.from(e)),
    ];
  }

  /// `GET /v1/equipment/scans` — the owner's scan history, newest first.
  Future<List<EquipmentScan>> fetchScans() async {
    final body = await _api.getJson('/v1/equipment/scans');
    final j = body['data'] is Map
        ? Map<String, dynamic>.from(body['data'] as Map)
        : const <String, dynamic>{};
    return [
      for (final s in (j['scans'] as List? ?? const []))
        if (s is Map) EquipmentScan.fromJson(Map<String, dynamic>.from(s)),
    ];
  }

  /// `POST /v1/equipment/scan` — persists a scan row and runs the wired
  /// classifier. [id] defaults to a fresh uuid so a retried submit dedupes
  /// server-side; `postJson` supplies the `Idempotency-Key`
  /// (`client_operation_id`).
  Future<ScanResult> requestScan({String? id, required String imageRef}) async {
    final res = await _api.postJson('/v1/equipment/scan', {
      'id': id ?? newUuid(),
      'image_ref': imageRef,
    });
    final j = res['data'] is Map
        ? Map<String, dynamic>.from(res['data'] as Map)
        : const <String, dynamic>{};
    final scan = j['scan'] is Map
        ? EquipmentScan.fromJson(Map<String, dynamic>.from(j['scan'] as Map))
        : null;
    final classifier = j['classifier'] is Map
        ? ClassifierStatus.fromJson(
            Map<String, dynamic>.from(j['classifier'] as Map))
        : const ClassifierStatus(adapter: 'sandbox', provider: '', note: '');
    if (scan == null) {
      throw ApiError(
          status: 0,
          code: 'bad_response',
          message: 'Scan response was missing the scan record.');
    }
    return ScanResult(scan: scan, classifier: classifier);
  }

  /// `POST /v1/equipment/scans/:id/confirm` `{equipment_id, confirmed}` with
  /// `If-Match: "<scan.version>"` — the caller shows the row version it
  /// decided on, so an already-resolved or changed-elsewhere scan is a
  /// visible 409 instead of a silent overwrite. The contract requires
  /// `equipment_id` to be a uuid even on reject (the server only validates
  /// it against the catalog when `confirmed` is true), so a rejection sends
  /// the nil uuid as a clearly-marked placeholder.
  Future<EquipmentScan> resolveScan(
    EquipmentScan scan, {
    String? equipmentId,
    required bool confirmed,
  }) async {
    if (confirmed && (equipmentId == null || equipmentId.isEmpty)) {
      throw ArgumentError.value(
          equipmentId, 'equipmentId', 'required when confirming a scan');
    }
    final res = await _api.postJson(
      '/v1/equipment/scans/${scan.id}/confirm',
      {
        'equipment_id': confirmed
            ? equipmentId
            : '00000000-0000-0000-0000-000000000000',
        'confirmed': confirmed,
      },
      headers: {'If-Match': '"${scan.version}"'},
    );
    final j = res['data'] is Map
        ? Map<String, dynamic>.from(res['data'] as Map)
        : const <String, dynamic>{};
    return EquipmentScan.fromJson(j);
  }
}
