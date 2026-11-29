/// F28 — AI workout video review.
///
/// Lists the owner's reviews (`GET /v1/videos/reviews`) with honest status
/// chips — `queued` means queued: no analyzer worker exists yet, and clip
/// storage is not connected, so `upload_url` comes back null and the screen
/// says 'no upload happened' rather than implying analysis is running.
///
/// "Request review" collects an optional exercise (catalog picker), an
/// optional duration, and the REQUIRED `consent_media` checkbox — the route
/// only accepts `consent_media: true`, so the sheet refuses to submit
/// without it. Cancel asks for explicit confirmation then POSTs with
/// `If-Match`; a 409 reloads server truth.
///
/// Pushed as a full-screen route from the Progress tab and deep-linkable via
/// `/videos`.
library;

import 'package:flutter/material.dart';

import '../../core/api/repsense_api.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import '../library/catalog_service.dart';
import 'videos_service.dart';

class VideosScreen extends StatefulWidget {
  const VideosScreen({super.key, this.service, this.catalog});

  /// Null only when no [RepSenseApi] was wired; renders "not connected".
  final VideoReviewService? service;

  /// Feeds the optional exercise picker + id→name labels. Null in bare test
  /// shells — the picker then renders an honest unavailable note and reviews
  /// show raw exercise ids.
  final CatalogService? catalog;

  @override
  State<VideosScreen> createState() => _VideosScreenState();
}

class _VideosScreenState extends State<VideosScreen> {
  List<VideoReview>? _reviews;
  Map<String, String> _exerciseNames = const {};
  String? _error;
  bool _loading = false;

  /// Server note + sandbox flag from the most recent request — kept so the
  /// honest 'queued, no upload happened' banner survives the list reload.
  String? _queuedNote;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final service = widget.service;
    if (service == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final reviews = await service.fetchReviews();
      var names = _exerciseNames;
      final catalog = widget.catalog;
      if (catalog != null) {
        try {
          names = {
            for (final e in await catalog.fetchExercises()) e.id: e.name
          };
        } catch (_) {
          // Names are cosmetic — fall back to the exercise id.
        }
      }
      if (!mounted) return;
      setState(() {
        _reviews = reviews;
        _exerciseNames = names;
        _loading = false;
      });
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  String _exerciseName(String? id) {
    if (id == null || id.isEmpty) return 'No exercise selected';
    return _exerciseNames[id] ?? id;
  }

  Future<void> _openRequestSheet() async {
    final service = widget.service;
    if (service == null) return;
    final result = await showModalBottomSheet<ReviewRequestResult>(
      context: context,
      isScrollControlled: true,
      builder: (_) =>
          _RequestReviewSheet(service: service, catalog: widget.catalog),
    );
    if (result == null || !mounted) return;
    // upload_url is null in this environment — say exactly what happened:
    // the review queued but no clip was uploaded or stored.
    setState(() => _queuedNote = result.uploadSandboxed
        ? 'Clip storage not connected — review queued, no upload happened.'
        : (result.note.isNotEmpty ? result.note : null));
    _toast('Review queued.');
    await _load();
  }

  Future<void> _confirmCancel(VideoReview review) async {
    final service = widget.service;
    if (service == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel review?'),
        content: const Text(
            'Stop this review request? The review will be marked cancelled.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep it'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Cancel review'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await service.cancelReview(review);
      _toast('Review cancelled.');
      await _load();
    } on ApiError catch (e) {
      if (!mounted) return;
      if (e.status == 409 || e.status == 404) {
        // Changed elsewhere or already resolved — reload server truth.
        _toast('${e.message} Reloading the list.');
        await _load();
      } else {
        _toast(e.message);
      }
    } catch (e) {
      _toast(e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Rs.bg,
        title: const Text('Video review'),
      ),
      floatingActionButton: widget.service == null
          ? null
          : Semantics(
              label: 'Request video review',
              button: true,
              child: FloatingActionButton.extended(
                onPressed: _openRequestSheet,
                icon: const Icon(Icons.videocam_outlined),
                label: const Text('Request review'),
              ),
            ),
      body: _body(),
    );
  }

  Widget _body() {
    final service = widget.service;
    if (service == null) {
      return const SafeArea(
        child: Center(
          child: RsUnavailable(
            icon: Icons.cloud_off_outlined,
            title: 'Video review not connected',
            subtitle: 'No API client is configured for this session.',
          ),
        ),
      );
    }
    final reviews = _reviews;
    if (_loading && reviews == null) {
      return const SafeArea(child: RsLoading(label: 'Loading reviews'));
    }
    if (_error != null && reviews == null) {
      return SafeArea(child: RsErrorView(message: _error!, onRetry: _load));
    }
    if (reviews == null) return const SizedBox.shrink();

    return SafeArea(
      child: RefreshIndicator(
        color: Rs.lime,
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(Rs.s4),
          children: [
            if (_queuedNote != null) ...[
              _QueuedBanner(note: _queuedNote!),
              const SizedBox(height: Rs.s3),
            ],
            if (reviews.isEmpty)
              const Padding(
                padding: EdgeInsets.all(Rs.s6),
                child: Text(
                  'No reviews yet — tap Request review to queue an AI technique review of a recorded set.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Rs.textSecondary),
                ),
              )
            else
              for (final r in reviews)
                Padding(
                  padding: const EdgeInsets.only(bottom: Rs.s3),
                  child: _ReviewTile(
                    review: r,
                    exerciseName: _exerciseName(r.exerciseId),
                    onCancel:
                        r.isCancellable ? () => _confirmCancel(r) : null,
                  ),
                ),
            const SizedBox(height: 80), // clear of the FAB
          ],
        ),
      ),
    );
  }
}

/// Post-request honest banner: the review exists but `upload_url` was null —
/// no clip bytes were uploaded or stored.
class _QueuedBanner extends StatelessWidget {
  const _QueuedBanner({required this.note});
  final String note;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: note,
      container: true,
      child: Container(
        padding: const EdgeInsets.all(Rs.s3),
        decoration: BoxDecoration(
          color: Rs.surfaceLow,
          borderRadius: BorderRadius.circular(Rs.rLg),
          border: Border.all(color: Rs.lime),
        ),
        child: Row(children: [
          const Icon(Icons.cloud_off_outlined, color: Rs.lime),
          const SizedBox(width: Rs.s2),
          Expanded(
            child: Text(note,
                style: const TextStyle(
                    color: Rs.textSecondary, fontSize: 12)),
          ),
        ]),
      ),
    );
  }
}

class _ReviewTile extends StatelessWidget {
  const _ReviewTile({
    required this.review,
    required this.exerciseName,
    required this.onCancel,
  });

  final VideoReview review;
  final String exerciseName;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final (chipColor, chipLabel) = switch (review.status) {
      ReviewStatuses.completed => (Rs.lime, 'Completed'),
      ReviewStatuses.cancelled => (Rs.danger, 'Cancelled'),
      ReviewStatuses.failed => (Rs.danger, 'Failed'),
      _ => (Colors.amber, 'Queued'),
    };
    return RsCard(
      padding: const EdgeInsets.all(Rs.s3),
      semanticLabel:
          'Video review, ${review.status}, $exerciseName',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text(exerciseName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
          _StatusChip(label: chipLabel, color: chipColor),
        ]),
        const SizedBox(height: Rs.s1),
        Text(
          [
            if (review.durationSeconds != null)
              '${review.durationSeconds}s clip',
            if (review.storageKey == null) 'No clip stored',
            review.observations.isEmpty
                ? 'No observations yet'
                : '${review.observations.length} observation(s)',
          ].join(' • '),
          style: const TextStyle(color: Rs.textSecondary, fontSize: 11),
        ),
        if (review.status == ReviewStatuses.queued)
          const Padding(
            padding: EdgeInsets.only(top: Rs.s1),
            child: Text(
              'Queued — analysis worker not connected yet.',
              style: TextStyle(
                  color: Rs.textSecondary,
                  fontSize: 11,
                  fontStyle: FontStyle.italic),
            ),
          ),
        if (review.isCancellable && onCancel != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: onCancel,
              icon: const Icon(Icons.cancel_outlined, size: 18),
              label: const Text('Cancel review'),
              style: TextButton.styleFrom(
                foregroundColor: Rs.danger,
                minimumSize: const Size(Rs.minTarget, 36),
              ),
            ),
          ),
      ]),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.label, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Rs.s2, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(Rs.rSm),
        border: Border.all(color: color),
      ),
      child: Text(label,
          style: TextStyle(
              color: color, fontSize: 11, fontWeight: FontWeight.w700)),
    );
  }
}

/// What the request sheet needs to submit. Consent is mandatory — the route
/// rejects `consent_media` other than `true`, and the sheet refuses to POST
/// until the checkbox is on.
class _RequestReviewSheet extends StatefulWidget {
  const _RequestReviewSheet({required this.service, this.catalog});

  final VideoReviewService service;
  final CatalogService? catalog;

  @override
  State<_RequestReviewSheet> createState() => _RequestReviewSheetState();
}

class _RequestReviewSheetState extends State<_RequestReviewSheet> {
  final _durationCtrl = TextEditingController();
  List<Exercise>? _exercises;
  String? _exerciseId;
  bool _consent = false;
  String? _formError;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _loadExercises();
  }

  @override
  void dispose() {
    _durationCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadExercises() async {
    final catalog = widget.catalog;
    if (catalog == null) return;
    try {
      final list = await catalog.fetchExercises();
      if (!mounted) return;
      setState(() => _exercises = list);
    } catch (_) {
      // Optional picker — leave it empty rather than blocking the form.
      if (!mounted) return;
      setState(() => _exercises = const []);
    }
  }

  Future<void> _submit() async {
    if (!_consent) {
      setState(() =>
          _formError = 'Consent is required — tick the box to continue.');
      return;
    }
    final durationText = _durationCtrl.text.trim();
    int? duration;
    if (durationText.isNotEmpty) {
      duration = int.tryParse(durationText);
      if (duration == null || duration < 1 || duration > 600) {
        setState(() =>
            _formError = 'Duration must be 1–600 seconds, or empty.');
        return;
      }
    }
    setState(() {
      _busy = true;
      _formError = null;
    });
    try {
      final result = await widget.service.requestReview(
        exerciseId: _exerciseId,
        durationSeconds: duration,
      );
      if (mounted) Navigator.of(context).pop(result);
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _formError = e.fieldErrors['duration_seconds'] ??
            e.fieldErrors['exercise_id'] ??
            e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    final exercises = _exercises;
    return Padding(
      padding: EdgeInsets.only(
        left: Rs.s4,
        right: Rs.s4,
        top: Rs.s4,
        bottom: MediaQuery.of(context).viewInsets.bottom + Rs.s4,
      ),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Request video review',
              style:
                  TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: Rs.s2),
          const Text(
            'Clip storage is not connected — the review queues without '
            'uploading any video.',
            style: TextStyle(color: Rs.textSecondary, fontSize: 12),
          ),
          const SizedBox(height: Rs.s4),
          if (widget.catalog == null)
            const Text('Exercise picker unavailable — no catalog connection.',
                style:
                    TextStyle(color: Rs.textSecondary, fontSize: 12))
          else if (exercises == null)
            const RsLoading(label: 'Loading exercises')
          else
            DropdownButtonFormField<String?>(
              initialValue: _exerciseId,
              decoration: InputDecoration(
                labelText: 'Exercise (optional)',
                filled: true,
                fillColor: Rs.surfaceLow,
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(Rs.rLg)),
              ),
              items: [
                const DropdownMenuItem<String?>(
                    value: null, child: Text('No exercise')),
                for (final e in exercises)
                  DropdownMenuItem<String?>(
                      value: e.id, child: Text(e.name)),
              ],
              onChanged: _busy
                  ? null
                  : (v) => setState(() => _exerciseId = v),
            ),
          const SizedBox(height: Rs.s3),
          Semantics(
            label: 'Clip duration in seconds',
            textField: true,
            child: TextField(
              controller: _durationCtrl,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Duration seconds (optional)',
                hintText: 'e.g. 45',
                filled: true,
                fillColor: Rs.surfaceLow,
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(Rs.rLg)),
              ),
            ),
          ),
          const SizedBox(height: Rs.s2),
          Semantics(
            label:
                'I consent to this clip being stored for analysis',
            checked: _consent,
            child: CheckboxListTile(
              value: _consent,
              onChanged:
                  _busy ? null : (v) => setState(() => _consent = v ?? false),
              title: const Text(
                'I consent to this clip being stored for analysis',
                style: TextStyle(fontSize: 13),
              ),
              controlAffinity: ListTileControlAffinity.leading,
              contentPadding: EdgeInsets.zero,
            ),
          ),
          if (_formError != null)
            Padding(
              padding: const EdgeInsets.only(top: Rs.s1),
              child: Text(_formError!,
                  style:
                      const TextStyle(color: Rs.danger, fontSize: 12)),
            ),
          const SizedBox(height: Rs.s3),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _busy ? null : _submit,
              icon: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Rs.onLime))
                  : const Icon(Icons.send_outlined),
              label: Text(_busy ? 'Requesting…' : 'Request review'),
            ),
          ),
        ]),
      ),
    );
  }
}
