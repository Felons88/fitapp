/// F37/F38 — muscle recovery map + daily readiness check-in.
///
/// The map renders `GET /v1/recovery/map` as per-muscle chips colored by
/// readiness band (recovered / recovering / fatigued) with the estimated
/// score and the server `basis` on each chip's semantics label. The server
/// `disclaimer` is rendered verbatim — this is a heuristic estimate, never
/// presented as a measurement of recovery.
///
/// The check-in (`POST /v1/recovery/checkins`) collects sleep hours, energy
/// and soreness (all optional — any signal can be skipped) plus a pain
/// flag, then renders the server-computed readiness verbatim: score, label,
/// confidence, missing signals, explanation and the `stop_guidance`
/// warning when pain was reported. `GET /v1/recovery/checkins/:date` 404s
/// when today has no check-in — that is the honest "not checked in" state.
///
/// F40: `GET /v1/recovery/workout` renders advisory picks verbatim — never
/// generator renders as an honest 'not available yet' card — no fabricated
/// plan.
///
/// Pushed from the Progress tab and deep-linkable via `/recovery`.
library;

import 'package:flutter/material.dart';

import '../../core/api/repsense_api.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import 'recovery_service.dart';

class RecoveryScreen extends StatefulWidget {
  const RecoveryScreen({super.key, this.service});

  /// Null only when no [RepSenseApi] was wired; renders "not connected".
  final RecoveryService? service;

  @override
  State<RecoveryScreen> createState() => _RecoveryScreenState();
}

class _RecoveryScreenState extends State<RecoveryScreen> {
  RecoveryMapData? _map;
  RecoveryWorkoutData? _workout;
  RecoveryCheckIn? _todayCheckIn;
  ReadinessResult? _readiness;
  String? _error;
  String? _formError;
  bool _loading = false;
  bool _submitting = false;

  final _sleep = TextEditingController();
  int? _energy;
  int? _soreness;
  bool _pain = false;
  late final String _today = _dateStr(DateTime.now());

  static String _dateStr(DateTime n) =>
      '${n.year.toString().padLeft(4, '0')}-'
      '${n.month.toString().padLeft(2, '0')}-'
      '${n.day.toString().padLeft(2, '0')}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _sleep.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final service = widget.service;
    if (service == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final map = await service.fetchRecoveryMap();
      final checkIn = await service.fetchCheckIn(_today);
      RecoveryWorkoutData? workout;
      try { workout = await service.fetchRecoveryWorkout(); } on ApiError { workout = null; }
      if (!mounted) return;
      setState(() {
        _map = map;
        _workout = workout;
        _todayCheckIn = checkIn;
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

  Future<void> _submit() async {
    final service = widget.service;
    if (service == null || _submitting) return;
    final sleepText = _sleep.text.trim();
    final sleepHours =
        sleepText.isEmpty ? null : double.tryParse(sleepText);
    if (sleepText.isNotEmpty && sleepHours == null) {
      setState(() => _formError = 'Sleep must be a number of hours.');
      return;
    }
    setState(() {
      _submitting = true;
      _formError = null;
    });
    try {
      final outcome = await service.submitCheckIn(
        localDate: _today,
        sleepHours: sleepHours,
        energy: _energy,
        soreness: _soreness,
        painReported: _pain,
      );
      if (!mounted) return;
      setState(() {
        _readiness = outcome.readiness;
        _submitting = false;
      });
      await _load(); // the map consumes the fresh soreness signal
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _formError = e.fieldErrors.values.isNotEmpty
            ? e.fieldErrors.values.join(' ')
            : e.message;
        _submitting = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _formError = e.toString();
        _submitting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
          backgroundColor: Rs.bg, title: const Text('Recovery')),
      body: _body(),
    );
  }

  Widget _body() {
    if (widget.service == null) {
      return const SafeArea(
        child: Center(
          child: RsUnavailable(
            icon: Icons.cloud_off_outlined,
            title: 'Recovery not connected',
            subtitle: 'No API client is configured for this session.',
          ),
        ),
      );
    }
    final map = _map;
    if (_loading && map == null) {
      return const SafeArea(
          child: RsLoading(label: 'Loading recovery map'));
    }
    if (_error != null && map == null) {
      return SafeArea(child: RsErrorView(message: _error!, onRetry: _load));
    }
    if (map == null) return const SizedBox.shrink();

    return SafeArea(
      child: RefreshIndicator(
        color: Rs.lime,
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(Rs.s4),
          children: [
            _CheckInCard(
              sleep: _sleep,
              energy: _energy,
              soreness: _soreness,
              pain: _pain,
              submitting: _submitting,
              error: _formError,
              existing: _todayCheckIn,
              onEnergy: (v) => setState(() => _energy = v),
              onSoreness: (v) => setState(() => _soreness = v),
              onPain: (v) => setState(() => _pain = v),
              onSubmit: _submit,
            ),
            if (_readiness != null) ...[
              const SizedBox(height: Rs.s3),
              _ReadinessCard(readiness: _readiness!),
            ],
            const SizedBox(height: Rs.s3),
            _MapCard(map: map),
            const SizedBox(height: Rs.s3),
            // F40: advisory picks from the API when connected — rendered
            // verbatim with the domain disclaimer; honest card otherwise.
            if (_workout != null)
              _WorkoutCard(workout: _workout!)
            else
              const RsUnavailable(
                icon: Icons.spa_outlined,
                title: 'Recovery workout generator',
                subtitle: 'Not connected — recovery picks need the API.',
              ),
            const SizedBox(height: Rs.s6),
          ],
        ),
      ),
    );
  }
}

/// Check-in form: every signal optional (skip = provide nothing), a pain
/// flag, and today's prior check-in summarized when one exists.
class _CheckInCard extends StatelessWidget {
  const _CheckInCard({
    required this.sleep,
    required this.energy,
    required this.soreness,
    required this.pain,
    required this.submitting,
    required this.error,
    required this.existing,
    required this.onEnergy,
    required this.onSoreness,
    required this.onPain,
    required this.onSubmit,
  });

  final TextEditingController sleep;
  final int? energy;
  final int? soreness;
  final bool pain;
  final bool submitting;
  final String? error;
  final RecoveryCheckIn? existing;
  final ValueChanged<int?> onEnergy;
  final ValueChanged<int?> onSoreness;
  final ValueChanged<bool> onPain;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    return RsCard(
      semanticLabel: 'Daily readiness check-in',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Daily check-in',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        if (existing != null) ...[
          const SizedBox(height: Rs.s1),
          Text(
            'Checked in today — submitting updates it.',
            style: const TextStyle(color: Rs.textSecondary, fontSize: 12),
          ),
        ],
        const SizedBox(height: Rs.s3),
        TextField(
          controller: sleep,
          keyboardType:
              const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Sleep hours (optional)',
            hintText: 'e.g. 7.5',
          ),
        ),
        const SizedBox(height: Rs.s3),
        _ScalePicker(
          label: 'Energy (1–5, optional)',
          keyPrefix: 'energy',
          value: energy,
          onChanged: onEnergy,
        ),
        const SizedBox(height: Rs.s2),
        _ScalePicker(
          label: 'Soreness (1–5, optional)',
          keyPrefix: 'soreness',
          value: soreness,
          onChanged: onSoreness,
        ),
        CheckboxListTile(
          value: pain,
          onChanged: (v) => onPain(v ?? false),
          title: const Text('I have pain', style: TextStyle(fontSize: 14)),
          subtitle: const Text(
              'Stop or modify the affected exercise if it persists',
              style: TextStyle(color: Rs.textSecondary, fontSize: 11)),
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: EdgeInsets.zero,
        ),
        if (error != null) ...[
          const SizedBox(height: Rs.s2),
          Text(error!,
              style: const TextStyle(color: Rs.danger, fontSize: 12)),
        ],
        const SizedBox(height: Rs.s2),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: submitting ? null : onSubmit,
            icon: const Icon(Icons.favorite_border),
            label: Text(submitting ? 'Checking in…' : 'Check in'),
          ),
        ),
        const SizedBox(height: Rs.s1),
        const Text(
          'You can skip any signal — missing inputs lower confidence '
          'instead of being guessed.',
          style: TextStyle(color: Rs.textSecondary, fontSize: 11),
        ),
      ]),
    );
  }
}

/// Optional 1–5 chip picker: tapping the selected chip clears it (skip).
class _ScalePicker extends StatelessWidget {
  const _ScalePicker({
    required this.label,
    required this.keyPrefix,
    required this.value,
    required this.onChanged,
  });

  final String label;

  /// Key prefix for the scale chips (`$keyPrefix-$n`) — stable targets for
  /// tests and semantics.
  final String keyPrefix;
  final int? value;
  final ValueChanged<int?> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label,
          style: const TextStyle(color: Rs.textSecondary, fontSize: 12)),
      const SizedBox(height: Rs.s1),
      Wrap(spacing: Rs.s2, children: [
        for (var i = 1; i <= 5; i++)
          ChoiceChip(
            key: ValueKey('$keyPrefix-$i'),
            label: Text('$i'),
            selected: value == i,
            onSelected: (sel) => onChanged(sel ? i : null),
          ),
      ]),
    ]);
  }
}

/// The server-computed readiness — score, label, confidence, missing
/// signals and explanation verbatim; `stop_guidance` gets danger styling.
class _ReadinessCard extends StatelessWidget {
  const _ReadinessCard({required this.readiness});

  final ReadinessResult readiness;

  @override
  Widget build(BuildContext context) {
    final r = readiness;
    final label = r.label ?? 'unknown';
    final color = switch (label) {
      'high' => Rs.lime,
      'moderate' => Colors.amber,
      'low' => Rs.danger,
      _ => Rs.textSecondary,
    };
    return RsCard(
      highlight: r.stopGuidance,
      semanticLabel:
          'Readiness: $label${r.score != null ? ', score ${r.score} of 100' : ''}'
          '${r.stopGuidance ? ', stop or modify guidance active' : ''}',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          if (r.stopGuidance)
            const Icon(Icons.warning_amber_outlined,
                color: Rs.danger, size: 20)
          else
            const Icon(Icons.monitor_heart_outlined,
                color: Rs.lime, size: 20),
          const SizedBox(width: Rs.s2),
          Text(
            r.isScored ? 'Readiness: $label' : 'Readiness: unknown',
            style: TextStyle(
                fontSize: 16, fontWeight: FontWeight.w700, color: color),
          ),
          const Spacer(),
          if (r.score != null)
            Text('${r.score}/100',
                style: const TextStyle(
                    fontSize: 16, fontWeight: FontWeight.w800)),
        ]),
        const SizedBox(height: Rs.s2),
        Text('Confidence: ${(r.confidence * 100).round()}%',
            style: const TextStyle(color: Rs.textSecondary, fontSize: 12)),
        if (r.missing.isNotEmpty)
          Text('Missing: ${r.missing.join(', ')}',
              style:
                  const TextStyle(color: Rs.textSecondary, fontSize: 12)),
        const SizedBox(height: Rs.s1),
        Text(r.explanation,
            style: TextStyle(
                color: r.stopGuidance ? Rs.danger : Rs.text,
                fontSize: 13)),
      ]),
    );
  }
}

/// Per-muscle readiness chips colored by band + the verbatim disclaimer.
class _MapCard extends StatelessWidget {
  const _MapCard({required this.map});

  final RecoveryMapData map;

  static (Color, Color) _band(String status) => switch (status) {
        'recovered' => (Rs.lime, Rs.onLime),
        'recovering' => (Colors.amber, Rs.onLime),
        _ => (Rs.danger, Rs.text), // fatigued / unknown
      };

  @override
  Widget build(BuildContext context) {
    return RsCard(
      semanticLabel: 'Muscle recovery map, estimated',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Muscle recovery map',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        const SizedBox(height: Rs.s2),
        Wrap(spacing: Rs.s2, runSpacing: Rs.s2, children: [
          for (final m in map.muscles)
            Semantics(
              label:
                  '${m.muscle}: ${m.status}, estimated readiness ${m.score} of 100, based on ${m.basis}',
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: Rs.s3, vertical: Rs.s2),
                decoration: BoxDecoration(
                  color: _band(m.status).$1,
                  borderRadius: BorderRadius.circular(Rs.rSm),
                ),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(m.muscle,
                      style: TextStyle(
                          color: _band(m.status).$2,
                          fontSize: 12,
                          fontWeight: FontWeight.w700)),
                  Text('${m.score}',
                      style: TextStyle(
                          color: _band(m.status).$2, fontSize: 11)),
                ]),
              ),
            ),
        ]),
        const SizedBox(height: Rs.s3),
        Wrap(spacing: Rs.s3, runSpacing: Rs.s1, children: const [
          _BandLegend(color: Rs.lime, label: 'Recovered'),
          _BandLegend(color: Colors.amber, label: 'Recovering'),
          _BandLegend(color: Rs.danger, label: 'Fatigued'),
        ]),
        const SizedBox(height: Rs.s2),
        if (map.disclaimer.isNotEmpty)
          Text(map.disclaimer,
              style:
                  const TextStyle(color: Rs.textSecondary, fontSize: 11)),
      ]),
    );
  }
}

class _BandLegend extends StatelessWidget {
  const _BandLegend({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(
        width: 12,
        height: 12,
        decoration: BoxDecoration(
            color: color, borderRadius: BorderRadius.circular(3)),
      ),
      const SizedBox(width: Rs.s1),
      Text(label,
          style:
              const TextStyle(color: Rs.textSecondary, fontSize: 11)),
    ]);
  }
}

/// F40 advisory card — exercise names + notes verbatim from the API.
class _WorkoutCard extends StatelessWidget {
  const _WorkoutCard({required this.workout});

  final RecoveryWorkoutData workout;

  @override
  Widget build(BuildContext context) {
    return RsCard(
      semanticLabel: 'Recovery workout suggestions, advisory only',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Recovery workout (advisory)',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
        const SizedBox(height: Rs.s2),
        if (workout.exercises.isEmpty)
          const Text('Everything is recovering — a rest or mobility day may be best.',
              style: TextStyle(color: Rs.textSecondary, fontSize: 12))
        else
          for (final e in workout.exercises)
            Padding(
              padding: const EdgeInsets.only(bottom: Rs.s1),
              child: Text('• ${e['name']}', style: const TextStyle(fontSize: 13)),
            ),
        for (final n in workout.notes)
          Padding(
            padding: const EdgeInsets.only(top: Rs.s1),
            child: Text(n, style: const TextStyle(color: Colors.amber, fontSize: 11)),
          ),
        const SizedBox(height: Rs.s2),
        Text(workout.disclaimer,
            style: const TextStyle(color: Rs.textSecondary, fontSize: 10)),
      ]),
    );
  }
}
