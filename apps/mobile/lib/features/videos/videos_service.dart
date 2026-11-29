/// F28 — typed access for AI workout video review:
/// `POST /v1/videos/review`, `GET /v1/videos/reviews`,
/// `GET /v1/videos/review/:id` and `POST /v1/videos/review/:id/cancel`
/// (apps/api/src/routes-video.ts).
///
/// Honest lifecycle in this environment: the review POST answers
/// `{review, upload_url: null, upload_status: 'sandbox', note}` — no clip
/// storage provider is connected, so no bytes are ever uploaded and the
/// review stays `queued` because no analyzer worker exists yet. The UI must
/// show exactly that rather than implying analysis is running.
/// `observations` stays empty — never fabricate technique notes.
///
/// Cancel sends `If-Match: "<version>"` through [RepSenseApi.postJson]
/// (which supplies the `Idempotency-Key`); a stale version or an
/// already-completed/cancelled review is a visible 409 whose `current`
/// surfaces on [ApiError.conflictCurrent]. Consent is required: the route
/// only accepts `consent_media: true`, and the screen refuses to submit
/// until the user explicitly checks it.
library;

import '../../core/api/repsense_api.dart';
import '../offline/journal.dart' show newUuid;

/// `video_reviews.status` lifecycle values.
abstract final class ReviewStatuses {
  static const queued = 'queued';
  static const completed = 'completed';
  static const cancelled = 'cancelled';
  static const failed = 'failed';
}

/// A `video_reviews` row as `rowOut` serializes it.
class VideoReview {
  const VideoReview({
    required this.id,
    this.exerciseId,
    this.storageKey,
    this.durationSeconds,
    required this.status,
    required this.observations,
    this.analysisSource,
    this.createdAt,
    required this.version,
  });

  final String id;
  final String? exerciseId;

  /// Always null until clip storage is connected — display honestly.
  final String? storageKey;
  final int? durationSeconds;

  /// `queued` | `completed` | `cancelled` | `failed`.
  final String status;

  /// Timestamped analyzer observations. Empty in this environment — never
  /// invent technique notes when it is.
  final List<Map<String, dynamic>> observations;
  final String? analysisSource;
  final DateTime? createdAt;

  /// Row version for optimistic concurrency (`If-Match: "<version>"`).
  final int version;

  /// Only a still-live review can be cancelled (server also enforces this).
  bool get isCancellable =>
      status != ReviewStatuses.completed &&
      status != ReviewStatuses.cancelled;

  factory VideoReview.fromJson(Map<String, dynamic> j) => VideoReview(
        id: j['id'] as String? ?? '',
        exerciseId: j['exercise_id'] as String?,
        storageKey: j['storage_key'] as String?,
        durationSeconds: (j['duration_seconds'] as num?)?.toInt(),
        status: j['status'] as String? ?? ReviewStatuses.queued,
        observations: [
          for (final o in (j['observations'] as List? ?? const []))
            if (o is Map) Map<String, dynamic>.from(o),
        ],
        analysisSource: j['analysis_source'] as String?,
        createdAt: DateTime.tryParse(j['created_at'] as String? ?? ''),
        version: (j['version'] as num?)?.toInt() ?? 0,
      );
}

/// The `POST /v1/videos/review` response body. [uploadUrl] is always null in
/// this environment and [note] carries the server's own explanation.
class ReviewRequestResult {
  const ReviewRequestResult({
    required this.review,
    required this.uploadUrl,
    required this.uploadStatus,
    required this.note,
  });

  final VideoReview review;

  /// Signed upload URL — null when storage is sandboxed (no bytes stored).
  final String? uploadUrl;

  /// `sandbox` | a live adapter label.
  final String uploadStatus;
  final String note;

  bool get uploadSandboxed => uploadUrl == null;
}

/// Typed access to the F28 video review endpoints. All verbs ride
/// [RepSenseApi]'s authed GET/POST transport — cancel supplies its
/// `If-Match` through `headers`. Throws [ApiError] on non-2xx.
class VideoReviewService {
  VideoReviewService(this._api);

  final RepSenseApi _api;

  /// `GET /v1/videos/reviews` — the owner's reviews, newest first.
  Future<List<VideoReview>> fetchReviews() async {
    final body = await _api.getJson('/v1/videos/reviews');
    final j = body['data'] is Map
        ? Map<String, dynamic>.from(body['data'] as Map)
        : const <String, dynamic>{};
    return [
      for (final r in (j['reviews'] as List? ?? const []))
        if (r is Map) VideoReview.fromJson(Map<String, dynamic>.from(r)),
    ];
  }

  /// `GET /v1/videos/review/:id` — one review, for detail or reload-latest.
  Future<VideoReview> fetchReview(String id) async {
    final body = await _api.getJson('/v1/videos/review/$id');
    final j = body['data'] is Map
        ? Map<String, dynamic>.from(body['data'] as Map)
        : const <String, dynamic>{};
    return VideoReview.fromJson(j);
  }

  /// `POST /v1/videos/review` — queues a review. [id] defaults to a fresh
  /// uuid so a retried submit dedupes server-side; `postJson` supplies the
  /// `Idempotency-Key` (`client_operation_id`). `consent_media` is always
  /// sent `true` — the contract rejects anything else, and callers must not
  /// invoke this until the user has explicitly consented.
  Future<ReviewRequestResult> requestReview({
    String? id,
    String? exerciseId,
    int? durationSeconds,
  }) async {
    final res = await _api.postJson('/v1/videos/review', {
      'id': id ?? newUuid(),
      'exercise_id': ?exerciseId,
      'duration_seconds': ?durationSeconds,
      'consent_media': true,
    });
    final j = res['data'] is Map
        ? Map<String, dynamic>.from(res['data'] as Map)
        : const <String, dynamic>{};
    final review = j['review'] is Map
        ? VideoReview.fromJson(Map<String, dynamic>.from(j['review'] as Map))
        : null;
    if (review == null) {
      throw ApiError(
          status: 0,
          code: 'bad_response',
          message: 'Review response was missing the review record.');
    }
    return ReviewRequestResult(
      review: review,
      uploadUrl: j['upload_url'] as String?,
      uploadStatus: j['upload_status'] as String? ?? 'sandbox',
      note: j['note'] as String? ?? '',
    );
  }

  /// `POST /v1/videos/review/:id/cancel` with `If-Match: "<review.version>"`.
  /// A 409 (changed elsewhere, already completed/cancelled) surfaces as
  /// [ApiError]; the screen reloads server truth after that.
  Future<VideoReview> cancelReview(VideoReview review) async {
    final res = await _api.postJson(
      '/v1/videos/review/${review.id}/cancel',
      const {},
      headers: {'If-Match': '"${review.version}"'},
    );
    final j = res['data'] is Map
        ? Map<String, dynamic>.from(res['data'] as Map)
        : const <String, dynamic>{};
    return VideoReview.fromJson(j);
  }
}
