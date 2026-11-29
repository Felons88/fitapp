/// F23/F24 — strength progression + training volume analytics.
///
/// An exercise picker (from the published catalog via [CatalogService])
/// drives two hand-drawn charts — no chart dependency:
///   * an e1RM sparkline (`/v1/analytics/progression`) labeled as an Epley
///     estimate in kg — never presented as a measured max;
///   * weekly volume bars (`/v1/analytics/volume`) in kg per ISO week.
///
/// Both series come only from the caller's confirmed workout sets; when the
/// server returns nothing the screen says "No sets logged yet" rather than
/// drawing a fake trend. Deep-linkable via `/analytics` and pushed from the
/// Progress tab.
library;

import 'package:flutter/material.dart';

import '../../core/api/repsense_api.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import '../library/catalog_service.dart';
import 'analytics_service.dart';

class AnalyticsScreen extends StatefulWidget {
  const AnalyticsScreen({super.key, this.service, this.catalog});

  /// Null only when no [RepSenseApi] was wired; renders "not connected".
  final AnalyticsService? service;

  /// Feeds the exercise picker; when null the volume chart still renders
  /// (unfiltered) and the picker shows an honest unavailable hint.
  final CatalogService? catalog;

  @override
  State<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends State<AnalyticsScreen> {
  List<Exercise>? _exercises;
  String? _selectedId;

  List<ProgressionPoint>? _points;
  List<VolumeBucket>? _weeks;
  String? _error;
  bool _loading = false;
  bool _loadingCharts = false;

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
      // The picker is cosmetic plumbing: a catalog failure must not blank the
      // whole screen, so it degrades to an empty list with a visible hint.
      var exercises = _exercises;
      if (exercises == null) {
        final catalog = widget.catalog;
        if (catalog != null) {
          try {
            exercises = await catalog.fetchExercises();
          } catch (_) {
            exercises = const [];
          }
        } else {
          exercises = const [];
        }
      }
      if (!mounted) return;
      setState(() {
        _exercises = exercises;
        _selectedId ??=
            exercises != null && exercises.isNotEmpty
                ? exercises.first.id
                : null;
      });
      await _loadData();
      if (!mounted) return;
      setState(() => _loading = false);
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

  /// Fetches the two series for the selected exercise (volume falls back to
  /// unfiltered when no exercise is picked).
  Future<void> _loadData() async {
    final service = widget.service;
    if (service == null) return;
    setState(() => _loadingCharts = true);
    try {
      final id = _selectedId;
      final results = await Future.wait([
        if (id == null)
          Future<List<ProgressionPoint>>.value(const [])
        else
          service.fetchProgression(id),
        service.fetchVolume(exerciseId: id),
      ]);
      if (!mounted) return;
      setState(() {
        _points = results[0] as List<ProgressionPoint>;
        _weeks = results[1] as List<VolumeBucket>;
        _loadingCharts = false;
      });
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loadingCharts = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loadingCharts = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Rs.bg,
        title: const Text('Strength & volume'),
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
            title: 'Analytics not connected',
            subtitle: 'No API client is configured for this session.',
          ),
        ),
      );
    }
    if (_loading && _weeks == null) {
      return const SafeArea(child: RsLoading(label: 'Loading analytics'));
    }
    if (_error != null && _weeks == null) {
      return SafeArea(child: RsErrorView(message: _error!, onRetry: _load));
    }
    final weeks = _weeks;
    if (weeks == null) return const SizedBox.shrink();

    final exercises = _exercises ?? const <Exercise>[];
    final points = _points ?? const <ProgressionPoint>[];
    final name = {
      for (final e in exercises) e.id: e.name
    }[_selectedId];

    return SafeArea(
      child: RefreshIndicator(
        color: Rs.lime,
        onRefresh: _loadData,
        child: ListView(padding: const EdgeInsets.all(Rs.s4), children: [
          if (exercises.isNotEmpty)
            Semantics(
              label: 'Exercise picker',
              child: DropdownButtonFormField<String>(
                initialValue: _selectedId,
                decoration: InputDecoration(
                  labelText: 'Exercise',
                  filled: true,
                  fillColor: Rs.surfaceLow,
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(Rs.rLg)),
                ),
                items: [
                  for (final e in exercises)
                    DropdownMenuItem(value: e.id, child: Text(e.name)),
                ],
                onChanged: _loadingCharts
                    ? null
                    : (v) {
                        if (v == null || v == _selectedId) return;
                        setState(() => _selectedId = v);
                        _loadData();
                      },
              ),
            )
          else
            const RsCard(
              semanticLabel: 'Exercise picker unavailable',
              child: Text(
                'Exercise list unavailable — showing all-exercise volume.',
                style: TextStyle(color: Rs.textSecondary, fontSize: 12),
              ),
            ),
          const SizedBox(height: Rs.s4),
          if (_loadingCharts)
            const RsLoading(label: 'Loading exercise analytics')
          else ...[
            _ProgressionCard(points: points, exerciseName: name),
            const SizedBox(height: Rs.s4),
            _VolumeCard(weeks: weeks, exerciseName: name),
            const SizedBox(height: Rs.s3),
            const Text(
              'From your confirmed workout sets. e1RM is an Epley estimate — not a measured max.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Rs.textSecondary, fontSize: 11),
            ),
          ],
          const SizedBox(height: Rs.s6),
        ]),
      ),
    );
  }
}

/// F23: best-set estimated-1RM per session day for the picked exercise.
class _ProgressionCard extends StatelessWidget {
  const _ProgressionCard({required this.points, this.exerciseName});

  final List<ProgressionPoint> points;
  final String? exerciseName;

  @override
  Widget build(BuildContext context) {
    final best = points.isEmpty
        ? null
        : points.reduce((a, b) => a.e1rm >= b.e1rm ? a : b);
    return RsCard(
      semanticLabel: points.isEmpty
          ? 'Estimated 1RM progression — no data'
          : 'Estimated 1RM progression chart, ${points.length} points, '
              'best ${best!.e1rm} kg',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
          'Estimated 1RM${exerciseName != null ? ' — $exerciseName' : ''}',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: Rs.s1),
        const Text('kg (est. 1RM) • Epley method',
            style: TextStyle(color: Rs.textSecondary, fontSize: 11)),
        const SizedBox(height: Rs.s3),
        if (points.isEmpty)
          const Text('No sets logged yet',
              style: TextStyle(color: Rs.textSecondary))
        else ...[
          SizedBox(
            height: 140,
            child: CustomPaint(
              painter: _SparklinePainter(
                  [for (final p in points) p.e1rm]),
              child: const SizedBox.expand(),
            ),
          ),
          const SizedBox(height: Rs.s2),
          Text(
            'Best day: ${best!.date} — ${best.bestWeightKg} kg × ${best.reps} reps '
            '(est. 1RM ${best.e1rm} kg)',
            style: const TextStyle(color: Rs.textSecondary, fontSize: 12),
          ),
        ],
      ]),
    );
  }
}

/// F24: weekly `weight × reps` buckets (kg-normalized) for the picked
/// exercise, drawn as bars — same honest approach as the Progress tab chart.
class _VolumeCard extends StatelessWidget {
  const _VolumeCard({required this.weeks, this.exerciseName});

  final List<VolumeBucket> weeks;
  final String? exerciseName;

  @override
  Widget build(BuildContext context) {
    final sorted = weeks.toList()
      ..sort((a, b) => a.weekStart.compareTo(b.weekStart));
    final total = sorted.fold<double>(0, (s, w) => s + w.volumeKg);
    final sets = sorted.fold<int>(0, (s, w) => s + w.sets);
    return RsCard(
      semanticLabel:
          'Weekly volume chart, ${sorted.length} weeks, $sets sets, ${_fmt(total)} kg total',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
          'Weekly volume${exerciseName != null ? ' — $exerciseName' : ''}',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: Rs.s1),
        const Text('kg • load × reps per week',
            style: TextStyle(color: Rs.textSecondary, fontSize: 11)),
        const SizedBox(height: Rs.s3),
        if (sorted.isEmpty || total <= 0)
          const Text('No sets logged yet',
              style: TextStyle(color: Rs.textSecondary))
        else ...[
          SizedBox(
            height: 140,
            child: CustomPaint(
              painter: _VolumeBarsPainter(sorted),
              child: const SizedBox.expand(),
            ),
          ),
          const SizedBox(height: Rs.s2),
          Text(
            '${sorted.length} weeks • $sets sets • ${_fmt(total)} kg total '
            '(${sorted.first.weekStart} → ${sorted.last.weekStart})',
            style: const TextStyle(color: Rs.textSecondary, fontSize: 12),
          ),
        ],
      ]),
    );
  }

  static String _fmt(double v) =>
      v == v.roundToDouble() ? '${v.toInt()}' : v.toStringAsFixed(0);
}

/// e1RM sparkline: polyline + endpoint dots over a faint baseline. One point
/// draws a single centered dot rather than a fake flat trend.
class _SparklinePainter extends CustomPainter {
  _SparklinePainter(this.values);
  final List<double> values;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty) return;
    var lo = values.first, hi = values.first;
    for (final v in values) {
      if (v < lo) lo = v;
      if (v > hi) hi = v;
    }
    final span = hi - lo;
    const padY = 8.0;
    final w = size.width, h = size.height - padY * 2;

    canvas.drawLine(
      Offset(0, size.height - padY),
      Offset(w, size.height - padY),
      Paint()
        ..color = Rs.outline
        ..strokeWidth = 1,
    );

    Offset pointAt(int i) {
      final x = values.length == 1 ? w / 2 : (i / (values.length - 1)) * w;
      final t = span <= 0 ? 0.5 : (values[i] - lo) / span;
      return Offset(x, padY + h * (1 - t));
    }

    final line = Paint()
      ..color = Rs.lime
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;
    final dot = Paint()..color = Rs.lime;

    if (values.length == 1) {
      canvas.drawCircle(pointAt(0), 4, dot);
      return;
    }
    final path = Path()..moveTo(pointAt(0).dx, pointAt(0).dy);
    for (var i = 1; i < values.length; i++) {
      path.lineTo(pointAt(i).dx, pointAt(i).dy);
    }
    canvas.drawPath(path, line);
    for (var i = 0; i < values.length; i++) {
      canvas.drawCircle(pointAt(i), 3, dot);
    }
  }

  @override
  bool shouldRepaint(_SparklinePainter old) => old.values != values;
}

class _VolumeBarsPainter extends CustomPainter {
  _VolumeBarsPainter(this.weeks);
  final List<VolumeBucket> weeks;

  @override
  void paint(Canvas canvas, Size size) {
    final maxV = weeks.fold<double>(
        0, (m, w) => w.volumeKg > m ? w.volumeKg : m);
    if (maxV <= 0) return;
    const gap = 6.0;
    final barW =
        (size.width - gap * (weeks.length - 1)) / weeks.length;
    final barPaint = Paint()..color = Rs.lime;
    final emptyPaint = Paint()..color = Rs.surface;
    const r = Radius.circular(4);
    for (var i = 0; i < weeks.length; i++) {
      final w = weeks[i];
      final x = i * (barW + gap);
      final h = w.volumeKg <= 0 ? 4.0 : (w.volumeKg / maxV) * size.height;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(x, size.height - h, barW, h), r),
        w.volumeKg <= 0 ? emptyPaint : barPaint,
      );
    }
  }

  @override
  bool shouldRepaint(_VolumeBarsPainter old) => old.weeks != weeks;
}
