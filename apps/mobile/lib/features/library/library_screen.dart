/// Library tab — the published exercise catalog (`GET /v1/exercises`).
///
/// Search and muscle/pattern chips filter client-side over one fetched page,
/// so every keystroke is instant and nothing hits the wire twice.
library;

import 'package:flutter/material.dart';

import '../../core/api/repsense_api.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import 'catalog_service.dart';

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key, this.service});

  /// Null only when no [RepSenseApi] was wired (e.g. a bare widget-test shell);
  /// the screen then renders an honest "not connected" state, not fake data.
  final CatalogService? service;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  List<Exercise>? _exercises;
  String? _error;
  bool _loading = false;
  String _query = '';
  String? _pattern;
  String? _muscle;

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
      final list = await service.fetchExercises();
      if (!mounted) return;
      setState(() {
        _exercises = list;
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

  List<Exercise> get _visible {
    final all = _exercises ?? const [];
    final q = _query.trim().toLowerCase();
    return [
      for (final e in all)
        if ((q.isEmpty ||
                e.name.toLowerCase().contains(q) ||
                e.pattern.toLowerCase().contains(q)) &&
            (_pattern == null || e.pattern == _pattern) &&
            (_muscle == null ||
                e.muscles.any((m) => m.muscle == _muscle)))
          e,
    ];
  }

  @override
  Widget build(BuildContext context) {
    if (widget.service == null) {
      return const SafeArea(
        child: Center(
          child: RsUnavailable(
            icon: Icons.cloud_off_outlined,
            title: 'Library not connected',
            subtitle: 'No API client is configured for this session.',
          ),
        ),
      );
    }
    if (_loading && _exercises == null) {
      return const SafeArea(child: RsLoading(label: 'Loading exercise library'));
    }
    if (_error != null && _exercises == null) {
      return SafeArea(
        child: RsErrorView(message: _error!, onRetry: _load),
      );
    }
    final all = _exercises ?? const [];
    final patterns = all.map((e) => e.pattern).toSet().toList()..sort();
    final muscles =
        all.expand((e) => e.muscles.map((m) => m.muscle)).toSet().toList()
          ..sort();
    final visible = _visible;

    return SafeArea(
      child: CustomScrollView(slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Rs.s4, Rs.s4, Rs.s4, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Exercise Library',
                  style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
              const SizedBox(height: Rs.s3),
              Semantics(
                label: 'Search exercises',
                textField: true,
                child: TextField(
                  decoration: InputDecoration(
                    hintText: 'Search exercises',
                    prefixIcon: const Icon(Icons.search),
                    filled: true,
                    fillColor: Rs.surfaceLow,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(Rs.rLg),
                      borderSide: const BorderSide(color: Rs.outline),
                    ),
                  ),
                  onChanged: (v) => setState(() => _query = v),
                ),
              ),
              const SizedBox(height: Rs.s3),
              _Chips(
                label: 'Movement pattern',
                options: patterns,
                selected: _pattern,
                onSelected: (v) => setState(() =>
                    _pattern = _pattern == v ? null : v),
              ),
              _Chips(
                label: 'Muscle',
                options: muscles,
                selected: _muscle,
                onSelected: (v) =>
                    setState(() => _muscle = _muscle == v ? null : v),
              ),
            ]),
          ),
        ),
        if (all.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: _EmptyLibrary(),
          )
        else if (visible.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: _NoMatches(onClear: () => setState(() {
                  _query = '';
                  _pattern = null;
                  _muscle = null;
                })),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.all(Rs.s4),
            sliver: SliverList.separated(
              itemCount: visible.length,
              separatorBuilder: (_, _) => const SizedBox(height: Rs.s3),
              itemBuilder: (context, i) =>
                  _ExerciseCard(exercise: visible[i]),
            ),
          ),
      ]),
    );
  }
}

class _Chips extends StatelessWidget {
  const _Chips({
    required this.label,
    required this.options,
    required this.selected,
    required this.onSelected,
  });

  final String label;
  final List<String> options;
  final String? selected;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    if (options.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label,
          style: const TextStyle(color: Rs.textSecondary, fontSize: 12)),
      const SizedBox(height: Rs.s1),
      SizedBox(
        height: 48, // keep chip row inside the 48dp target band
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: options.length,
          separatorBuilder: (_, _) => const SizedBox(width: Rs.s2),
          itemBuilder: (context, i) {
            final o = options[i];
            return FilterChip(
              label: Text(o),
              selected: selected == o,
              materialTapTargetSize: MaterialTapTargetSize.padded,
              onSelected: (_) => onSelected(o),
            );
          },
        ),
      ),
      const SizedBox(height: Rs.s2),
    ]);
  }
}

class _ExerciseCard extends StatelessWidget {
  const _ExerciseCard({required this.exercise});
  final Exercise exercise;

  @override
  Widget build(BuildContext context) {
    final muscles = exercise.primaryMuscles.join(', ');
    return RsCard(
      semanticLabel:
          'Exercise ${exercise.name}, ${exercise.pattern}, ${exercise.difficulty}',
      onTap: () => showExerciseDetailSheet(context, exercise),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text(exercise.name,
                style: const TextStyle(
                    fontSize: 18, fontWeight: FontWeight.w700)),
          ),
          _DifficultyBadge(exercise.difficulty),
        ]),
        const SizedBox(height: Rs.s1),
        Text(
          [
            exercise.pattern,
            if (muscles.isNotEmpty) muscles,
          ].join(' • '),
          style: const TextStyle(color: Rs.textSecondary),
        ),
      ]),
    );
  }
}

class _DifficultyBadge extends StatelessWidget {
  const _DifficultyBadge(this.difficulty);
  final String difficulty;
  @override
  Widget build(BuildContext context) => Container(
        padding:
            const EdgeInsets.symmetric(horizontal: Rs.s2, vertical: Rs.s1),
        decoration: BoxDecoration(
          color: Rs.surfaceLow,
          borderRadius: BorderRadius.circular(Rs.rSm),
          border: Border.all(color: Rs.outline),
        ),
        child: Text(difficulty,
            style:
                const TextStyle(color: Rs.lime, fontSize: 12, fontWeight: FontWeight.w600)),
      );
}

class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary();
  @override
  Widget build(BuildContext context) => const Padding(
        padding: EdgeInsets.all(Rs.s6),
        child: RsUnavailable(
          icon: Icons.menu_book_outlined,
          title: 'No exercises yet',
          subtitle:
              'The catalog is empty for this account. Exercises appear here once published.',
        ),
      );
}

class _NoMatches extends StatelessWidget {
  const _NoMatches({required this.onClear});
  final VoidCallback onClear;
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(Rs.s4),
          child: RsCard(
            semanticLabel: 'No exercises match the current filters',
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('No matches',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: Rs.s1),
              const Text('Try a different search or clear the filters.',
                  style: TextStyle(color: Rs.textSecondary)),
              const SizedBox(height: Rs.s4),
              FilledButton(
                  onPressed: onClear, child: const Text('Clear filters')),
            ]),
          ),
        ),
      );
}

/// Modal detail sheet for one exercise.
///
/// Media honesty: `GET /v1/exercises` does not expose `exercise_media`, so a
/// demonstration video can never be claimed — the sheet states plainly that
/// media licensing is still pending rather than showing a dead player.
void showExerciseDetailSheet(BuildContext context, Exercise exercise) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Rs.surfaceLow,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(Rs.rLg)),
    ),
    builder: (context) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      maxChildSize: 0.9,
      builder: (context, scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.all(Rs.s5),
        children: [
          Text(exercise.name,
              style:
                  const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
          const SizedBox(height: Rs.s2),
          Wrap(spacing: Rs.s2, runSpacing: Rs.s2, children: [
            _MetaChip(exercise.pattern),
            _MetaChip(exercise.difficulty),
            _MetaChip('Camera: ${exercise.cameraTrackingStatus}'),
          ]),
          const SizedBox(height: Rs.s4),
          const RsUnavailable(
            icon: Icons.play_circle_outline,
            title: 'Demonstration video',
            subtitle:
                'Demonstration video not yet available — media license pending',
          ),
          const SizedBox(height: Rs.s4),
          _DetailSection(
            title: 'Muscles',
            child: exercise.muscles.isEmpty
                ? const Text('Not specified',
                    style: TextStyle(color: Rs.textSecondary))
                : Text([
                    for (final m in exercise.muscles)
                      '${m.muscle} (${m.role})',
                  ].join('\n')),
          ),
          _DetailSection(
            title: 'Equipment',
            child: Text(exercise.equipment.isEmpty
                ? 'Bodyweight / none specified'
                : exercise.equipment.join(', ')),
          ),
          if (exercise.instructions.isNotEmpty)
            _DetailSection(
              title: 'Instructions',
              child: Text(exercise.instructions,
                  style: const TextStyle(color: Rs.textSecondary)),
            ),
        ],
      ),
    ),
  );
}

class _MetaChip extends StatelessWidget {
  const _MetaChip(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Container(
        padding:
            const EdgeInsets.symmetric(horizontal: Rs.s3, vertical: Rs.s1),
        decoration: BoxDecoration(
          color: Rs.surface,
          borderRadius: BorderRadius.circular(Rs.rSm),
          border: Border.all(color: Rs.outline),
        ),
        child: Text(text, style: const TextStyle(fontSize: 12)),
      );
}

class _DetailSection extends StatelessWidget {
  const _DetailSection({required this.title, required this.child});
  final String title;
  final Widget child;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: Rs.s4),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title,
              style: const TextStyle(
                  color: Rs.lime,
                  fontWeight: FontWeight.w700,
                  fontSize: 13)),
          const SizedBox(height: Rs.s1),
          DefaultTextStyle(
            style: const TextStyle(color: Rs.text, fontSize: 14),
            child: child,
          ),
        ]),
      );
}
