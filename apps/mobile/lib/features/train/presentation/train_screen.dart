import 'dart:async';
import 'package:flutter/material.dart';
import '../../../design/tokens.dart';
import '../../../design/widgets.dart';
import '../../offline/journal.dart'
    show Journal, JournalOp, OpStatus, newUuid;
import '../../offline/pending_workout.dart';
import '../../offline/sync.dart';
import '../domain/rest_timer.dart';
import '../domain/workout_draft.dart';
import '../progression_service.dart';
import '../rest_service.dart';
import 'coach_suggestion_card.dart';

/// Active session editor matching references/03-workout-tracker.png.
///
/// When [pendingWorkouts] is wired (main.dart composition root) a confirmed
/// set is journaled durably BEFORE any network call via
/// [PendingWorkoutJournal.enqueueConfirmedEntry], then [syncEngine] drains it
/// FIFO — an offline confirm survives app death and replays exactly once
/// (`Idempotency-Key` dedupe). The banner under the header reports the
/// journal's real state (queued ops, a blocked or failed drain, server-won
/// conflicts) — never a connectivity guess. Without a journal (widget tests)
/// the editor runs in-memory only.
class TrainScreen extends StatefulWidget {
  const TrainScreen({
    super.key,
    this.pendingWorkouts,
    this.syncEngine,
    this.progression,
    this.restCoach,
    this.workoutId,
    this.exerciseId,
  });

  final PendingWorkoutJournal? pendingWorkouts;
  final SyncEngine? syncEngine;

  /// F17 — when wired, a 'Coach suggestion' card asks the server for a
  /// bounded, advisory progression for [exerciseId]. Null hides the card.
  final ProgressionService? progression;

  /// F08 — when wired, the rest bar offers an on-demand 'Coach rest' hint
  /// (POST /v1/rest/suggest). Advisory only; 'Use' retargets the timer.
  final RestCoachService? restCoach;

  /// Server ids for the session/exercise being edited. Until the workout API
  /// lands they default to fresh client UUIDs — replay paths stay stable.
  final String? workoutId;
  final String? exerciseId;

  @override
  State<TrainScreen> createState() => _TrainScreenState();
}

class _TrainScreenState extends State<TrainScreen> {
  final _clock = Stopwatch()..start();
  late final RestTimer _rest = RestTimer(const Duration(seconds: 90), () => _clock.elapsed);
  Timer? _tick;
  RestAdvice? _restAdvice;
  bool _restLoading = false;

  /// F20 banner state — all derived from the journal/engine, never a
  /// connectivity probe. [Journal] listeners keep the pending/conflict
  /// counts live even when a drain is started elsewhere (sign-in catch-up);
  /// [_lastDrain]/[_drainError] only track drains this screen initiated.
  DrainResult? _lastDrain;
  Object? _drainError;
  bool _draining = false;

  Journal? get _journal => widget.pendingWorkouts?.journal;

  List<JournalOp> get _pendingOps => _journal?.pending ?? const [];

  int get _conflictCount =>
      _journal?.ops.where((o) => o.status == OpStatus.failedConflict).length ??
      0;

  @override
  void initState() {
    super.initState();
    _journal?.addListener(_onJournalChanged);
  }

  @override
  void didUpdateWidget(TrainScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pendingWorkouts?.journal != _journal) {
      oldWidget.pendingWorkouts?.journal.removeListener(_onJournalChanged);
      _journal?.addListener(_onJournalChanged);
    }
  }

  void _onJournalChanged() {
    if (mounted) setState(() {});
  }

  /// Drains the journal and records the outcome for the banner. Guarded
  /// against re-entry — concurrent drains would replay the same ops.
  Future<void> _drain() async {
    final engine = widget.syncEngine;
    if (engine == null || _draining) return;
    setState(() => _draining = true);
    try {
      final result = await engine.drain();
      if (!mounted) return;
      setState(() {
        _lastDrain = result;
        _drainError = null;
        _draining = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _drainError = e;
        _draining = false;
      });
    }
  }

  Future<void> _askRest() async {
    final svc = widget.restCoach;
    if (svc == null || _restLoading) return;
    setState(() => _restLoading = true);
    try {
      final a = await svc.suggest(goal: 'strength', exerciseId: _exerciseId);
      if (mounted) setState(() => _restAdvice = a);
    } catch (_) {
      if (mounted) setState(() => _restAdvice = null);
    } finally {
      if (mounted) setState(() => _restLoading = false);
    }
  }

  void _useRestAdvice() {
    final a = _restAdvice;
    if (a == null) return;
    _rest.retarget(Duration(seconds: a.recommendedSec));
    _tick ??= Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (!mounted) return;
      setState(() {});
      if (!_rest.active && !_rest.isPaused) { _tick?.cancel(); _tick = null; }
    });
    setState(() {});
  }
  ExerciseDraft _draft = ExerciseDraft(
    name: 'Bench Press',
    unit: WeightUnit.lb,
    sets: const [
      SetEntry(index: 1, weight: 135, reps: 12),
      SetEntry(index: 2, weight: 135, reps: 12),
      SetEntry(index: 3, weight: 145, reps: 10),
      SetEntry(index: 4, weight: 145, reps: 10),
    ],
  );
  late final String _workoutId = widget.workoutId ?? newUuid();
  late final String _exerciseId = widget.exerciseId ?? newUuid();

  /// Write-ahead point for a set confirm: journal first (durable), then let
  /// the engine replay it. Never awaits the drain — the UI stays local-first.
  Future<void> _journalConfirmed(int i) async {
    final pending = widget.pendingWorkouts;
    if (pending == null) return;
    await pending.enqueueConfirmedEntry(
      workoutId: _workoutId,
      exerciseId: _exerciseId,
      entry: _draft.sets[i],
      unit: _draft.unit,
    );
    unawaited(_drain());
  }

  double get _step => _draft.unit == WeightUnit.lb ? 5 : 2.5;
  String get _u => _draft.unit.name;

  void _apply(ExerciseDraft d, {bool startRest = false}) {
    setState(() => _draft = d);
    if (startRest) {
      _rest.start();
      _tick ??= Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (!mounted) return;
        setState(() {});
        if (!_rest.active && !_rest.isPaused) { _tick?.cancel(); _tick = null; }
      });
    }
  }

  @override
  void dispose() {
    _journal?.removeListener(_onJournalChanged);
    _tick?.cancel();
    super.dispose();
  }

  String _fmt(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  /// F20 — the honest sync banner. Returns null when the journal has nothing
  /// to report: queued ops, a drain this screen saw blocked/fail, a recorded
  /// send error on a pending op, or server-won conflicts all surface.
  Widget? _syncBanner() {
    final pending = _pendingOps;
    final conflicts = _conflictCount;
    // Blocked/failed drain outcomes only matter while ops remain queued —
    // once pending empties (drained here or elsewhere) they're stale.
    final blocked = _lastDrain != null &&
        !_lastDrain!.fullyDrained &&
        pending.isNotEmpty;
    final drainFailed = _drainError != null && pending.isNotEmpty;
    if (pending.isEmpty && conflicts == 0 && !drainFailed) {
      return null;
    }
    final authBlocked = blocked && _lastDrain?.blockerReason == 'auth_denied';
    final stalled = pending.any((o) => o.lastError != null);
    final n = pending.length;
    final lines = <String>[
      if (_draining)
        'Syncing $n pending ${n == 1 ? 'change' : 'changes'}…'
      else if (n > 0)
        '$n ${n == 1 ? 'change' : 'changes'} waiting to sync',
      if (authBlocked)
        'Sign in to send them.'
      else if (drainFailed)
        'Last sync failed — try again.'
      else if (blocked)
        'Sync paused — could not reach the server.'
      else if (stalled && !_draining)
        'Last attempt failed — retrying automatically.',
      if (conflicts > 0)
        '$conflicts ${conflicts == 1 ? 'change was' : 'changes were'} '
            'replaced by newer server versions.',
    ];
    return _SyncBanner(
      lines: lines,
      draining: _draining,
      canRetry: n > 0 && widget.syncEngine != null && !_draining,
      onRetry: _drain,
    );
  }

  @override
  Widget build(BuildContext context) {
    final pct = (_draft.progress * 100).round();
    final banner = _syncBanner();
    return SafeArea(
      child: ListView(padding: const EdgeInsets.all(Rs.s4), children: [
        const Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [RsLogo()]),
        if (banner != null) ...[
          const SizedBox(height: Rs.s3),
          banner,
        ],
        const SizedBox(height: Rs.s4),
        const Text('WORKOUT', style: TextStyle(color: Rs.textSecondary, fontSize: 12, letterSpacing: 1)),
        const Text('Upper Body Strength', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800)),
        const SizedBox(height: Rs.s3),
        RsCard(
          semanticLabel: 'Workout progress $pct percent, ${_draft.confirmedCount} of ${_draft.sets.length} sets confirmed',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              const Text('Workout Progress', style: TextStyle(fontWeight: FontWeight.w700)),
              Text('$pct%', style: const TextStyle(color: Rs.lime, fontWeight: FontWeight.w800)),
            ]),
            const SizedBox(height: Rs.s2),
            ClipRRect(borderRadius: BorderRadius.circular(8), child: LinearProgressIndicator(value: _draft.progress, minHeight: 10, color: Rs.lime, backgroundColor: Rs.outline)),
          ]),
        ),
        const SizedBox(height: Rs.s3),
        RsCard(
          highlight: true,
          child: Column(children: [
            Row(children: [
              Expanded(child: Text(_draft.name, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800))),
              SegmentedButton<WeightUnit>(
                showSelectedIcon: false,
                segments: const [ButtonSegment(value: WeightUnit.kg, label: Text('kg')), ButtonSegment(value: WeightUnit.lb, label: Text('lb'))],
                selected: {_draft.unit},
                onSelectionChanged: (s) => _apply(_draft.switchUnit(s.first)),
              ),
            ]),
            const SizedBox(height: Rs.s2),
            const _HeaderRow(),
            for (var i = 0; i < _draft.sets.length; i++) _SetRow(
              entry: _draft.sets[i], unit: _u,
              onWeight: (d) => _apply(_draft.adjustWeight(i, d * _step)),
              onReps: (d) => _apply(_draft.adjustReps(i, d)),
              onToggle: () {
                final was = _draft.sets[i].confirmed;
                _apply(_draft.toggleConfirm(i), startRest: !was);
                // Only a fresh confirm produces a mutation; un-confirming is
                // a local draft change, not a server op.
                if (!was) unawaited(_journalConfirmed(i));
              },
            ),
            const SizedBox(height: Rs.s2),
            _RestBar(timer: _rest, fmt: _fmt, onPause: () => setState(() => _rest.isPaused ? _rest.resume() : _rest.pause()), onSkip: () => setState(_rest.skip)),
            if (widget.restCoach != null)
              _RestHint(
                advice: _restAdvice,
                loading: _restLoading,
                onAsk: _askRest,
                onUse: _restAdvice == null ? null : _useRestAdvice,
              ),
            if (_draft.canUndo) Align(alignment: Alignment.centerRight, child: TextButton.icon(onPressed: () => _apply(_draft.undo()), icon: const Icon(Icons.undo), label: const Text('Undo last change'))),
          ]),
        ),
        const SizedBox(height: Rs.s3),
        RsCard(semanticLabel: 'Volume ${_draft.volume.round()} $_u', child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          const Text('Confirmed volume', style: TextStyle(color: Rs.textSecondary)),
          Text('${_draft.volume.round()} $_u', style: const TextStyle(fontWeight: FontWeight.w800)),
        ])),
        const SizedBox(height: Rs.s3),
        CoachSuggestionCard(service: widget.progression, exerciseId: _exerciseId),
        const SizedBox(height: Rs.s4),
        const RsUnavailable(icon: Icons.videocam_outlined, title: 'AI Camera', subtitle: 'Unlocks per exercise after validation. Manual logging works now.'),
      ]),
    );
  }
}

class _RestHint extends StatelessWidget {
  const _RestHint({required this.advice, required this.loading, required this.onAsk, required this.onUse});
  final RestAdvice? advice;
  final bool loading;
  final VoidCallback onAsk;
  final VoidCallback? onUse;
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: Rs.s2),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (advice != null)
          Text('Coach rest: ${advice!.recommendedSec}s — ${advice!.rationale}',
              style: const TextStyle(color: Rs.textSecondary, fontSize: 12)),
        Row(children: [
          TextButton.icon(
            onPressed: loading ? null : onAsk,
            icon: const Icon(Icons.psychology_outlined, size: 18),
            label: Text(loading ? 'Asking…' : (advice == null ? 'Coach rest' : 'Ask again')),
          ),
          if (advice != null)
            TextButton(onPressed: onUse, child: const Text('Use')),
        ]),
      ]),
    );
  }
}

class _HeaderRow extends StatelessWidget {
  const _HeaderRow();
  @override
  Widget build(BuildContext context) => const Padding(
        padding: EdgeInsets.symmetric(vertical: Rs.s1),
        child: Row(children: [
          SizedBox(width: 28, child: Text('Set', style: TextStyle(color: Rs.textSecondary, fontSize: 12))),
          Expanded(flex: 5, child: Center(child: Text('Weight', style: TextStyle(color: Rs.textSecondary, fontSize: 12)))),
          Expanded(flex: 4, child: Center(child: Text('Reps', style: TextStyle(color: Rs.textSecondary, fontSize: 12)))),
          SizedBox(width: Rs.minTarget, child: Center(child: Text('Done', style: TextStyle(color: Rs.textSecondary, fontSize: 12)))),
        ]),
      );
}

class _Stepper extends StatelessWidget {
  const _Stepper({required this.label, required this.value, required this.onChange});
  final String label, value;
  final void Function(int dir) onChange;
  @override
  Widget build(BuildContext context) => Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        IconButton(tooltip: 'Decrease $label', constraints: const BoxConstraints.tightFor(width: Rs.minTarget, height: Rs.minTarget), onPressed: () => onChange(-1), icon: const Icon(Icons.remove)),
        Semantics(label: '$label $value', excludeSemantics: true, child: SizedBox(width: 44, child: Text(value, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)))),
        IconButton(tooltip: 'Increase $label', constraints: const BoxConstraints.tightFor(width: Rs.minTarget, height: Rs.minTarget), onPressed: () => onChange(1), icon: const Icon(Icons.add)),
      ]);
}

class _SetRow extends StatelessWidget {
  const _SetRow({required this.entry, required this.unit, required this.onWeight, required this.onReps, required this.onToggle});
  final SetEntry entry;
  final String unit;
  final void Function(int) onWeight, onReps;
  final VoidCallback onToggle;
  @override
  Widget build(BuildContext context) {
    final w = entry.weight == entry.weight.roundToDouble() ? entry.weight.round().toString() : entry.weight.toStringAsFixed(1);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      decoration: BoxDecoration(color: entry.confirmed ? Rs.lime.withValues(alpha: 0.14) : Colors.transparent, borderRadius: BorderRadius.circular(Rs.rSm)),
      child: Row(children: [
        SizedBox(width: 28, child: Text('${entry.index}', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700))),
        Expanded(flex: 5, child: _Stepper(label: 'Set ${entry.index} weight in $unit', value: w, onChange: onWeight)),
        Expanded(flex: 4, child: _Stepper(label: 'Set ${entry.index} reps', value: '${entry.reps}', onChange: onReps)),
        SizedBox(
          width: Rs.minTarget,
          height: Rs.minTarget,
          child: IconButton(
            tooltip: entry.confirmed ? 'Unconfirm set ${entry.index}' : 'Confirm set ${entry.index}',
            onPressed: onToggle,
            icon: Icon(entry.confirmed ? Icons.check_circle : Icons.radio_button_unchecked, color: entry.confirmed ? Rs.lime : Rs.textSecondary, size: 28),
          ),
        ),
      ]),
    );
  }
}

/// F20 offline banner — renders only journal/engine truth passed in by the
/// screen: queued ops, drain outcome and server-won conflicts. No fake
/// connectivity detection.
class _SyncBanner extends StatelessWidget {
  const _SyncBanner({
    required this.lines,
    required this.draining,
    required this.canRetry,
    required this.onRetry,
  });

  final List<String> lines;
  final bool draining;
  final bool canRetry;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return RsCard(
      semanticLabel: 'Sync status: ${lines.join(' ')}',
      child: Row(children: [
        Icon(
          draining ? Icons.sync : Icons.cloud_off_outlined,
          color: Rs.lime,
          size: 22,
        ),
        const SizedBox(width: Rs.s3),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final line in lines)
              Text(line,
                  style: const TextStyle(
                      color: Rs.textSecondary, fontSize: 13)),
          ]),
        ),
        if (canRetry)
          Semantics(
            label: 'Sync now',
            button: true,
            child: FilledButton.tonal(
              onPressed: onRetry,
              style: FilledButton.styleFrom(
                minimumSize: const Size(Rs.minTarget, Rs.minTarget),
              ),
              child: const Text('Sync now'),
            ),
          ),
      ]),
    );
  }
}

class _RestBar extends StatelessWidget {
  const _RestBar({required this.timer, required this.fmt, required this.onPause, required this.onSkip});
  final RestTimer timer;
  final String Function(Duration) fmt;
  final VoidCallback onPause, onSkip;
  @override
  Widget build(BuildContext context) {
    final left = timer.remaining;
    final on = timer.active || timer.isPaused;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Rs.s3, vertical: Rs.s2),
      decoration: BoxDecoration(border: Border.all(color: Rs.outline), borderRadius: BorderRadius.circular(Rs.rMd)),
      child: Row(children: [
        const Icon(Icons.timer_outlined, color: Rs.lime),
        const SizedBox(width: Rs.s2),
        Semantics(label: on ? 'Rest remaining ${fmt(left)}' : 'No rest running', excludeSemantics: true, child: Text(on ? fmt(left) : '--:--', style: const TextStyle(color: Rs.lime, fontSize: 24, fontWeight: FontWeight.w800))),
        const Spacer(),
        IconButton(tooltip: timer.isPaused ? 'Resume rest' : 'Pause rest', onPressed: on ? onPause : null, icon: Icon(timer.isPaused ? Icons.play_arrow : Icons.pause)),
        IconButton(tooltip: 'Skip rest', onPressed: on ? onSkip : null, icon: const Icon(Icons.skip_next)),
      ]),
    );
  }
}
