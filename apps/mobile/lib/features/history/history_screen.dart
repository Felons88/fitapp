/// Workout history — past sessions (`GET /v1/workouts`) and per-workout set
/// detail (`GET /v1/workouts/:id`). e1RM is computed locally per set (Epley).
///
/// Reached by pushing a route from the Progress tab (see app.dart comment) —
/// plain `Navigator.push` keeps this screen testable outside the shell router.
library;

import 'package:flutter/material.dart';

import '../../core/api/repsense_api.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import '../library/catalog_service.dart';
import 'history_service.dart';

/// Formats an ISO instant as `Mar 3, 2026, 14:05` without an intl dep.
String fmtDateTime(DateTime? dt) {
  if (dt == null) return 'Unknown date';
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  final l = dt.toLocal();
  final hh = l.hour.toString().padLeft(2, '0');
  final mm = l.minute.toString().padLeft(2, '0');
  return '${months[l.month - 1]} ${l.day}, ${l.year}, $hh:$mm';
}

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key, this.service, this.catalog});

  /// Null only when no [RepSenseApi] was wired; renders an honest
  /// "not connected" state rather than fake rows.
  final HistoryService? service;

  /// Used on the detail page to resolve exercise names; when null or when the
  /// catalog call fails, sets fall back to a shortened exercise id.
  final CatalogService? catalog;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  List<WorkoutSummary>? _workouts;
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
      final list = await service.fetchWorkouts();
      if (!mounted) return;
      setState(() {
        _workouts = list;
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
    final body = _buildBody();
    // Pushed as a detail-style route, so give it its own chrome.
    return Scaffold(
      appBar: AppBar(title: const Text('Workout history')),
      body: body,
    );
  }

  Widget _buildBody() {
    if (widget.service == null) {
      return const Center(
        child: RsUnavailable(
          icon: Icons.cloud_off_outlined,
          title: 'History not connected',
          subtitle: 'No API client is configured for this session.',
        ),
      );
    }
    if (_loading && _workouts == null) {
      return const RsLoading(label: 'Loading workout history');
    }
    if (_error != null && _workouts == null) {
      return RsErrorView(message: _error!, onRetry: _load);
    }
    final workouts = _workouts ?? const [];
    if (workouts.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(Rs.s4),
          child: RsCard(
            semanticLabel: 'No workouts logged yet',
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.history, color: Rs.lime, size: 30),
              const SizedBox(height: Rs.s2),
              const Text('No workouts yet',
                  style:
                      TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: Rs.s1),
              const Text(
                'Finish your first session and it will appear here.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Rs.textSecondary),
              ),
            ]),
          ),
        ),
      );
    }
    return RefreshIndicator(
      color: Rs.lime,
      onRefresh: _load,
      child: ListView.separated(
        padding: const EdgeInsets.all(Rs.s4),
        itemCount: workouts.length,
        separatorBuilder: (_, _) => const SizedBox(height: Rs.s3),
        itemBuilder: (context, i) => _WorkoutCard(
          workout: workouts[i],
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => WorkoutDetailScreen(
                service: widget.service!,
                catalog: widget.catalog,
                workoutId: workouts[i].id,
                title: workouts[i].title,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WorkoutCard extends StatelessWidget {
  const _WorkoutCard({required this.workout, required this.onTap});
  final WorkoutSummary workout;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return RsCard(
      semanticLabel:
          'Workout ${workout.title}, ${workout.status}, ${fmtDateTime(workout.startedAt)}',
      onTap: onTap,
      child: Row(children: [
        const Icon(Icons.fitness_center, color: Rs.lime),
        const SizedBox(width: Rs.s3),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(workout.title,
                style: const TextStyle(
                    fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: Rs.s1),
            Text(fmtDateTime(workout.startedAt),
                style: const TextStyle(
                    color: Rs.textSecondary, fontSize: 13)),
          ]),
        ),
        _StatusChip(workout.status),
        const Icon(Icons.chevron_right, color: Rs.textSecondary),
      ]),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip(this.status);
  final String status;
  @override
  Widget build(BuildContext context) {
    final color = switch (status) {
      'completed' => Rs.lime,
      'active' || 'paused' => Rs.text,
      _ => Rs.textSecondary,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Rs.s2, vertical: Rs.s1),
      decoration: BoxDecoration(
        color: Rs.surfaceLow,
        borderRadius: BorderRadius.circular(Rs.rSm),
        border: Border.all(color: Rs.outline),
      ),
      child: Text(status,
          style: TextStyle(
              color: color, fontSize: 12, fontWeight: FontWeight.w600)),
    );
  }
}

/// Per-workout detail: logged sets grouped by exercise with locally computed
/// e1RM. Sets carry only `exercise_id`, so names are resolved through the
/// catalog when available; otherwise a shortened id is shown (never faked).
class WorkoutDetailScreen extends StatefulWidget {
  const WorkoutDetailScreen({
    super.key,
    required this.service,
    required this.workoutId,
    this.catalog,
    this.title,
  });

  final HistoryService service;
  final CatalogService? catalog;
  final String workoutId;
  final String? title;

  @override
  State<WorkoutDetailScreen> createState() => _WorkoutDetailScreenState();
}

class _WorkoutDetailScreenState extends State<WorkoutDetailScreen> {
  WorkoutDetail? _detail;
  Map<String, String> _names = const {};
  String? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final detail = await widget.service.fetchWorkout(widget.workoutId);
      var names = const <String, String>{};
      final catalog = widget.catalog;
      if (catalog != null) {
        try {
          names = {
            for (final e in await catalog.fetchExercises()) e.id: e.name,
          };
        } catch (_) {
          // Names are cosmetic — fall back to the exercise id fragment.
        }
      }
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _names = names;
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

  String _exerciseName(String id) =>
      _names[id] ?? 'Exercise ${id.length > 8 ? id.substring(0, 8) : id}';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title ?? 'Workout')),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading && _detail == null) {
      return const RsLoading(label: 'Loading workout detail');
    }
    if (_error != null && _detail == null) {
      return RsErrorView(message: _error!, onRetry: _load);
    }
    final detail = _detail;
    if (detail == null) return const SizedBox.shrink();
    if (detail.sets.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(Rs.s4),
          child: RsUnavailable(
            icon: Icons.list_alt_outlined,
            title: 'No sets logged',
            subtitle:
                'This session has no confirmed sets. Confirmed sets appear here.',
          ),
        ),
      );
    }
    // Group sets by exercise, preserving the API's exercise/set ordering.
    final groups = <String, List<WorkoutSet>>{};
    for (final s in detail.sets) {
      groups.putIfAbsent(s.exerciseId, () => []).add(s);
    }
    final children = <Widget>[
      Padding(
        padding: const EdgeInsets.only(bottom: Rs.s3),
        child: Text(
          '${detail.sets.length} set${detail.sets.length == 1 ? '' : 's'} logged'
          ' • ${fmtDateTime(detail.workout.startedAt)}',
          style: const TextStyle(color: Rs.textSecondary),
        ),
      ),
    ];
    groups.forEach((exerciseId, sets) {
      sets.sort((a, b) => a.setIndex.compareTo(b.setIndex));
      children.add(Padding(
        padding: const EdgeInsets.only(bottom: Rs.s2),
        child: Text(_exerciseName(exerciseId),
            style: const TextStyle(
                fontSize: 17, fontWeight: FontWeight.w700)),
      ));
      children.addAll(sets.map(_SetRow.new));
      children.add(const SizedBox(height: Rs.s3));
    });
    return ListView(padding: const EdgeInsets.all(Rs.s4), children: children);
  }
}

class _SetRow extends StatelessWidget {
  const _SetRow(this.set);
  final WorkoutSet set;

  @override
  Widget build(BuildContext context) {
    final e1rm = set.estimatedOneRepMax;
    final unit = set.unit ?? '';
    final weightText =
        set.weight == null ? '—' : '${_num(set.weight!)}$unit';
    return RsCard(
      padding: const EdgeInsets.symmetric(
          horizontal: Rs.s4, vertical: Rs.s3),
      semanticLabel:
          'Set ${set.setIndex + 1}: ${set.reps ?? '—'} reps at $weightText',
      child: Row(children: [
        SizedBox(
          width: 56,
          child: Text('Set ${set.setIndex + 1}',
              style: const TextStyle(color: Rs.textSecondary)),
        ),
        Expanded(
          child: Text('${set.reps ?? '—'} reps × $weightText',
              style: const TextStyle(
                  fontSize: 16, fontWeight: FontWeight.w600)),
        ),
        if (set.rpe != null)
          Padding(
            padding: const EdgeInsets.only(right: Rs.s3),
            child: Text('RPE ${_num(set.rpe!)}',
                style: const TextStyle(
                    color: Rs.textSecondary, fontSize: 12)),
          ),
        Text(
          e1rm == null ? 'e1RM —' : 'e1RM ~${_num(e1rm)}$unit',
          style: const TextStyle(
              color: Rs.lime, fontWeight: FontWeight.w700, fontSize: 13),
        ),
      ]),
    );
  }

  String _num(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);
}
