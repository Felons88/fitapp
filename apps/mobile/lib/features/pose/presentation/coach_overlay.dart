/// F01/F04 — coaching overlay widgets driven entirely by [CoachFrame].
///
/// Deliberately skeleton-free: nothing here draws landmarks, and no raw pose
/// data is available to draw (privacy boundary — structured events only,
/// ai/01-pose.md). The camera preview widget itself is NOT in this layer; it
/// arrives with the native pose plugin and will sit underneath this overlay
/// in a Stack once a real [PoseEstimator] exists.
library;

import 'package:flutter/material.dart';

import '../../../design/tokens.dart';
import '../../../design/widgets.dart';
import '../domain/exercise_rules.dart';
import '../domain/pose.dart';
import '../domain/rep_counter.dart';
import '../pipeline/coaching_session.dart';

/// Renders the latest [CoachFrame]: rep count, phase indicator, cue banner,
/// LOST and unarmed states. Shows the [CoachCalibrationCard] while the
/// counter is still unarmed (athlete hasn't reached the start position).
class CoachOverlay extends StatelessWidget {
  const CoachOverlay({super.key, required this.frame, required this.rule});

  final CoachFrame frame;
  final ExerciseRule rule;

  String get _statusLabel => switch (frame.phase) {
        RepPhase.unarmed => 'Position yourself in frame',
        RepPhase.lost => 'Tracking lost — step back into frame',
        _ => 'Tracking',
      };

  String get _phaseDetail => switch (frame.phase) {
        RepPhase.top => 'at the top — begin the rep',
        RepPhase.descending => 'lowering',
        RepPhase.bottom => 'at the bottom',
        RepPhase.ascending => 'rising back up',
        _ => '',
      };

  @override
  Widget build(BuildContext context) {
    final lost = frame.phase == RepPhase.lost;
    return Semantics(
      label:
          'Coach overlay. ${frame.repCount} reps counted. Status: $_statusLabel.',
      container: true,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        RsCard(
          semanticLabel:
              'Rep count ${frame.repCount}, status $_statusLabel',
          highlight: !lost,
          child: Column(children: [
            Text('${frame.repCount}',
                style: const TextStyle(
                    fontSize: 56, fontWeight: FontWeight.w800, color: Rs.lime)),
            const Text('Reps',
                style: TextStyle(color: Rs.textSecondary, fontSize: 12)),
            const SizedBox(height: Rs.s2),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(
                lost
                    ? Icons.videocam_off_outlined
                    : frame.tracking == TrackingState.tracking
                        ? Icons.center_focus_strong
                        : Icons.person_search_outlined,
                size: 18,
                color: lost ? Rs.danger : Rs.textSecondary,
              ),
              const SizedBox(width: Rs.s2),
              Flexible(
                child: Text(
                  _statusLabel,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: lost ? Rs.danger : Rs.text,
                  ),
                ),
              ),
            ]),
            if (_phaseDetail.isNotEmpty)
              Text(_phaseDetail,
                  style:
                      const TextStyle(color: Rs.textSecondary, fontSize: 12)),
          ]),
        ),
        if (frame.lastCue case final cue?) ...[
          const SizedBox(height: Rs.s3),
          Semantics(
            label: 'Coach cue: $cue',
            liveRegion: true,
            child: Container(
              padding: const EdgeInsets.all(Rs.s3),
              decoration: BoxDecoration(
                color: Rs.surfaceLow,
                borderRadius: BorderRadius.circular(Rs.rMd),
                border: Border.all(color: Rs.lime),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Coach cue — provisional',
                        style: TextStyle(
                            color: Rs.textSecondary,
                            fontSize: 11,
                            fontWeight: FontWeight.w600)),
                    const SizedBox(height: Rs.s1),
                    Text(cue, style: const TextStyle(fontSize: 15)),
                  ]),
            ),
          ),
        ],
        if (frame.phase == RepPhase.unarmed) ...[
          const SizedBox(height: Rs.s4),
          CoachCalibrationCard(rule: rule),
        ],
      ]),
    );
  }
}

/// Pre-session / unarmed guidance: which camera views the exercise supports
/// and which landmarks must be visible before tracking can arm
/// (ai/02-calibration.md, ai/12-exercises.md).
class CoachCalibrationCard extends StatelessWidget {
  const CoachCalibrationCard({super.key, required this.rule});

  final ExerciseRule rule;

  @override
  Widget build(BuildContext context) {
    return RsCard(
      semanticLabel:
          'Camera setup: ${rule.views.map((v) => v.hint).join('. ')}',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Row(children: [
          Icon(Icons.videocam_outlined, color: Rs.lime, size: 20),
          SizedBox(width: Rs.s2),
          Text('Camera setup',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        ]),
        const SizedBox(height: Rs.s2),
        for (final v in rule.views) ...[
          Text('${v.view} view — ${v.hint}',
              style: const TextStyle(color: Rs.text, fontSize: 13)),
          const SizedBox(height: Rs.s1),
          const Text('Required landmarks',
              style: TextStyle(color: Rs.textSecondary, fontSize: 11)),
          const SizedBox(height: Rs.s1),
          Wrap(spacing: Rs.s2, runSpacing: Rs.s1, children: [
            for (final j in v.requiredLandmarks) _LandmarkChip(joint: j),
          ]),
          const SizedBox(height: Rs.s2),
        ],
      ]),
    );
  }
}

class _LandmarkChip extends StatelessWidget {
  const _LandmarkChip({required this.joint});

  final Joint joint;

  String get _label =>
      '${joint.name[0].toUpperCase()}${joint.name.substring(1)}';

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Required landmark: $_label',
      child: Container(
        padding:
            const EdgeInsets.symmetric(horizontal: Rs.s2, vertical: Rs.s1),
        decoration: BoxDecoration(
          color: Rs.surface,
          borderRadius: BorderRadius.circular(Rs.rSm),
          border: Border.all(color: Rs.outline),
        ),
        child: Text(_label,
            style: const TextStyle(fontSize: 11, color: Rs.text)),
      ),
    );
  }
}
