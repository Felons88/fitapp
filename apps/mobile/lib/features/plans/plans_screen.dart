/// F16 — smart exercise substitutions over the user's plans.
///
/// `GET /v1/plans` lists the caller's plans (including the ones program
/// enrollment creates — F19). A plan pushes [PlanDetailScreen]
/// (`GET /v1/plans/:id`), which renders the plan-day exercise list with a
/// Swap action per entry. Swap opens a substitutes sheet
/// (`GET /v1/exercises/:id/substitutes`, filterable by reason); confirming a
/// candidate POSTs the swap guarded by `If-Match: "<plan.version>"`. A 409
/// means the plan changed elsewhere — the screen says 'Plan changed' and
/// refetches instead of retrying a stale mutation. Provisional candidates
/// keep their flag visible; a 422 (no published rule) surfaces verbatim.
///
/// Exercise names come from the optional [CatalogService]; without it the
/// honest fallback is a shortened exercise id — never a fabricated name.
///
/// Pushed from the Progress tab and deep-linkable via `/plans` and
/// `/plans/:id`.
library;

import 'package:flutter/material.dart';

import '../../core/api/repsense_api.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import '../library/catalog_service.dart';
import 'plans_service.dart';

String _prettyReason(String code) => switch (code) {
      SubstituteReasons.equipment => 'Equipment',
      SubstituteReasons.injury => 'Injury',
      SubstituteReasons.preference => 'Preference',
      _ => code,
    };

String _shortId(String id) =>
    id.length > 8 ? id.substring(0, 8) : id;

class PlansScreen extends StatefulWidget {
  const PlansScreen({super.key, this.service, this.catalog});

  /// Null only when no [RepSenseApi] was wired; renders "not connected".
  final PlansService? service;

  /// Resolves exercise names on the detail screen; null falls back to ids.
  final CatalogService? catalog;

  @override
  State<PlansScreen> createState() => _PlansScreenState();
}

class _PlansScreenState extends State<PlansScreen> {
  List<Plan>? _plans;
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
      final plans = await service.fetchPlans();
      if (!mounted) return;
      setState(() {
        _plans = plans;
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

  Future<void> _open(Plan plan) async {
    final service = widget.service;
    if (service == null) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => PlanDetailScreen(
        service: service,
        planId: plan.id,
        catalog: widget.catalog,
      ),
    ));
    // A swap inside the detail may have archived/changed nothing about this
    // list, but versions drift — a cheap reload keeps row versions honest.
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(backgroundColor: Rs.bg, title: const Text('Plans')),
      body: _body(),
    );
  }

  Widget _body() {
    if (widget.service == null) {
      return const SafeArea(
        child: Center(
          child: RsUnavailable(
            icon: Icons.cloud_off_outlined,
            title: 'Plans not connected',
            subtitle: 'No API client is configured for this session.',
          ),
        ),
      );
    }
    final plans = _plans;
    if (_loading && plans == null) {
      return const SafeArea(child: RsLoading(label: 'Loading plans'));
    }
    if (_error != null && plans == null) {
      return SafeArea(child: RsErrorView(message: _error!, onRetry: _load));
    }
    if (plans == null) return const SizedBox.shrink();

    return SafeArea(
      child: RefreshIndicator(
        color: Rs.lime,
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(Rs.s4),
          children: [
            const Text(
              'Your workout plans — including ones created by program '
              'enrollment. Open a plan to swap exercises.',
              style: TextStyle(color: Rs.textSecondary, fontSize: 12),
            ),
            const SizedBox(height: Rs.s3),
            if (plans.isEmpty)
              const RsCard(
                semanticLabel: 'No plans yet',
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.calendar_view_week_outlined,
                      color: Rs.lime, size: 30),
                  SizedBox(height: Rs.s2),
                  Text('No plans yet',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  SizedBox(height: Rs.s1),
                  Text(
                    'Enroll in a program or create a plan to get started.',
                    textAlign: TextAlign.center,
                    style:
                        TextStyle(color: Rs.textSecondary, fontSize: 12),
                  ),
                ]),
              )
            else
              for (final p in plans)
                Padding(
                  padding: const EdgeInsets.only(bottom: Rs.s3),
                  child: RsCard(
                    semanticLabel:
                        'Plan ${p.name}, ${p.days.length} days',
                    onTap: () => _open(p),
                    child: Row(children: [
                      const Icon(Icons.calendar_view_week_outlined,
                          color: Rs.lime),
                      const SizedBox(width: Rs.s2),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(p.name,
                                style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700)),
                            Text(
                              '${p.days.length} days'
                              '${p.goal != null ? ' • ${p.goal}' : ''}',
                              style: const TextStyle(
                                  color: Rs.textSecondary, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.chevron_right,
                          color: Rs.textSecondary),
                    ]),
                  ),
                ),
            const SizedBox(height: Rs.s6),
          ],
        ),
      ),
    );
  }
}

/// One plan's day-by-day exercise list with per-entry Swap actions.
///
/// [Plan.version] is captured at load and echoed as `If-Match` on every
/// swap; each successful swap adopts the envelope's new version so
/// consecutive swaps stay valid. A 409 shows 'Plan changed — reloading
/// latest' and refetches `GET /v1/plans/:id`.
class PlanDetailScreen extends StatefulWidget {
  const PlanDetailScreen({
    super.key,
    this.service,
    required this.planId,
    this.catalog,
  });

  final PlansService? service;
  final String planId;
  final CatalogService? catalog;

  @override
  State<PlanDetailScreen> createState() => _PlanDetailScreenState();
}

class _PlanDetailScreenState extends State<PlanDetailScreen> {
  Plan? _plan;
  Map<String, String> _names = const {};
  String? _error;
  String? _notice;
  bool _loading = false;
  bool _busy = false;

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
      final plan = await service.fetchPlan(widget.planId);
      var names = _names;
      final catalog = widget.catalog;
      if (catalog != null && names.isEmpty) {
        try {
          names = {
            for (final e in await catalog.fetchExercises()) e.id: e.name
          };
        } catch (_) {
          // Names are cosmetic — fall back to shortened ids.
        }
      }
      if (!mounted) return;
      setState(() {
        _plan = plan;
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

  String _name(String exerciseId) =>
      _names[exerciseId] ?? 'Exercise ${_shortId(exerciseId)}';

  /// Swap flow: substitutes sheet → confirm → POST with `If-Match` →
  /// adopt the rewritten entry and the new plan version. A 409 reloads
  /// the plan rather than re-sending a stale mutation.
  Future<void> _swap(PlanDay day, PlanExercise entry) async {
    final service = widget.service;
    final plan = _plan;
    if (service == null || plan == null || _busy) return;

    final picked = await showModalBottomSheet<ExerciseSubstitute>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _SubstitutesSheet(
        service: service,
        exerciseId: entry.exerciseId,
        exerciseName: _name(entry.exerciseId),
      ),
    );
    if (picked == null || !mounted) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Swap exercise?'),
        content: Text(
          'Replace ${_name(entry.exerciseId)} with ${picked.name}'
          '${picked.note != null ? ' — ${picked.note}' : ''}?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Swap'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      final result = await service.substitute(
        planId: plan.id,
        entryId: entry.id,
        toExerciseId: picked.exerciseId,
        reasonCode: picked.reasonCode,
        planVersion: plan.version,
      );
      if (!mounted) return;
      setState(() {
        _plan = plan.copyWith(
          version: result.planVersion,
          days: [
            for (final d in plan.days)
              d.id == day.id
                  ? d.copyWith(exercises: [
                      for (final e in d.exercises)
                        e.id == entry.id ? result.entry : e,
                    ])
                  : d,
          ],
        );
        _busy = false;
        _notice = 'Swapped to ${picked.name}.';
      });
    } on ApiError catch (e) {
      if (!mounted) return;
      if (e.status == 409) {
        // Stale plan version — the plan changed elsewhere. Reload the
        // server-authoritative aggregate instead of retrying the swap.
        setState(() {
          _busy = false;
          _notice = 'Plan changed — reloading latest.';
        });
        await _load();
      } else {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
          backgroundColor: Rs.bg,
          title: Text(_plan?.name ?? 'Plan')),
      body: _body(),
    );
  }

  Widget _body() {
    if (widget.service == null) {
      return const SafeArea(
        child: Center(
          child: RsUnavailable(
            icon: Icons.cloud_off_outlined,
            title: 'Plans not connected',
            subtitle: 'No API client is configured for this session.',
          ),
        ),
      );
    }
    final plan = _plan;
    if (_loading && plan == null) {
      return const SafeArea(child: RsLoading(label: 'Loading plan'));
    }
    if (_error != null && plan == null) {
      return SafeArea(child: RsErrorView(message: _error!, onRetry: _load));
    }
    if (plan == null) return const SizedBox.shrink();

    return SafeArea(
      child: RefreshIndicator(
        color: Rs.lime,
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(Rs.s4),
          children: [
            if (_notice != null)
              Padding(
                padding: const EdgeInsets.only(bottom: Rs.s2),
                child: Text(_notice!,
                    style:
                        const TextStyle(color: Rs.lime, fontSize: 12)),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: Rs.s2),
                child: Text(_error!,
                    style: const TextStyle(
                        color: Rs.danger, fontSize: 12)),
              ),
            if (plan.days.isEmpty)
              const RsCard(
                semanticLabel: 'Plan has no days',
                child: Text(
                  'This plan has no days yet.',
                  style:
                      TextStyle(color: Rs.textSecondary, fontSize: 12),
                ),
              )
            else
              for (final d in plan.days)
                Padding(
                  padding: const EdgeInsets.only(bottom: Rs.s3),
                  child: _DayCard(
                    day: d,
                    nameOf: _name,
                    busy: _busy,
                    onSwap: (entry) => _swap(d, entry),
                  ),
                ),
            const SizedBox(height: Rs.s6),
          ],
        ),
      ),
    );
  }
}

class _DayCard extends StatelessWidget {
  const _DayCard({
    required this.day,
    required this.nameOf,
    required this.busy,
    required this.onSwap,
  });

  final PlanDay day;
  final String Function(String exerciseId) nameOf;
  final bool busy;
  final void Function(PlanExercise entry) onSwap;

  @override
  Widget build(BuildContext context) {
    return RsCard(
      semanticLabel:
          '${day.name}, ${day.exercises.length} exercises',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(day.name,
            style: const TextStyle(
                fontSize: 15, fontWeight: FontWeight.w700)),
        const SizedBox(height: Rs.s2),
        if (day.exercises.isEmpty)
          const Text('No exercises on this day.',
              style:
                  TextStyle(color: Rs.textSecondary, fontSize: 12))
        else
          for (final e in day.exercises)
            Padding(
              padding: const EdgeInsets.only(bottom: Rs.s2),
              child: Row(children: [
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(nameOf(e.exerciseId),
                            style: const TextStyle(fontSize: 13)),
                        Text(
                          '${e.targetSets} sets • ${e.repMin}–${e.repMax} reps'
                          ' • ${e.restSeconds}s rest',
                          style: const TextStyle(
                              color: Rs.textSecondary, fontSize: 11),
                        ),
                      ]),
                ),
                TextButton(
                  onPressed: busy ? null : () => onSwap(e),
                  child: const Text('Swap'),
                ),
              ]),
            ),
      ]),
    );
  }
}

/// Bottom sheet of published substitution candidates for one exercise.
/// Reason chips narrow the list via the route's `?reason=` filter; every
/// candidate shows its reason, any server note, and the provisional flag.
class _SubstitutesSheet extends StatefulWidget {
  const _SubstitutesSheet({
    required this.service,
    required this.exerciseId,
    required this.exerciseName,
  });

  final PlansService service;
  final String exerciseId;
  final String exerciseName;

  @override
  State<_SubstitutesSheet> createState() => _SubstitutesSheetState();
}

class _SubstitutesSheetState extends State<_SubstitutesSheet> {
  List<ExerciseSubstitute>? _subs;
  String? _error;
  String? _reason; // null = unfiltered

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _subs = null;
      _error = null;
    });
    try {
      final subs = await widget.service
          .fetchSubstitutes(widget.exerciseId, reason: _reason);
      if (!mounted) return;
      setState(() => _subs = subs);
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    }
  }

  void _filter(String? reason) {
    _reason = reason;
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final subs = _subs;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: Rs.s4,
          right: Rs.s4,
          top: Rs.s4,
          bottom: MediaQuery.of(context).viewInsets.bottom + Rs.s4,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.7,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Substitutes for ${widget.exerciseName}',
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: Rs.s2),
              Wrap(spacing: Rs.s2, children: [
                ChoiceChip(
                  label: const Text('All'),
                  selected: _reason == null,
                  onSelected: (_) => _filter(null),
                ),
                for (final r in SubstituteReasons.all)
                  ChoiceChip(
                    label: Text(_prettyReason(r)),
                    selected: _reason == r,
                    onSelected: (_) => _filter(r),
                  ),
              ]),
              const SizedBox(height: Rs.s3),
              if (_error != null)
                Expanded(
                  child:
                      RsErrorView(message: _error!, onRetry: _load),
                )
              else if (subs == null)
                const Expanded(
                  child:
                      RsLoading(label: 'Loading substitutes'),
                )
              else if (subs.isEmpty)
                const Expanded(
                  child: Center(
                    child: Text(
                      'No published substitutes for this exercise.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Rs.textSecondary),
                    ),
                  ),
                )
              else
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: subs.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(height: Rs.s2),
                    itemBuilder: (context, i) {
                      final s = subs[i];
                      return RsCard(
                        padding: const EdgeInsets.all(Rs.s3),
                        semanticLabel:
                            'Substitute ${s.name}, reason ${_prettyReason(s.reasonCode)}'
                            '${s.provisional ? ', provisional' : ''}',
                        onTap: () => Navigator.of(context).pop(s),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(children: [
                              Expanded(
                                child: Text(s.name,
                                    style: const TextStyle(
                                        fontWeight:
                                            FontWeight.w700)),
                              ),
                              _Tag(_prettyReason(s.reasonCode),
                                  color: Rs.lime),
                              if (s.provisional) ...[
                                const SizedBox(width: Rs.s2),
                                const _Tag('Provisional',
                                    color: Rs.textSecondary),
                              ],
                            ]),
                            if (s.note != null) ...[
                              const SizedBox(height: Rs.s1),
                              Text(s.note!,
                                  style: const TextStyle(
                                      color: Rs.textSecondary,
                                      fontSize: 12)),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.text, {required this.color});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding:
          const EdgeInsets.symmetric(horizontal: Rs.s2, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(Rs.rSm),
        border: Border.all(color: color),
      ),
      child: Text(text,
          style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.w700)),
    );
  }
}
