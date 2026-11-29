/// F01/F04 — camera-coach screen scaffold.
///
/// Everything here is the honest middle of the feature: the exercise picker
/// lists only exercises in [ExerciseRuleRegistry] and every one carries a
/// "research — provisional thresholds" badge, because none of the shipped
/// profiles are clip-validated yet (ai/11-evaluation.md). The camera
/// permission prompt and the preview itself land with the native pose
/// plugin — until then this screen shows a labeled placeholder, and with a
/// null estimator it renders an explicit "not connected" state rather than
/// implying tracking.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../design/tokens.dart';
import '../../../design/widgets.dart';
import '../domain/exercise_rules.dart';
import '../pipeline/coaching_session.dart';
import '../pipeline/pose_estimator.dart';
import 'coach_overlay.dart';

class CoachScreen extends StatefulWidget {
  const CoachScreen({super.key, this.estimator, this.registry});

  /// Null when no pose source was wired (no plugin / test shell): the screen
  /// renders an honest "not connected" state instead of fake frames.
  final PoseEstimator? estimator;

  /// Null falls back to the global [exerciseRuleRegistry] catalog.
  final ExerciseRuleRegistry? registry;

  @override
  State<CoachScreen> createState() => _CoachScreenState();
}

class _CoachScreenState extends State<CoachScreen> {
  ExerciseRuleRegistry get _registry =>
      widget.registry ?? exerciseRuleRegistry;

  String? _selectedId;
  CoachingSession? _session;
  StreamSubscription<CoachFrame>? _sub;
  CoachFrame? _frame;
  SessionSummary? _summary;

  @override
  void initState() {
    super.initState();
    _selectedId = _registry.registeredIds.isEmpty
        ? null
        : _registry.registeredIds.first;
  }

  bool get _running => _session != null;

  void _start() {
    final est = widget.estimator;
    final id = _selectedId;
    final rule = id == null ? null : _registry.ruleFor(id);
    if (est == null || rule == null) return;
    final session = CoachingSession(rule: rule, estimator: est);
    _sub = session.frames.listen((f) {
      if (mounted) setState(() => _frame = f);
    });
    setState(() {
      _session = session;
      _frame = null;
      _summary = null;
    });
    session.start();
  }

  void _stop() {
    final session = _session;
    if (session == null) return;
    // The summary is captured eagerly; teardown (subscription cancel + stream
    // close) completes on later event-loop turns and is deliberately not
    // awaited — the UI never blocks on stream plumbing.
    final summary = session.summary();
    final sub = _sub;
    _sub = null;
    unawaited(sub?.cancel());
    unawaited(session.dispose());
    setState(() {
      _session = null;
      _frame = null;
      _summary = summary;
    });
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    unawaited(_session?.dispose());
    super.dispose();
  }

  static String _displayName(String exerciseId) {
    final words = exerciseId.split('-').join(' ');
    return '${words[0].toUpperCase()}${words.substring(1)}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Rs.bg,
        title: const Text('Camera coach'),
      ),
      body: SafeArea(child: _body()),
    );
  }

  Widget _body() {
    final est = widget.estimator;
    if (est == null) {
      return const Center(
        child: RsUnavailable(
          icon: Icons.videocam_off_outlined,
          title: 'Camera coach not connected',
          subtitle:
              'No pose estimator was provided — the on-device camera plugin supplies one on device builds.',
        ),
      );
    }
    if (est is NoCameraPoseEstimator) {
      return Center(
        child: RsUnavailable(
          icon: Icons.videocam_off_outlined,
          title: 'Camera unavailable',
          subtitle: est.reason,
        ),
      );
    }
    return ListView(padding: const EdgeInsets.all(Rs.s4), children: [
      const _PermissionCard(),
      const SizedBox(height: Rs.s4),
      const Text('Exercise',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      const SizedBox(height: Rs.s2),
      for (final id in _registry.registeredIds)
        _ExercisePickerRow(
          rule: _registry.ruleFor(id)!,
          name: _displayName(id),
          selected: id == _selectedId,
          onTap: _running ? null : () => setState(() => _selectedId = id),
        ),
      const SizedBox(height: Rs.s4),
      if (_running) ...[
        if (_frame != null)
          CoachOverlay(frame: _frame!, rule: _session!.rule),
        const SizedBox(height: Rs.s3),
        FilledButton.icon(
          onPressed: _stop,
          icon: const Icon(Icons.stop_outlined),
          label: const Text('End session'),
        ),
      ] else ...[
        FilledButton.icon(
          onPressed: _selectedId == null ? null : _start,
          icon: const Icon(Icons.play_arrow_outlined),
          label: const Text('Start session'),
        ),
        if (_summary != null) ...[
          const SizedBox(height: Rs.s4),
          _SummaryCard(summary: _summary!),
        ] else if (_selectedId != null) ...[
          const SizedBox(height: Rs.s4),
          CoachCalibrationCard(rule: _registry.ruleFor(_selectedId!)!),
        ],
      ],
      const SizedBox(height: Rs.s3),
      Text(
        'Pose model: ${est.modelVersion} • research preview — verify counts yourself; nothing is recorded or uploaded.',
        textAlign: TextAlign.center,
        style: const TextStyle(color: Rs.textSecondary, fontSize: 11),
      ),
      const SizedBox(height: Rs.s4),
    ]);
  }
}

/// Labeled placeholder for the camera-permission step. The real OS prompt can
/// only be raised by the native plugin, so this card explains the requirement
/// instead of pretending to grant anything.
class _PermissionCard extends StatelessWidget {
  const _PermissionCard();

  @override
  Widget build(BuildContext context) {
    return const RsCard(
      semanticLabel:
          'Camera permission required — not yet requested',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.lock_outline, color: Rs.lime, size: 20),
          SizedBox(width: Rs.s2),
          Text('Camera permission',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
        ]),
        SizedBox(height: Rs.s1),
        Text(
          'Live coaching needs camera access. The system permission prompt appears when the on-device pose plugin is connected — nothing is requested, previewed or recorded until then.',
          style: TextStyle(color: Rs.textSecondary, fontSize: 12),
        ),
      ]),
    );
  }
}

class _ExercisePickerRow extends StatelessWidget {
  const _ExercisePickerRow({
    required this.rule,
    required this.name,
    required this.selected,
    this.onTap,
  });

  final ExerciseRule rule;
  final String name;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: Rs.s2),
      child: RsCard(
        onTap: onTap,
        highlight: selected,
        semanticLabel:
            'Exercise $name, ${rule.profile.supportedView} view, research status, provisional thresholds',
        child: Row(children: [
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name,
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w700)),
              Text('${rule.profile.supportedView} view',
                  style: const TextStyle(
                      color: Rs.textSecondary, fontSize: 12)),
            ]),
          ),
          Container(
            padding: const EdgeInsets.symmetric(
                horizontal: Rs.s2, vertical: Rs.s1),
            decoration: BoxDecoration(
              color: Rs.surfaceLow,
              borderRadius: BorderRadius.circular(Rs.rSm),
              border: Border.all(color: Rs.outline),
            ),
            child: const Text('research — provisional thresholds',
                style:
                    TextStyle(color: Rs.textSecondary, fontSize: 10)),
          ),
        ]),
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.summary});

  final SessionSummary summary;

  @override
  Widget build(BuildContext context) {
    final c = summary.consistency;
    return RsCard(
      semanticLabel:
          'Session summary: ${summary.reps} reps, consistency ${c.score ?? 'not judged'} — provisional',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Session summary',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        const SizedBox(height: Rs.s2),
        Text('${summary.reps} reps counted',
            style: const TextStyle(fontSize: 15)),
        Text('Mean rep confidence: ${summary.meanConfidence}',
            style: const TextStyle(color: Rs.textSecondary, fontSize: 12)),
        Text(
          c.score == null
              ? 'Consistency: not enough confident reps to judge (provisional)'
              : 'Consistency: ${c.score} / 100 (provisional)',
          style: const TextStyle(color: Rs.textSecondary, fontSize: 12),
        ),
        for (final f in c.flags)
          Text('• $f',
              style:
                  const TextStyle(color: Rs.textSecondary, fontSize: 11)),
      ]),
    );
  }
}
