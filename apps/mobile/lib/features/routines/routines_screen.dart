/// F12 — custom workout routine editor.
///
/// The list mirrors `GET /v1/routines` (non-archived, newest first) with the
/// exercise count, resolved exercise names (via [CatalogService] — names fall
/// back to a count-only summary when the catalog is unavailable) and an
/// 'archived' badge if a flagged row ever arrives. Create/edit happens in a
/// bottom sheet that collects a name plus an ordered exercise list (per-
/// exercise sets, rep range and rest, matching the contract bounds) and
/// picks exercises from the published catalog.
///
/// Writes: `POST /v1/routines` on create, `PATCH /v1/routines/:id` with
/// `If-Match` on edit/archive, `POST /v1/routines/:id/copy` on copy. A 409
/// surfaces a 'Changed elsewhere' banner with a reload-latest action that
/// refetches the routine and adopts server truth — never a blind retry.
/// Archiving is confirmed explicitly and the copy notes the routine leaves
/// this list (the route filters archived rows out).
///
/// Pushed as a full-screen route and deep-linkable via `/routines`.
library;

import 'package:flutter/material.dart';

import '../../core/api/repsense_api.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import '../library/catalog_service.dart';
import 'routines_service.dart';

class RoutinesScreen extends StatefulWidget {
  const RoutinesScreen({super.key, this.service, this.catalog});

  /// Null when no [RepSenseApi] was wired; renders "not connected".
  final RoutinesService? service;

  /// Exercise picker + name resolution. Null renders honestly — the editor
  /// can still show existing routines but cannot add exercises.
  final CatalogService? catalog;

  @override
  State<RoutinesScreen> createState() => _RoutinesScreenState();
}

class _RoutinesScreenState extends State<RoutinesScreen> {
  List<Routine>? _routines;
  Map<String, String> _exerciseNames = const {};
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
      final routines = await service.listRoutines();
      // Catalog is a bonus: names resolve when it loads, tiles still render
      // counts without it.
      Map<String, String> names = _exerciseNames;
      final catalog = widget.catalog;
      if (catalog != null) {
        try {
          names = {for (final e in await catalog.fetchExercises()) e.id: e.name};
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _routines = routines;
        _exerciseNames = names;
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

  Future<void> _openEditor([Routine? routine]) async {
    final service = widget.service;
    if (service == null) return;
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Rs.surfaceLow,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(Rs.rLg)),
      ),
      builder: (_) => _RoutineSheet(
        service: service,
        catalog: widget.catalog,
        routine: routine,
        exerciseNames: _exerciseNames,
      ),
    );
    // A 409/404 inside the sheet also pops true — the list's snapshot is no
    // longer authoritative either way.
    if (changed == true) await _load();
  }

  Future<void> _copy(Routine routine) async {
    final service = widget.service;
    if (service == null) return;
    try {
      final copy = await service.copyRoutine(routine);
      _toast('Copied as "${copy.name}".');
      await _load();
    } on ApiError catch (e) {
      _toast(e.status == 404
          ? '${e.message} Reloading the latest routines.'
          : e.message);
      if (e.status == 404) await _load();
    } catch (e) {
      _toast(e.toString());
    }
  }

  Future<void> _confirmArchive(Routine routine) async {
    final service = widget.service;
    if (service == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Archive "${routine.name}"?'),
        content: const Text(
            'Archived routines are hidden from this list. Your logged workouts keep their data.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Archive'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await service.archiveRoutine(routine);
      _toast('Routine archived.');
      await _load();
    } on ApiError catch (e) {
      _toast(e.status == 409 || e.status == 404
          ? '${e.message} Reloading the latest routines.'
          : e.message);
      if (e.status == 409 || e.status == 404) await _load();
    } catch (e) {
      _toast(e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Rs.bg,
        title: const Text('Routines'),
      ),
      floatingActionButton: widget.service == null
          ? null
          : Semantics(
              label: 'New routine',
              button: true,
              child: FloatingActionButton.extended(
                onPressed: () => _openEditor(),
                backgroundColor: Rs.lime,
                foregroundColor: Rs.onLime,
                icon: const Icon(Icons.add),
                label: const Text('New routine'),
              ),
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
            title: 'Routines not connected',
            subtitle: 'No API client is configured for this session.',
          ),
        ),
      );
    }
    final routines = _routines;
    if (_loading && routines == null) {
      return const SafeArea(child: RsLoading(label: 'Loading routines'));
    }
    if (_error != null && routines == null) {
      return SafeArea(child: RsErrorView(message: _error!, onRetry: _load));
    }
    if (routines == null) return const SizedBox.shrink();

    return SafeArea(
      child: RefreshIndicator(
        color: Rs.lime,
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(Rs.s4),
          children: [
            if (routines.isEmpty)
              RsCard(
                semanticLabel: 'No routines yet',
                child: Column(children: [
                  const Icon(Icons.playlist_add_outlined,
                      color: Rs.lime, size: 28),
                  const SizedBox(height: Rs.s2),
                  const Text('No routines yet',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: Rs.s1),
                  const Text(
                      'Build a routine from the exercise catalog to reuse it in workouts.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Rs.textSecondary)),
                ]),
              )
            else
              for (final r in routines)
                _RoutineTile(
                  routine: r,
                  exerciseNames: _exerciseNames,
                  canMutate: service.canMutate,
                  onEdit: () => _openEditor(r),
                  onCopy: () => _copy(r),
                  onArchive: () => _confirmArchive(r),
                ),
            const SizedBox(height: 80), // clear of the FAB
          ],
        ),
      ),
    );
  }
}

class _RoutineTile extends StatelessWidget {
  const _RoutineTile({
    required this.routine,
    required this.exerciseNames,
    required this.canMutate,
    required this.onEdit,
    required this.onCopy,
    required this.onArchive,
  });

  final Routine routine;
  final Map<String, String> exerciseNames;
  final bool canMutate;
  final VoidCallback onEdit;
  final VoidCallback onCopy;
  final VoidCallback onArchive;

  @override
  Widget build(BuildContext context) {
    final count = routine.exercises.length;
    final names = [
      for (final e in routine.exercises) exerciseNames[e.exerciseId],
    ].whereType<String>().toList();
    return Padding(
      padding: const EdgeInsets.only(bottom: Rs.s3),
      child: RsCard(
        padding: const EdgeInsets.all(Rs.s3),
        semanticLabel:
            'Routine ${routine.name}, $count exercise${count == 1 ? '' : 's'}${routine.archived ? ', archived' : ''}',
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text(routine.name,
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w700)),
            ),
            if (routine.archived) _badge('archived'),
          ]),
          const SizedBox(height: Rs.s1),
          Text(
            names.isEmpty
                ? '$count exercise${count == 1 ? '' : 's'}'
                : '$count exercise${count == 1 ? '' : 's'} — ${names.take(4).join(', ')}${names.length > 4 ? '…' : ''}',
            style: const TextStyle(color: Rs.textSecondary, fontSize: 13),
          ),
          const SizedBox(height: Rs.s1),
          Row(children: [
            Tooltip(
              message: canMutate
                  ? 'Edit this routine'
                  : 'Edit requires a signed-in connection',
              child: TextButton.icon(
                onPressed: canMutate ? onEdit : null,
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: const Text('Edit'),
                style: TextButton.styleFrom(
                  foregroundColor: Rs.lime,
                  minimumSize: const Size(Rs.minTarget, 36),
                ),
              ),
            ),
            TextButton.icon(
              onPressed: onCopy,
              icon: const Icon(Icons.copy_outlined, size: 18),
              label: const Text('Copy'),
              style: TextButton.styleFrom(
                foregroundColor: Rs.textSecondary,
                minimumSize: const Size(Rs.minTarget, 36),
              ),
            ),
            Tooltip(
              message: canMutate
                  ? 'Archive this routine'
                  : 'Archive requires a signed-in connection',
              child: TextButton.icon(
                onPressed: canMutate ? onArchive : null,
                icon: const Icon(Icons.archive_outlined, size: 18),
                label: const Text('Archive'),
                style: TextButton.styleFrom(
                  foregroundColor: Rs.danger,
                  minimumSize: const Size(Rs.minTarget, 36),
                ),
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}

Widget _badge(String text) => Container(
      padding: const EdgeInsets.symmetric(horizontal: Rs.s2, vertical: 2),
      decoration: BoxDecoration(
        color: Rs.surfaceLow,
        borderRadius: BorderRadius.circular(Rs.rSm),
        border: Border.all(color: Rs.textSecondary),
      ),
      child: Text(text,
          style: const TextStyle(
              color: Rs.textSecondary,
              fontSize: 11,
              fontWeight: FontWeight.w700)),
    );

/// One exercise row inside the editor — a catalog pick plus its four
/// contract fields held in controllers so entered data survives rebuilds
/// and retries.
class _ExerciseDraft {
  _ExerciseDraft({
    this.entryId,
    required this.exerciseId,
    required this.name,
    int sets = 3,
    int repMin = 8,
    int repMax = 12,
    int rest = 90,
  })  : sets = TextEditingController(text: '$sets'),
        repMin = TextEditingController(text: '$repMin'),
        repMax = TextEditingController(text: '$repMax'),
        rest = TextEditingController(text: '$rest');

  /// Existing `routine_exercises` row id — sent on PATCH so the server can
  /// keep it; null for freshly added exercises (server generates a uuid).
  final String? entryId;
  final String exerciseId;
  String name;
  final TextEditingController sets;
  final TextEditingController repMin;
  final TextEditingController repMax;
  final TextEditingController rest;

  void dispose() {
    sets.dispose();
    repMin.dispose();
    repMax.dispose();
    rest.dispose();
  }
}

/// Create/edit sheet. Create POSTs the `CreateRoutine` contract; edit PATCHes
/// `{name, exercises}` (ordered-list replacement) with `If-Match`. Per-
/// exercise fields are validated against the contract bounds locally so a
/// 422 is the exception, not the norm. A 409 shows the conflict banner —
/// 'Reload latest' refetches the routine and adopts server truth.
class _RoutineSheet extends StatefulWidget {
  const _RoutineSheet({
    required this.service,
    required this.catalog,
    required this.exerciseNames,
    this.routine,
  });

  final RoutinesService service;
  final CatalogService? catalog;
  final Map<String, String> exerciseNames;

  /// Non-null = edit mode (PATCH); null = create mode (POST).
  final Routine? routine;

  @override
  State<_RoutineSheet> createState() => _RoutineSheetState();
}

class _RoutineSheetState extends State<_RoutineSheet> {
  late final TextEditingController _nameCtrl;
  late Routine _routine; // current server version while editing
  final List<_ExerciseDraft> _drafts = [];
  String? _formError;
  bool _busy = false;
  bool _conflict = false;

  bool get _isEdit => widget.routine != null;

  @override
  void initState() {
    super.initState();
    _routine = widget.routine ??
        const Routine(
            id: '', name: '', archived: false, version: 0, exercises: []);
    _nameCtrl = TextEditingController(text: widget.routine?.name ?? '');
    for (final e in _routine.exercises) {
      _drafts.add(_ExerciseDraft(
        entryId: e.id,
        exerciseId: e.exerciseId,
        name: widget.exerciseNames[e.exerciseId] ?? 'Exercise',
        sets: e.targetSets,
        repMin: e.repMin,
        repMax: e.repMax,
        rest: e.restSeconds,
      ));
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    for (final d in _drafts) {
      d.dispose();
    }
    super.dispose();
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  void _fail(String message) => setState(() => _formError = message);

  Future<void> _addExercise() async {
    final catalog = widget.catalog;
    if (catalog == null) {
      _fail('The exercise picker needs the catalog — it is not connected.');
      return;
    }
    final picked = await showModalBottomSheet<Exercise>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Rs.surfaceLow,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(Rs.rLg)),
      ),
      builder: (_) => _ExercisePicker(catalog: catalog),
    );
    if (picked == null || !mounted) return;
    setState(() => _drafts.add(_ExerciseDraft(
        exerciseId: picked.id, name: picked.name)));
  }

  void _removeExercise(int index) {
    setState(() => _drafts.removeAt(index).dispose());
  }

  /// Parses one draft against the `RoutineExerciseInput` contract bounds
  /// (sets 1–20, reps 1–100, rep_max >= rep_min, rest 0–900).
  RoutineExerciseInput? _parseDraft(_ExerciseDraft d) {
    int? parse(TextEditingController c) => int.tryParse(c.text.trim());
    final sets = parse(d.sets);
    final repMin = parse(d.repMin);
    final repMax = parse(d.repMax);
    final rest = parse(d.rest);
    if (sets == null || sets < 1 || sets > 20) {
      _fail('${d.name}: sets must be a whole number between 1 and 20.');
      return null;
    }
    if (repMin == null || repMin < 1 || repMin > 100) {
      _fail('${d.name}: rep min must be a whole number between 1 and 100.');
      return null;
    }
    if (repMax == null || repMax < 1 || repMax > 100) {
      _fail('${d.name}: rep max must be a whole number between 1 and 100.');
      return null;
    }
    if (repMax < repMin) {
      _fail('${d.name}: rep max must be at least the rep min.');
      return null;
    }
    if (rest == null || rest < 0 || rest > 900) {
      _fail('${d.name}: rest must be a whole number between 0 and 900 seconds.');
      return null;
    }
    return RoutineExerciseInput(
      id: d.entryId,
      exerciseId: d.exerciseId,
      targetSets: sets,
      repMin: repMin,
      repMax: repMax,
      restSeconds: rest,
    );
  }

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      return _fail('Name the routine.');
    }
    if (name.length > 80) {
      return _fail('Keep the name under 80 characters.');
    }
    final exercises = <RoutineExerciseInput>[];
    for (final d in _drafts) {
      final parsed = _parseDraft(d);
      if (parsed == null) return;
      exercises.add(parsed);
    }
    setState(() {
      _busy = true;
      _formError = null;
    });
    try {
      if (_isEdit) {
        await widget.service
            .updateRoutine(_routine, name: name, exercises: exercises);
        _toast('Routine updated.');
      } else {
        await widget.service.createRoutine(name: name, exercises: exercises);
        _toast('Routine saved.');
      }
      if (mounted) Navigator.of(context).pop(true);
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      if (e.status == 409) {
        // The routine changed since we read it — offer reload-latest rather
        // than silently clobbering the newer version. Never resend blindly.
        setState(() => _conflict = true);
      } else if (e.status == 404) {
        _toast('${e.message} Reloading the latest routines.');
        Navigator.of(context).pop(true);
      } else {
        setState(() => _formError =
            e.fieldErrors['name'] ?? e.fieldErrors['exercises'] ?? e.message);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _toast(e.toString());
    }
  }

  /// 409 reload-latest: refetch the routine and adopt its name, exercises
  /// and version so the next save sends a matching `If-Match`.
  Future<void> _reloadLatest() async {
    setState(() => _busy = true);
    try {
      final latest = await widget.service.fetchRoutine(_routine.id);
      if (!mounted) return;
      for (final d in _drafts) {
        d.dispose();
      }
      setState(() {
        _routine = latest;
        _nameCtrl.text = latest.name;
        _drafts
          ..clear()
          ..addAll([
            for (final e in latest.exercises)
              _ExerciseDraft(
                entryId: e.id,
                exerciseId: e.exerciseId,
                name: widget.exerciseNames[e.exerciseId] ?? 'Exercise',
                sets: e.targetSets,
                repMin: e.repMin,
                repMax: e.repMax,
                rest: e.restSeconds,
              ),
          ]);
        _conflict = false;
        _busy = false;
      });
      _toast('Loaded the latest version.');
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _toast('Could not reload: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final canMutate = widget.service.canMutate;
    final editBlocked = _isEdit && !canMutate;
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(Rs.s4, Rs.s4, Rs.s4, Rs.s4 + bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_isEdit ? 'Edit routine' : 'New routine',
                style: const TextStyle(
                    fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: Rs.s3),
            if (_conflict) ...[
              _ConflictBanner(onReload: _reloadLatest, busy: _busy),
              const SizedBox(height: Rs.s3),
            ],
            Semantics(
              label: 'Routine name',
              textField: true,
              child: TextField(
                controller: _nameCtrl,
                maxLength: 80,
                decoration: const InputDecoration(
                  labelText: 'Name',
                  hintText: 'e.g. Push day',
                  counterText: '',
                ),
              ),
            ),
            const SizedBox(height: Rs.s3),
            Row(children: [
              const Expanded(
                child: Text('Exercises',
                    style: TextStyle(
                        color: Rs.textSecondary, fontSize: 12)),
              ),
              Semantics(
                label: 'Add exercise from catalog',
                button: true,
                child: FilledButton.tonalIcon(
                  onPressed: _busy ? null : _addExercise,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Add exercise'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(Rs.minTarget, 36),
                  ),
                ),
              ),
            ]),
            const SizedBox(height: Rs.s2),
            if (_drafts.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: Rs.s2),
                child: Text(
                    'No exercises yet — add them from the published catalog.',
                    style: TextStyle(
                        color: Rs.textSecondary, fontSize: 12)),
              )
            else
              for (var i = 0; i < _drafts.length; i++)
                _DraftRow(
                  draft: _drafts[i],
                  index: i,
                  onRemove: () => _removeExercise(i),
                ),
            if (_formError != null)
              Padding(
                padding: const EdgeInsets.only(top: Rs.s2),
                child: Text(_formError!,
                    style: const TextStyle(color: Rs.danger, fontSize: 12)),
              ),
            if (editBlocked)
              const Padding(
                padding: EdgeInsets.only(top: Rs.s1),
                child: Text(
                  'Editing needs a signed-in connection.',
                  style: TextStyle(color: Rs.textSecondary, fontSize: 11),
                ),
              ),
            const SizedBox(height: Rs.s3),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: (_busy || editBlocked) ? null : _save,
                icon: _busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Rs.onLime))
                    : const Icon(Icons.save_outlined),
                label: Text(_isEdit ? 'Save changes' : 'Save routine'),
              ),
            ),
            const SizedBox(height: Rs.s2),
          ],
        ),
      ),
    );
  }
}

/// One editable exercise line: resolved name plus sets / rep range / rest
/// fields and a remove affordance.
class _DraftRow extends StatelessWidget {
  const _DraftRow({
    required this.draft,
    required this.index,
    required this.onRemove,
  });

  final _ExerciseDraft draft;
  final int index;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: Rs.s2),
      child: Container(
        padding: const EdgeInsets.all(Rs.s2),
        decoration: BoxDecoration(
          color: Rs.surface,
          borderRadius: BorderRadius.circular(Rs.rMd),
          border: Border.all(color: Rs.outline),
        ),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text('${index + 1}. ${draft.name}',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
            Semantics(
              label: 'Remove ${draft.name}',
              button: true,
              child: IconButton(
                tooltip: 'Remove exercise',
                onPressed: onRemove,
                icon: const Icon(Icons.close, size: 18),
                color: Rs.textSecondary,
              ),
            ),
          ]),
          Row(children: [
            _field(draft.sets, 'sets'),
            _field(draft.repMin, 'rep min'),
            _field(draft.repMax, 'rep max'),
            _field(draft.rest, 'rest s'),
          ]),
        ]),
      ),
    );
  }

  Widget _field(TextEditingController ctrl, String label) => Expanded(
        child: Padding(
          padding: const EdgeInsets.only(right: Rs.s2),
          child: Semantics(
            label: '${draft.name} $label',
            textField: true,
            child: TextField(
              controller: ctrl,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: label,
                isDense: true,
              ),
            ),
          ),
        ),
      );
}

/// Catalog picker for the editor — searches the published exercise list
/// client-side (same approach as LibraryScreen) and returns the picked
/// [Exercise]. A failed load shows the honest error + retry.
class _ExercisePicker extends StatefulWidget {
  const _ExercisePicker({required this.catalog});

  final CatalogService catalog;

  @override
  State<_ExercisePicker> createState() => _ExercisePickerState();
}

class _ExercisePickerState extends State<_ExercisePicker> {
  List<Exercise>? _exercises;
  String? _error;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final list = await widget.catalog.fetchExercises();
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

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    final all = _exercises;
    final visible = all == null
        ? const <Exercise>[]
        : [
            for (final e in all)
              if (_query.isEmpty ||
                  e.name.toLowerCase().contains(_query.toLowerCase()))
                e,
          ];
    return Padding(
      padding: EdgeInsets.fromLTRB(Rs.s4, Rs.s4, Rs.s4, Rs.s4 + bottom),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.6,
        child: Column(children: [
          const Text('Add exercise',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: Rs.s3),
          Semantics(
            label: 'Search exercises',
            textField: true,
            child: TextField(
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Search',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          const SizedBox(height: Rs.s3),
          Expanded(child: _pickerBody(all, visible)),
        ]),
      ),
    );
  }

  Widget _pickerBody(List<Exercise>? all, List<Exercise> visible) {
    if (_error != null) {
      return RsErrorView(message: _error!, onRetry: _load);
    }
    if (all == null) {
      return const RsLoading(label: 'Loading exercises');
    }
    if (visible.isEmpty) {
      return const Center(
        child: Text('No exercises match.',
            style: TextStyle(color: Rs.textSecondary)),
      );
    }
    return ListView(children: [
      for (final e in visible)
        RsCard(
          padding: const EdgeInsets.symmetric(
              horizontal: Rs.s3, vertical: Rs.s3),
          semanticLabel: 'Add ${e.name}',
          onTap: () => Navigator.of(context).pop(e),
          child: Row(children: [
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(e.name,
                        style:
                            const TextStyle(fontWeight: FontWeight.w600)),
                    Text('${e.pattern} • ${e.difficulty}',
                        style: const TextStyle(
                            color: Rs.textSecondary, fontSize: 12)),
                  ]),
            ),
            const Icon(Icons.add_circle_outline, color: Rs.lime),
          ]),
        ),
    ]);
  }
}

/// 409 surface for the editor: refetches the routine and adopts server truth
/// (name + exercises + version) so the next save's `If-Match` matches.
class _ConflictBanner extends StatelessWidget {
  const _ConflictBanner({required this.onReload, required this.busy});
  final VoidCallback onReload;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Routine changed elsewhere',
      container: true,
      child: Container(
        padding: const EdgeInsets.all(Rs.s3),
        decoration: BoxDecoration(
          color: Rs.surfaceLow,
          borderRadius: BorderRadius.circular(Rs.rLg),
          border: Border.all(color: Rs.danger),
        ),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Row(children: [
            Icon(Icons.sync_problem, color: Rs.danger),
            SizedBox(width: Rs.s2),
            Expanded(
              child: Text('Changed elsewhere',
                  style: TextStyle(fontWeight: FontWeight.w700)),
            ),
          ]),
          const SizedBox(height: Rs.s2),
          const Text(
              'This routine was updated on another device since you opened it. Reload the latest version to keep editing.',
              style: TextStyle(color: Rs.textSecondary, fontSize: 12)),
          const SizedBox(height: Rs.s2),
          SizedBox(
            width: double.infinity,
            height: Rs.minTarget,
            child: FilledButton.icon(
              onPressed: busy ? null : onReload,
              icon: const Icon(Icons.refresh),
              label: const Text('Reload latest'),
            ),
          ),
        ]),
      ),
    );
  }
}
