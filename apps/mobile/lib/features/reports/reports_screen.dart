/// F29 — weekly AI performance reports.
///
/// One card per week: deterministic metric chips (workouts, sets, reps,
/// volume, streak, PRs) plus the top-exercise rollup. `narrative` is null in
/// this environment because no AI-assisted pipeline is wired — each card
/// says 'Narrative summary not available yet' rather than showing fabricated
/// text, and the source chip labels the rollup 'deterministic'.
///
/// 'Generate last week' POSTs the idempotent generate route and refetches,
/// so a repeated tap never duplicates a report. Pushed as a full-screen
/// route from the Progress tab and deep-linkable via `/reports`.
library;

import 'package:flutter/material.dart';

import '../../core/api/repsense_api.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import 'reports_service.dart';

const _months = [
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
];

String _fmtWeek(String weekStart) {
  final d = DateTime.tryParse(weekStart);
  if (d == null) return weekStart;
  return '${_months[d.month - 1]} ${d.day}, ${d.year}';
}

String _fmtVolume(double kg) => kg == kg.roundToDouble()
    ? '${kg.toInt()}'
    : kg.toStringAsFixed(1);

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key, this.service});

  /// Null only when no [RepSenseApi] was wired; renders "not connected".
  final ReportsService? service;

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  List<WeeklyReport>? _reports;
  String? _error;
  bool _loading = false;
  bool _generating = false;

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
      final reports = await service.fetchWeekly();
      if (!mounted) return;
      setState(() {
        _reports = reports;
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

  /// Idempotent server-side generation for the last completed ISO week —
  /// then refetch so the card list always shows server truth.
  Future<void> _generate() async {
    final service = widget.service;
    if (service == null || _generating) return;
    setState(() => _generating = true);
    try {
      final report = await service.generate();
      _toast('Report generated for week of ${_fmtWeek(report.weekStart)}.');
      await _load();
    } on ApiError catch (e) {
      if (mounted) _toast(e.message);
    } catch (e) {
      if (mounted) _toast(e.toString());
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Rs.bg,
        title: const Text('Weekly report'),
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
            title: 'Reports not connected',
            subtitle: 'No API client is configured for this session.',
          ),
        ),
      );
    }
    final reports = _reports;
    if (_loading && reports == null) {
      return const SafeArea(child: RsLoading(label: 'Loading reports'));
    }
    if (_error != null && reports == null) {
      return SafeArea(child: RsErrorView(message: _error!, onRetry: _load));
    }
    if (reports == null) return const SizedBox.shrink();

    return SafeArea(
      child: RefreshIndicator(
        color: Rs.lime,
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(Rs.s4),
          children: [
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _generating ? null : _generate,
                icon: _generating
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Rs.onLime))
                    : const Icon(Icons.auto_awesome_outlined),
                label:
                    Text(_generating ? 'Generating…' : 'Generate last week'),
              ),
            ),
            const SizedBox(height: Rs.s2),
            const Text(
                'Deterministic rollup of your logged training — generation is idempotent, so re-running it never duplicates a report.',
                style:
                    TextStyle(color: Rs.textSecondary, fontSize: 11)),
            const SizedBox(height: Rs.s4),
            if (reports.isEmpty)
              const Padding(
                padding: EdgeInsets.all(Rs.s6),
                child: Text(
                  'No weekly reports yet — generate one after a completed week of training.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Rs.textSecondary),
                ),
              )
            else
              for (final r in reports) _ReportCard(report: r),
          ],
        ),
      ),
    );
  }
}

class _ReportCard extends StatelessWidget {
  const _ReportCard({required this.report});
  final WeeklyReport report;

  @override
  Widget build(BuildContext context) {
    final m = report.metrics;
    return Padding(
      padding: const EdgeInsets.only(bottom: Rs.s3),
      child: RsCard(
        semanticLabel:
            'Weekly report for week of ${_fmtWeek(report.weekStart)}: ${m.workouts} workouts, ${m.sets} sets, ${_fmtVolume(m.volumeKg)} kg',
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text('Week of ${_fmtWeek(report.weekStart)}',
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w800)),
            ),
            _SourceChip(source: report.source),
          ]),
          const SizedBox(height: Rs.s3),
          Wrap(spacing: Rs.s2, runSpacing: Rs.s2, children: [
            _MetricChip(label: '${m.workouts} workouts'),
            _MetricChip(label: '${m.sets} sets'),
            _MetricChip(label: '${m.reps} reps'),
            _MetricChip(label: '${_fmtVolume(m.volumeKg)} kg volume'),
            _MetricChip(label: '${m.streakWeeks}-week streak'),
            _MetricChip(label: '${m.prCount} ${m.prCount == 1 ? 'PR' : 'PRs'}'),
          ]),
          if (m.topExercises.isNotEmpty) ...[
            const SizedBox(height: Rs.s3),
            const Text('Top exercises',
                style: TextStyle(
                    color: Rs.textSecondary,
                    fontSize: 11,
                    fontWeight: FontWeight.w700)),
            const SizedBox(height: Rs.s1),
            for (final t in m.topExercises)
              Padding(
                padding: const EdgeInsets.only(bottom: Rs.s1),
                child: Row(children: [
                  const Icon(Icons.fitness_center,
                      color: Rs.lime, size: 16),
                  const SizedBox(width: Rs.s2),
                  Expanded(
                    child: Text(t.name,
                        style: const TextStyle(fontSize: 13)),
                  ),
                  Text(
                    '${t.sets} sets • ${t.reps} reps • ${_fmtVolume(t.volumeKg)} kg',
                    style: const TextStyle(
                        color: Rs.textSecondary, fontSize: 11),
                  ),
                ]),
              ),
          ],
          const SizedBox(height: Rs.s3),
          // narrative is null until an AI-assisted pipeline writes one —
          // metrics-only is the honest state, not missing data.
          if (report.narrative == null)
            const Text('Narrative summary not available yet',
                style: TextStyle(
                    color: Rs.textSecondary,
                    fontSize: 11,
                    fontStyle: FontStyle.italic))
          else
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('AI summary',
                  style: TextStyle(
                      color: Rs.textSecondary,
                      fontSize: 11,
                      fontWeight: FontWeight.w700)),
              const SizedBox(height: Rs.s1),
              Text(report.narrative!,
                  style: const TextStyle(fontSize: 13)),
            ]),
        ]),
      ),
    );
  }
}

class _MetricChip extends StatelessWidget {
  const _MetricChip({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: Rs.s2, vertical: Rs.s1),
      decoration: BoxDecoration(
        color: Rs.surfaceLow,
        borderRadius: BorderRadius.circular(Rs.rSm),
        border: Border.all(color: Rs.outline),
      ),
      child: Text(label,
          style: const TextStyle(
              fontSize: 12, fontWeight: FontWeight.w700)),
    );
  }
}

class _SourceChip extends StatelessWidget {
  const _SourceChip({required this.source});
  final String source;

  @override
  Widget build(BuildContext context) {
    final isAi = source == 'ai_assisted';
    final color = isAi ? Rs.lime : Rs.textSecondary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Rs.s2, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(Rs.rSm),
        border: Border.all(color: color),
      ),
      child: Text(source.replaceAll('_', ' '),
          style: TextStyle(
              color: color, fontSize: 11, fontWeight: FontWeight.w700)),
    );
  }
}
