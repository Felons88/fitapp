/// F26 — before-and-after photo comparison.
///
/// Pick two owned photos, then view them side by side. The sandbox storage
/// adapter holds no image bytes, so each side renders a labeled placeholder
/// ("Image unavailable — sandbox storage") plus the real metadata — never a
/// fabricated image.
///
/// Below the pair, measured body data recorded near each photo's `taken_on`
/// (nearest record within [kCompareWindowDays]) is shown as deltas, clearly
/// labeled as measured data — never estimated from the photos themselves
/// (F26: no body-fat estimation from photographs).
///
/// Deep-linkable via `/photos/compare`; also pushed from [PhotosScreen] with
/// the already-loaded list to skip a refetch.
library;

import 'package:flutter/material.dart';

import '../../core/api/repsense_api.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import 'photos_service.dart';

/// Measurement kinds charted as before/after deltas. `bodyfat_pct` is included
/// because it is measured input, not a photo-derived estimate.
const _deltaKinds = ['weight', 'waist'];

class PhotoCompareScreen extends StatefulWidget {
  const PhotoCompareScreen({super.key, this.service, this.photos});

  /// Null only when no [RepSenseApi] was wired; renders "not connected".
  final PhotosService? service;

  /// Preloaded list from [PhotosScreen]; when null the screen fetches it.
  final List<ProgressPhoto>? photos;

  @override
  State<PhotoCompareScreen> createState() => _PhotoCompareScreenState();
}

class _PhotoCompareScreenState extends State<PhotoCompareScreen> {
  List<ProgressPhoto>? _photos;
  String? _error;
  bool _loading = false;

  String? _aId;
  String? _bId;

  PhotoPair? _pair;
  List<Measurement> _measurements = const [];
  bool _comparing = false;
  String? _compareError;

  @override
  void initState() {
    super.initState();
    _photos = widget.photos;
    if (_photos == null) _load();
  }

  Future<void> _load() async {
    final service = widget.service;
    if (service == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final photos = await service.fetchPhotos();
      if (!mounted) return;
      setState(() {
        _photos = photos;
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

  Future<void> _compare() async {
    final service = widget.service;
    final a = _aId;
    final b = _bId;
    if (service == null || a == null || b == null || a == b) return;
    setState(() {
      _comparing = true;
      _compareError = null;
    });
    try {
      // Server-verified pair (404s on foreign/unknown ids without leaking
      // metadata) plus the owner's measurements for the delta block.
      final results = await Future.wait([
        service.fetchCompare(a, b),
        service.fetchMeasurements(),
      ]);
      if (!mounted) return;
      setState(() {
        _pair = results[0] as PhotoPair;
        _measurements = results[1] as List<Measurement>;
        _comparing = false;
      });
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _compareError = e.message;
        _comparing = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _compareError = e.toString();
        _comparing = false;
      });
    }
  }

  String _label(ProgressPhoto p) =>
      '${p.takenOn}${p.caption != null && p.caption!.isNotEmpty ? ' — ${p.caption}' : ''}';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Rs.bg,
        title: const Text('Compare photos'),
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
            title: 'Compare not connected',
            subtitle: 'No API client is configured for this session.',
          ),
        ),
      );
    }
    final photos = _photos;
    if (_loading && photos == null) {
      return const SafeArea(child: RsLoading(label: 'Loading photos'));
    }
    if (_error != null && photos == null) {
      return SafeArea(child: RsErrorView(message: _error!, onRetry: _load));
    }
    if (photos == null) return const SizedBox.shrink();

    if (photos.length < 2) {
      return const SafeArea(
        child: Center(
          child: Padding(
            padding: EdgeInsets.all(Rs.s4),
            child: RsCard(
              semanticLabel: 'Need two photos to compare',
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.compare_arrows, color: Rs.lime, size: 30),
                SizedBox(height: Rs.s2),
                Text('Add at least two photos to compare',
                    style: TextStyle(fontWeight: FontWeight.w700)),
                SizedBox(height: Rs.s1),
                Text(
                  'The before/after view needs a pair of your own progress photos.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Rs.textSecondary, fontSize: 12),
                ),
              ]),
            ),
          ),
        ),
      );
    }

    final canCompare =
        _aId != null && _bId != null && _aId != _bId && !_comparing;

    return SafeArea(
      child: ListView(padding: const EdgeInsets.all(Rs.s4), children: [
        _Picker(
          label: 'First photo (before)',
          value: _aId,
          photos: photos,
          exclude: _bId,
          labelOf: _label,
          onChanged: (v) => setState(() {
            _aId = v;
            _pair = null;
          }),
        ),
        const SizedBox(height: Rs.s3),
        _Picker(
          label: 'Second photo (after)',
          value: _bId,
          photos: photos,
          exclude: _aId,
          labelOf: _label,
          onChanged: (v) => setState(() {
            _bId = v;
            _pair = null;
          }),
        ),
        const SizedBox(height: Rs.s4),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: canCompare ? _compare : null,
            icon: _comparing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Rs.onLime))
                : const Icon(Icons.compare_arrows),
            label: Text(_comparing ? 'Comparing…' : 'Compare'),
          ),
        ),
        if (_compareError != null) ...[
          const SizedBox(height: Rs.s3),
          Text(_compareError!,
              style: const TextStyle(color: Rs.danger, fontSize: 12)),
        ],
        if (_pair != null) ...[
          const SizedBox(height: Rs.s4),
          _ComparisonView(pair: _pair!, measurements: _measurements),
        ],
        const SizedBox(height: Rs.s6),
      ]),
    );
  }
}

class _Picker extends StatelessWidget {
  const _Picker({
    required this.label,
    required this.value,
    required this.photos,
    required this.exclude,
    required this.labelOf,
    required this.onChanged,
  });

  final String label;
  final String? value;
  final List<ProgressPhoto> photos;
  final String? exclude;
  final String Function(ProgressPhoto) labelOf;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      child: DropdownButtonFormField<String>(
        initialValue: value,
        decoration: InputDecoration(
          labelText: label,
          filled: true,
          fillColor: Rs.surfaceLow,
          border:
              OutlineInputBorder(borderRadius: BorderRadius.circular(Rs.rLg)),
        ),
        items: [
          for (final p in photos)
            if (p.id != exclude)
              DropdownMenuItem(value: p.id, child: Text(labelOf(p))),
        ],
        onChanged: onChanged,
      ),
    );
  }
}

/// The side-by-side pair plus the measured-delta block.
class _ComparisonView extends StatelessWidget {
  const _ComparisonView({required this.pair, required this.measurements});

  final PhotoPair pair;
  final List<Measurement> measurements;

  @override
  Widget build(BuildContext context) {
    final a = pair.a.takenOnDate;
    final b = pair.b.takenOnDate;
    final deltas = [
      for (final kind in _deltaKinds)
        if (a != null && b != null)
          (kind, measurementDelta(measurements, kind, a, b)),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: _SideCard(label: 'Before', photo: pair.a)),
        const SizedBox(width: Rs.s3),
        Expanded(child: _SideCard(label: 'After', photo: pair.b)),
      ]),
      const SizedBox(height: Rs.s3),
      const Text(
        'Pose, lighting and camera distance can differ between photos — '
        'compare with that in mind. RepSense does not estimate body '
        'composition from photos.',
        style: TextStyle(color: Rs.textSecondary, fontSize: 11),
      ),
      const SizedBox(height: Rs.s4),
      RsCard(
        semanticLabel: 'Measured changes between the two photo dates',
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Measured changes',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: Rs.s1),
          const Text(
            'From your recorded body measurements — nearest entry within '
            '$kCompareWindowDays days of each photo date. Not estimated from '
            'the photos.',
            style: TextStyle(color: Rs.textSecondary, fontSize: 11),
          ),
          const SizedBox(height: Rs.s3),
          for (final (kind, delta) in deltas)
            Padding(
              padding: const EdgeInsets.only(bottom: Rs.s2),
              child: delta == null
                  ? Text(
                      '${_kindLabel(kind)}: no measurement within '
                      '$kCompareWindowDays days of these dates.',
                      style: const TextStyle(
                          color: Rs.textSecondary, fontSize: 13))
                  : _DeltaRow(kind: kind, delta: delta),
            ),
        ]),
      ),
    ]);
  }

  static String _kindLabel(String kind) =>
      kind == 'weight' ? 'Weight' : 'Waist';
}

/// One side of the pair: labeled image area plus the photo's real metadata.
class _SideCard extends StatelessWidget {
  const _SideCard({required this.label, required this.photo});

  final String label;
  final ProgressPhoto photo;

  @override
  Widget build(BuildContext context) {
    return RsCard(
      padding: const EdgeInsets.all(Rs.s3),
      semanticLabel: '$label photo, taken ${photo.takenOn}',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label,
            style: const TextStyle(
                color: Rs.textSecondary,
                fontSize: 11,
                fontWeight: FontWeight.w700)),
        const SizedBox(height: Rs.s2),
        AspectRatio(
          aspectRatio: 3 / 4,
          child: Container(
            width: double.infinity,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Rs.surfaceLow,
              borderRadius: BorderRadius.circular(Rs.rMd),
              border: Border.all(color: Rs.outline),
            ),
            child: photo.hasImage
                ? Image.network(
                    photo.url!,
                    fit: BoxFit.cover,
                    semanticLabel: '$label photo',
                    errorBuilder: (_, _, _) => const _ImageMissing(),
                  )
                : const _ImageMissing(),
          ),
        ),
        const SizedBox(height: Rs.s2),
        Text(photo.takenOn,
            style:
                const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
        Text(
          [
            if (photo.width != null && photo.height != null)
              '${photo.width}×${photo.height}',
            photo.isPendingUpload ? 'Pending upload' : 'Uploaded',
          ].join(' • '),
          style: const TextStyle(color: Rs.textSecondary, fontSize: 11),
        ),
        if (photo.caption != null && photo.caption!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: Rs.s1),
            child: Text(photo.caption!,
                style: const TextStyle(fontSize: 12),
                maxLines: 2,
                overflow: TextOverflow.ellipsis),
          ),
      ]),
    );
  }
}

/// Placeholder shown while no image bytes exist — labeled, never a fake.
class _ImageMissing extends StatelessWidget {
  const _ImageMissing();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Image unavailable — sandbox storage',
      child: const Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.photo_outlined, color: Rs.textSecondary, size: 32),
        SizedBox(height: Rs.s2),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: Rs.s2),
          child: Text(
            'Image unavailable — sandbox storage',
            textAlign: TextAlign.center,
            style: TextStyle(color: Rs.textSecondary, fontSize: 11),
          ),
        ),
      ]),
    );
  }
}

class _DeltaRow extends StatelessWidget {
  const _DeltaRow({required this.kind, required this.delta});

  final String kind;
  final MeasurementDelta delta;

  static String _fmt(double v) =>
      v == v.roundToDouble() ? '${v.toInt()}' : v.toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    final d = delta.delta;
    final sign = d > 0 ? '+' : '';
    final label = kind == 'weight' ? 'Weight' : 'Waist';
    return Row(children: [
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
          Text(
            '${_fmt(delta.before.value)} → ${_fmt(delta.after.value)} '
            '${delta.unit} (${delta.before.measuredOn} → '
            '${delta.after.measuredOn})',
            style:
                const TextStyle(color: Rs.textSecondary, fontSize: 11),
          ),
        ]),
      ),
      Text(
        '$sign${_fmt(d)} ${delta.unit}',
        style: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w800,
          color: d == 0 ? Rs.textSecondary : Rs.lime,
        ),
      ),
    ]);
  }
}
