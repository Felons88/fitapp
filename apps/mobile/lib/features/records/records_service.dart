/// F22 — personal record tracker.
///
/// There is no standalone `GET /v1/records` endpoint: records are computed
/// server-side by the `personal_records()` SQL function and returned as the
/// `records` array of `GET /v1/progress`
/// (apps/api/src/routes-plans.ts:80-95). So this service delegates to
/// [ProgressService.fetchProgress] — the same contract the Progress tab
/// already consumes — and exposes just the records slice for the dedicated
/// screen. Detection, same-exercise/unit comparison and edit-invalidation
/// all happen server-side; the client renders what it is given and never
/// recomputes or fabricates a record.
library;

import '../../core/api/repsense_api.dart';
import '../progress/progress_service.dart';

/// Typed read access for the Records screen — a focused view over
/// `GET /v1/progress`'s `records` array via [ProgressService]. Throws
/// [ApiError] on non-2xx; the screen owns retry.
class RecordsService {
  RecordsService(RepSenseApi api) : _progress = ProgressService(api);

  final ProgressService _progress;

  /// `GET /v1/progress` → `records`: one row per exercise with
  /// `best_weight_kg`, optional `best_e1rm_kg`, `best_set_volume_kg` and
  /// `achieved_at`. Exercise names are NOT on the wire — the screen
  /// resolves them through [CatalogService] with an id fallback.
  Future<List<PersonalRecord>> fetchRecords() async =>
      (await _progress.fetchProgress()).records;
}
