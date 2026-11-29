/// F14 — interactive muscle anatomy map.
///
/// `/v1/muscles` powers a grid of real, data-driven tap targets — one card
/// per muscle with its published exercise counts split by role (primary vs
/// secondary, per the F14 contract). A Front/Back/All segmented control
/// narrows the grid via a lookup of well-known muscle slugs; muscles the
/// lookup doesn't know are only shown under All and the grouping is labeled
/// as a guide — no anatomical claim is made for unmapped slugs.
///
/// Tapping a muscle opens an exercises sheet (`/v1/muscles/:m/exercises`,
/// already primary-first). Tapping an exercise opens an info sheet showing
/// exactly the fields that endpoint returns — there is no exercise detail
/// route in the app yet, so the sheet points at the Library tab for the full
/// catalog row instead of fabricating instructions or media.
///
/// Pushed as a full-screen route from the Progress tab and deep-linkable via
/// `/anatomy`.
library;

import 'package:flutter/material.dart';

import '../../core/api/repsense_api.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import 'anatomy_service.dart';

/// Which side of the body a muscle is usually shown on. Free-text muscle
/// slugs come from `exercise_muscles`; only well-known slugs are mapped —
/// anything else stays visible under 'All' and the UI labels the grouping a
/// guide rather than claiming a precise anatomy mapping.
const _frontMuscles = {
  'chest',
  'pectorals',
  'abs',
  'abdominals',
  'core',
  'obliques',
  'quads',
  'quadriceps',
  'biceps',
  'front_delts',
  'anterior_delts',
  'delts',
  'deltoids',
  'shoulders',
  'hip_flexors',
  'adductors',
  'forearms',
  'tibialis',
  'neck',
};

const _backMuscles = {
  'lats',
  'latissimus_dorsi',
  'traps',
  'trapezius',
  'rhomboids',
  'rear_delts',
  'posterior_delts',
  'erectors',
  'erector_spinae',
  'lower_back',
  'upper_back',
  'back',
  'glutes',
  'hamstrings',
  'calves',
  'triceps',
  'rotator_cuff',
};

enum _Side { all, front, back }

String _pretty(String slug) => slug
    .split('_')
    .where((p) => p.isNotEmpty)
    .map((p) => p[0].toUpperCase() + p.substring(1))
    .join(' ');

class AnatomyScreen extends StatefulWidget {
  const AnatomyScreen({super.key, this.service});

  /// Null only when no [RepSenseApi] was wired; renders "not connected".
  final AnatomyService? service;

  @override
  State<AnatomyScreen> createState() => _AnatomyScreenState();
}

class _AnatomyScreenState extends State<AnatomyScreen> {
  List<MuscleSummary>? _muscles;
  String? _error;
  bool _loading = false;
  _Side _side = _Side.all;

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
      final muscles = await service.fetchMuscles();
      if (!mounted) return;
      setState(() {
        _muscles = muscles;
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

  List<MuscleSummary> get _visible {
    final all = _muscles ?? const [];
    return switch (_side) {
      _Side.all => all,
      _Side.front => [for (final m in all) if (_frontMuscles.contains(m.muscle)) m],
      _Side.back => [for (final m in all) if (_backMuscles.contains(m.muscle)) m],
    };
  }

  void _openMuscle(MuscleSummary muscle) {
    final service = widget.service;
    if (service == null) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _MuscleExercisesSheet(service: service, muscle: muscle),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Rs.bg,
        title: const Text('Muscle map'),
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
            title: 'Muscle map not connected',
            subtitle: 'No API client is configured for this session.',
          ),
        ),
      );
    }
    final muscles = _muscles;
    if (_loading && muscles == null) {
      return const SafeArea(child: RsLoading(label: 'Loading muscle map'));
    }
    if (_error != null && muscles == null) {
      return SafeArea(child: RsErrorView(message: _error!, onRetry: _load));
    }
    if (muscles == null) return const SizedBox.shrink();

    final visible = _visible;
    return SafeArea(
      child: RefreshIndicator(
        color: Rs.lime,
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(Rs.s4),
          children: [
            const Text('Tap a muscle to see its exercises.',
                style: TextStyle(color: Rs.textSecondary, fontSize: 12)),
            const SizedBox(height: Rs.s3),
            Center(
              child: Semantics(
                label: 'Filter muscles by body side',
                child: SegmentedButton<_Side>(
                  segments: const [
                    ButtonSegment(
                        value: _Side.front,
                        label: Text('Front'),
                        icon: Icon(Icons.front_hand_outlined)),
                    ButtonSegment(
                        value: _Side.back,
                        label: Text('Back'),
                        icon: Icon(Icons.back_hand_outlined)),
                    ButtonSegment(
                        value: _Side.all,
                        label: Text('All'),
                        icon: Icon(Icons.accessibility_new_outlined)),
                  ],
                  selected: {_side},
                  onSelectionChanged: (s) =>
                      setState(() => _side = s.first),
                ),
              ),
            ),
            const SizedBox(height: Rs.s2),
            const Text(
              'Front/back grouping is a guide based on common muscle names.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Rs.textSecondary, fontSize: 11),
            ),
            const SizedBox(height: Rs.s4),
            if (muscles.isEmpty)
              const _EmptyMuscles()
            else if (visible.isEmpty)
              Padding(
                padding: const EdgeInsets.all(Rs.s4),
                child: Text(
                  'No ${_side.name} muscles in the catalog — try All.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Rs.textSecondary),
                ),
              )
            else
              GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: Rs.s3,
                crossAxisSpacing: Rs.s3,
                childAspectRatio: 1.35,
                children: [
                  for (final m in visible)
                    _MuscleCard(
                      muscle: m,
                      onTap: () => _openMuscle(m),
                    ),
                ],
              ),
            const SizedBox(height: Rs.s6),
          ],
        ),
      ),
    );
  }
}

class _EmptyMuscles extends StatelessWidget {
  const _EmptyMuscles();

  @override
  Widget build(BuildContext context) {
    return const RsCard(
      semanticLabel: 'No muscles in the catalog',
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.accessibility_new_outlined, color: Rs.lime, size: 30),
        SizedBox(height: Rs.s2),
        Text('No muscles yet',
            style: TextStyle(fontWeight: FontWeight.w700)),
        SizedBox(height: Rs.s1),
        Text(
          'Muscle data appears once exercises are published to the catalog.',
          textAlign: TextAlign.center,
          style: TextStyle(color: Rs.textSecondary, fontSize: 12),
        ),
      ]),
    );
  }
}

/// One data-driven tap target on the map: muscle name plus its primary and
/// secondary exercise counts so the two roles stay distinguishable.
class _MuscleCard extends StatelessWidget {
  const _MuscleCard({required this.muscle, required this.onTap});

  final MuscleSummary muscle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return RsCard(
      padding: const EdgeInsets.all(Rs.s3),
      semanticLabel:
          'Muscle ${_pretty(muscle.muscle)}, ${muscle.totalExercises} exercises',
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            _pretty(muscle.muscle),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: Rs.s1),
          Text(
            [
              if (muscle.primaryExercises > 0)
                '${muscle.primaryExercises} primary',
              if (muscle.secondaryExercises > 0)
                '${muscle.secondaryExercises} secondary',
              if (muscle.totalExercises == 0) 'No exercises',
            ].join(' • '),
            style: const TextStyle(color: Rs.textSecondary, fontSize: 11),
          ),
        ],
      ),
    );
  }
}

/// Bottom sheet listing a muscle's published exercises (server orders
/// primary first; the list preserves that). Tapping one opens the info
/// sheet — the endpoint returns only id/slug/name/pattern/difficulty/role,
/// so the sheet shows those fields honestly and points at the Library tab
/// rather than fabricating the rest of the catalog row.
class _MuscleExercisesSheet extends StatefulWidget {
  const _MuscleExercisesSheet({required this.service, required this.muscle});

  final AnatomyService service;
  final MuscleSummary muscle;

  @override
  State<_MuscleExercisesSheet> createState() => _MuscleExercisesSheetState();
}

class _MuscleExercisesSheetState extends State<_MuscleExercisesSheet> {
  List<MuscleExercise>? _exercises;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final list =
          await widget.service.fetchMuscleExercises(widget.muscle.muscle);
      if (!mounted) return;
      setState(() => _exercises = list);
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    }
  }

  void _openExercise(MuscleExercise exercise) {
    showModalBottomSheet<void>(
      context: context,
      builder: (_) => _ExerciseInfoSheet(
        exercise: exercise,
        muscle: widget.muscle.muscle,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final exercises = _exercises;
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
              Text(
                '${_pretty(widget.muscle.muscle)} exercises',
                style: const TextStyle(
                    fontSize: 18, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: Rs.s2),
              const Text('Primary movers first, then secondary.',
                  style:
                      TextStyle(color: Rs.textSecondary, fontSize: 12)),
              const SizedBox(height: Rs.s3),
              if (_error != null)
                Expanded(
                  child: RsErrorView(message: _error!, onRetry: _load),
                )
              else if (exercises == null)
                const Expanded(
                  child: RsLoading(label: 'Loading exercises'),
                )
              else if (exercises.isEmpty)
                const Expanded(
                  child: Center(
                    child: Text(
                      'No published exercises for this muscle.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Rs.textSecondary),
                    ),
                  ),
                )
              else
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: exercises.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(height: Rs.s2),
                    itemBuilder: (context, i) {
                      final e = exercises[i];
                      return RsCard(
                        padding: const EdgeInsets.all(Rs.s3),
                        semanticLabel:
                            'Exercise ${e.name}, ${e.role} on ${_pretty(widget.muscle.muscle)}, ${e.difficulty}',
                        onTap: () => _openExercise(e),
                        child: Row(children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(e.name,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700)),
                                const SizedBox(height: 2),
                                Text(e.pattern,
                                    style: const TextStyle(
                                        color: Rs.textSecondary,
                                        fontSize: 12)),
                              ],
                            ),
                          ),
                          _Tag(e.role,
                              color: e.isPrimary ? Rs.lime : Rs.textSecondary),
                          const SizedBox(width: Rs.s2),
                          _Tag(e.difficulty, color: Rs.textSecondary),
                        ]),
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

/// Honest detail for one muscle-exercise row: only the fields the endpoint
/// actually returns. No exercise detail route exists yet, so the sheet
/// points at the Library tab for the full catalog row.
class _ExerciseInfoSheet extends StatelessWidget {
  const _ExerciseInfoSheet({required this.exercise, required this.muscle});

  final MuscleExercise exercise;
  final String muscle;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: Rs.s4,
          right: Rs.s4,
          top: Rs.s4,
          bottom: MediaQuery.of(context).viewInsets.bottom + Rs.s4,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(exercise.name,
                style: const TextStyle(
                    fontSize: 20, fontWeight: FontWeight.w800)),
            const SizedBox(height: Rs.s2),
            Wrap(spacing: Rs.s2, runSpacing: Rs.s2, children: [
              _Tag(exercise.pattern, color: Rs.textSecondary),
              _Tag(exercise.difficulty, color: Rs.lime),
              _Tag('${exercise.role} on ${_pretty(muscle)}',
                  color: Rs.textSecondary),
            ]),
            const SizedBox(height: Rs.s3),
            const Text(
              'Open the Library tab for full instructions and equipment.',
              style: TextStyle(color: Rs.textSecondary, fontSize: 12),
            ),
            const SizedBox(height: Rs.s3),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Close'),
              ),
            ),
          ],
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
      padding: const EdgeInsets.symmetric(horizontal: Rs.s2, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(Rs.rSm),
        border: Border.all(color: color),
      ),
      child: Text(
        text,
        style: TextStyle(
            color: color, fontSize: 11, fontWeight: FontWeight.w700),
      ),
    );
  }
}
