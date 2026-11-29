/// F42 — intelligent training streaks (dedicated detail screen).
///
/// The Progress tab already renders a compact streak card; this screen is
/// the full view over the same `GET /v1/streak` contract via
/// [ProgressService.fetchStreak]: the streak count, a labeled week-by-week
/// grid (met / missed / excused / in-progress), and the honest rules —
/// planned completed sessions count, the partial current week never breaks
/// the streak, and excused weeks neither count nor break it.
///
/// Deliberately no pressure messaging: the spec forbids 'don't lose your
/// streak' copy, so the screen reports state and nothing more. Days are
/// counted in the timezone the server was asked about (the service uses
/// the server's default); the footer says which so DST stays honest.
///
/// Pushed from the Progress tab and deep-linkable via `/streak`.
library;

import 'package:flutter/material.dart';

import '../../core/api/repsense_api.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import 'progress_service.dart';

class StreakScreen extends StatefulWidget {
  const StreakScreen({super.key, this.service});

  /// Null only when no [RepSenseApi] was wired; renders "not connected".
  final ProgressService? service;

  @override
  State<StreakScreen> createState() => _StreakScreenState();
}

class _StreakScreenState extends State<StreakScreen> {
  StreakData? _streak;
  String? _error;
  bool _loading = false;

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
      final streak = await service.fetchStreak();
      if (!mounted) return;
      setState(() {
        _streak = streak;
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
          backgroundColor: Rs.bg, title: const Text('Training streak')),
      body: _body(),
    );
  }

  Widget _body() {
    if (widget.service == null) {
      return const SafeArea(
        child: Center(
          child: RsUnavailable(
            icon: Icons.cloud_off_outlined,
            title: 'Streak not connected',
            subtitle: 'No API client is configured for this session.',
          ),
        ),
      );
    }
    final streak = _streak;
    if (_loading && streak == null) {
      return const SafeArea(child: RsLoading(label: 'Loading streak'));
    }
    if (_error != null && streak == null) {
      return SafeArea(child: RsErrorView(message: _error!, onRetry: _load));
    }
    if (streak == null) return const SizedBox.shrink();

    final target = streak.weeks.isEmpty ? 3 : streak.weeks.first.target;
    return SafeArea(
      child: RefreshIndicator(
        color: Rs.lime,
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(Rs.s4),
          children: [
            RsCard(
              semanticLabel:
                  'Consistency streak: ${streak.streakWeeks} weeks in a row',
              child: Row(children: [
                const Icon(Icons.local_fire_department,
                    color: Rs.lime, size: 34),
                const SizedBox(width: Rs.s3),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${streak.streakWeeks}-week streak',
                          style: const TextStyle(
                              fontSize: 22, fontWeight: FontWeight.w800),
                        ),
                        Text(
                          'Target: $target training '
                          'day${target == 1 ? '' : 's'} per week',
                          style: const TextStyle(
                              color: Rs.textSecondary, fontSize: 12),
                        ),
                      ]),
                ),
              ]),
            ),
            const SizedBox(height: Rs.s4),
            RsCard(
              semanticLabel: 'Weekly consistency grid',
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Last 12 weeks',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w700)),
                    const SizedBox(height: Rs.s3),
                    if (streak.weeks.isEmpty)
                      const Text(
                          'Complete a workout to start tracking consistency.',
                          style: TextStyle(color: Rs.textSecondary))
                    else
                      for (final (i, w) in streak.weeks.indexed)
                        _WeekRow(week: w, isCurrent: i == 0),
                    const SizedBox(height: Rs.s3),
                    const _Legend(),
                  ]),
            ),
            const SizedBox(height: Rs.s3),
            const Text(
              'Weeks count planned completed sessions. The current week '
              'does not break the streak while still in progress; excused '
              'weeks (planned rest, reschedules) neither count nor break '
              'it. Days are counted in the server timezone.',
              style: TextStyle(color: Rs.textSecondary, fontSize: 11),
            ),
            const SizedBox(height: Rs.s6),
          ],
        ),
      ),
    );
  }
}

/// One week in the grid: Monday's date, the completed-day count against
/// target, and its state — met (lime), in progress (hollow lime), excused
/// (dim) or missed (plain). Colors mirror the Progress tab's streak card.
class _WeekRow extends StatelessWidget {
  const _WeekRow({required this.week, required this.isCurrent});

  final WeekSummary week;
  final bool isCurrent;

  @override
  Widget build(BuildContext context) {
    final String state;
    final Color cell;
    final Color border;
    final Color numColor;
    if (week.excused) {
      state = 'excused';
      cell = Rs.surface;
      border = Rs.outline;
      numColor = Rs.textSecondary;
    } else if (week.met) {
      state = 'target met';
      cell = Rs.lime;
      border = Rs.lime;
      numColor = Rs.onLime;
    } else if (isCurrent) {
      state = 'in progress';
      cell = Rs.surface;
      border = Rs.lime;
      numColor = Rs.text;
    } else {
      state = 'missed';
      cell = Rs.surface;
      border = Rs.outline;
      numColor = Rs.text;
    }
    return Semantics(
      label:
          'Week of ${week.weekStart}: ${week.completedDays} of ${week.target} days, $state',
      child: Padding(
        padding: const EdgeInsets.only(bottom: Rs.s2),
        child: Row(children: [
          Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: cell,
              borderRadius: BorderRadius.circular(Rs.rSm),
              border: Border.all(color: border),
            ),
            child: Text('${week.completedDays}',
                style: TextStyle(
                    color: numColor, fontWeight: FontWeight.w700)),
          ),
          const SizedBox(width: Rs.s3),
          Expanded(
            child: Text('Week of ${week.weekStart}',
                style: const TextStyle(fontSize: 13)),
          ),
          Text('${week.completedDays}/${week.target}',
              style: const TextStyle(
                  color: Rs.textSecondary, fontSize: 12)),
          const SizedBox(width: Rs.s2),
          SizedBox(
            width: 90,
            child: Text(state,
                textAlign: TextAlign.end,
                style: TextStyle(
                    color: week.met
                        ? Rs.lime
                        : week.excused
                            ? Rs.textSecondary
                            : Rs.textSecondary,
                    fontSize: 12)),
          ),
        ]),
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend();

  @override
  Widget build(BuildContext context) {
    return const Wrap(spacing: Rs.s3, runSpacing: Rs.s1, children: [
      _LegendChip(color: Rs.lime, label: 'Met'),
      _LegendChip(color: Rs.surface, border: Rs.lime, label: 'In progress'),
      _LegendChip(color: Rs.surface, border: Rs.outline, label: 'Missed'),
      _LegendChip(
          color: Rs.surface, border: Rs.outline, dim: true, label: 'Excused'),
    ]);
  }
}

class _LegendChip extends StatelessWidget {
  const _LegendChip({
    required this.color,
    required this.label,
    this.border,
    this.dim = false,
  });

  final Color color;
  final String label;
  final Color? border;
  final bool dim;

  @override
  Widget build(BuildContext context) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(
        width: 12,
        height: 12,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(3),
          border: Border.all(color: border ?? color),
        ),
      ),
      const SizedBox(width: Rs.s1),
      Text(label,
          style: const TextStyle(
              color: Rs.textSecondary, fontSize: 11)),
    ]);
  }
}
