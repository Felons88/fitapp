/// F34/F35 — meals.
///
/// Day plan: there is no `GET /v1/meals/day-plan` endpoint — the plan for a
/// picked date is the logged day itself (`GET /v1/nutrition/day` via
/// [NutritionService]): each entry plus protein/calorie totals vs the
/// user's saved targets. An empty log renders the honest
/// 'Log foods to see your plan' state.
///
/// Suggestions: `POST /v1/meals/plan` composes a deterministic day plan
/// from candidates the user declares (name, slot, macros — nothing is
/// auto-logged). Targets come from the saved `nutrition_targets` row; the
/// 409 'Set nutrition targets…' surfaces verbatim. The planner's warnings
/// and the allergen disclaimer render exactly as returned — never hidden.
library;

import 'package:flutter/material.dart';

import '../../core/api/repsense_api.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import '../nutrition/nutrition_service.dart';
import 'meals_service.dart';

class MealsScreen extends StatefulWidget {
  const MealsScreen({super.key, this.service});

  /// Null only when no [RepSenseApi] was wired; renders "not connected".
  final MealsService? service;

  @override
  State<MealsScreen> createState() => _MealsScreenState();
}

class _MealsScreenState extends State<MealsScreen> {
  DateTime _date = DateTime.now();
  NutritionDay? _day;
  String? _error;
  bool _loading = false;

  final _candidates = <MealCandidateInput>[];
  final _allergensCtrl = TextEditingController();
  DayPlanResult? _plan;
  String? _planError;
  bool _composing = false;

  String get _dateKey => localDateKey(_date);
  bool get _isToday => _dateKey == localDateKey(DateTime.now());

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _allergensCtrl.dispose();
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
      final day = await service.fetchDayPlan(_dateKey);
      if (!mounted) return;
      setState(() {
        _day = day;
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

  void _shiftDay(int days) {
    setState(() => _date = _date.add(Duration(days: days)));
    _load();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
    );
    if (picked == null) return;
    setState(() => _date = picked);
    _load();
  }

  Future<void> _addCandidate() async {
    final candidate = await showModalBottomSheet<MealCandidateInput>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Rs.surfaceLow,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(Rs.rLg)),
      ),
      builder: (_) => const _CandidateSheet(),
    );
    if (candidate != null && mounted) {
      setState(() => _candidates.add(candidate));
    }
  }

  Future<void> _compose() async {
    final service = widget.service;
    if (service == null || _candidates.isEmpty || _composing) return;
    final allergens = _allergensCtrl.text
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    setState(() {
      _composing = true;
      _planError = null;
      _plan = null;
    });
    try {
      final result = await service.composePlan(
        candidates: List.unmodifiable(_candidates),
        allergens: allergens.isEmpty ? null : allergens,
      );
      if (!mounted) return;
      setState(() {
        _plan = result;
        _composing = false;
      });
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _composing = false;
        _planError = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _composing = false;
        _planError = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Rs.bg,
        title: const Text('Meal plan'),
      ),
      body: _body(),
    );
  }

  Widget _body() {
    if (widget.service == null) {
      return const SafeArea(
        child: Center(
          child: RsUnavailable(
            icon: Icons.cloud_off_outlined,
            title: 'Meal plan not connected',
            subtitle: 'No API client is configured for this session.',
          ),
        ),
      );
    }
    if (_loading && _day == null) {
      return const SafeArea(child: RsLoading(label: 'Loading day plan'));
    }
    if (_error != null && _day == null) {
      return SafeArea(child: RsErrorView(message: _error!, onRetry: _load));
    }
    final day = _day;
    if (day == null) return const SizedBox.shrink();

    return SafeArea(
      child: RefreshIndicator(
        color: Rs.lime,
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(Rs.s4),
          children: [
            _DateBar(
              dateKey: _dateKey,
              canGoForward: !_isToday,
              onBack: () => _shiftDay(-1),
              onForward: () => _shiftDay(1),
              onPick: _pickDate,
            ),
            const SizedBox(height: Rs.s4),
            _DayCard(day: day),
            const SizedBox(height: Rs.s6),
            _SuggestCard(
              candidates: _candidates,
              allergensCtrl: _allergensCtrl,
              composing: _composing,
              plan: _plan,
              error: _planError,
              onAdd: _addCandidate,
              onRemove: (c) => setState(() => _candidates.remove(c)),
              onCompose: _compose,
            ),
            const SizedBox(height: Rs.s8 * 2),
          ],
        ),
      ),
    );
  }
}

class _DateBar extends StatelessWidget {
  const _DateBar({
    required this.dateKey,
    required this.canGoForward,
    required this.onBack,
    required this.onForward,
    required this.onPick,
  });

  final String dateKey;
  final bool canGoForward;
  final VoidCallback onBack;
  final VoidCallback onForward;
  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) => Row(children: [
        IconButton(
          tooltip: 'Previous day',
          onPressed: onBack,
          icon: const Icon(Icons.chevron_left),
        ),
        Expanded(
          child: Semantics(
            label: 'Choose date, currently $dateKey',
            button: true,
            child: InkWell(
              borderRadius: BorderRadius.circular(Rs.rSm),
              onTap: onPick,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: Rs.s3),
                child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(dateKey,
                          style: const TextStyle(
                              fontSize: 17, fontWeight: FontWeight.w700)),
                      const SizedBox(width: Rs.s2),
                      const Icon(Icons.calendar_month_outlined,
                          color: Rs.lime, size: 20),
                    ]),
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: 'Next day',
          onPressed: canGoForward ? onForward : null,
          icon: const Icon(Icons.chevron_right),
        ),
      ]);
}

/// The picked day's logged foods plus protein/calorie totals vs saved
/// targets (F35). Honest empty state when nothing is logged.
class _DayCard extends StatelessWidget {
  const _DayCard({required this.day});
  final NutritionDay day;

  static String _fmt(double v) =>
      v == v.roundToDouble() ? '${v.toInt()}' : v.toStringAsFixed(0);

  @override
  Widget build(BuildContext context) {
    return RsCard(
      semanticLabel: 'Day plan totals and entries',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Day totals',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        const SizedBox(height: Rs.s2),
        _TotalRow(
          label: 'Calories',
          value: '${day.totalKcal} kcal',
          target: day.targetKcal == null ? null : '${day.targetKcal} kcal',
        ),
        const SizedBox(height: Rs.s1),
        _TotalRow(
          label: 'Protein',
          value: '${_fmt(day.totalProteinG)} g',
          target:
              day.targetProteinG == null ? null : '${_fmt(day.targetProteinG!)} g',
        ),
        if (day.targetKcal == null && day.targetProteinG == null)
          const Padding(
            padding: EdgeInsets.only(top: Rs.s2),
            child: Text('No targets set yet — totals only.',
                style: TextStyle(color: Rs.textSecondary, fontSize: 12)),
          ),
        const Divider(height: Rs.s6, color: Rs.outline),
        if (day.entries.isEmpty)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(Rs.s4),
              child: Text(
                'Log foods to see your plan.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Rs.textSecondary),
              ),
            ),
          )
        else
          for (final e in day.entries)
            Padding(
              padding: const EdgeInsets.only(bottom: Rs.s2),
              child: _EntryRow(entry: e),
            ),
      ]),
    );
  }
}

class _TotalRow extends StatelessWidget {
  const _TotalRow({required this.label, required this.value, this.target});
  final String label;
  final String value;
  final String? target;

  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(child: Text(label, style: const TextStyle(fontSize: 15))),
        Text(value,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        if (target != null)
          Text(' / $target',
              style: const TextStyle(color: Rs.textSecondary)),
      ]);
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({required this.entry});
  final FoodEntry entry;

  @override
  Widget build(BuildContext context) {
    final parts = <String>[
      if (entry.kcal != null) '${entry.kcal} kcal',
      if (entry.proteinG != null)
        '${entry.proteinG!.toStringAsFixed(0)} g protein',
    ];
    return Row(children: [
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(entry.description,
              style: const TextStyle(fontWeight: FontWeight.w600)),
          if (parts.isNotEmpty)
            Text(parts.join(' • '),
                style: const TextStyle(
                    color: Rs.textSecondary, fontSize: 12)),
        ]),
      ),
      if (entry.isEstimate)
        Container(
          padding:
              const EdgeInsets.symmetric(horizontal: Rs.s2, vertical: 2),
          decoration: BoxDecoration(
            color: Rs.surfaceLow,
            borderRadius: BorderRadius.circular(Rs.rSm),
            border: Border.all(color: Rs.lime),
          ),
          child: const Text('estimate',
              style: TextStyle(
                  color: Rs.lime,
                  fontSize: 11,
                  fontWeight: FontWeight.w700)),
        ),
    ]);
  }
}

/// F34 — declare meal options per slot, optionally list allergens to avoid,
/// then compose a suggested day via `POST /v1/meals/plan`. Nothing is
/// logged — suggestions the user confirms (or ignores).
class _SuggestCard extends StatelessWidget {
  const _SuggestCard({
    required this.candidates,
    required this.allergensCtrl,
    required this.composing,
    required this.plan,
    required this.error,
    required this.onAdd,
    required this.onRemove,
    required this.onCompose,
  });

  final List<MealCandidateInput> candidates;
  final TextEditingController allergensCtrl;
  final bool composing;
  final DayPlanResult? plan;
  final String? error;
  final VoidCallback onAdd;
  final ValueChanged<MealCandidateInput> onRemove;
  final VoidCallback onCompose;

  static String _fmt(double v) =>
      v == v.roundToDouble() ? '${v.toInt()}' : v.toStringAsFixed(0);

  @override
  Widget build(BuildContext context) {
    return RsCard(
      semanticLabel: 'Suggest a day plan',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Row(children: [
          Icon(Icons.restaurant_menu_outlined, color: Rs.lime),
          SizedBox(width: Rs.s2),
          Text('Suggest a day plan',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        ]),
        const SizedBox(height: Rs.s2),
        const Text(
          'Declare meal options per slot — the planner picks one per slot '
          'against your saved targets. Nothing is logged.',
          style: TextStyle(color: Rs.textSecondary, fontSize: 12),
        ),
        const SizedBox(height: Rs.s3),
        if (candidates.isEmpty)
          const Text('No meal options yet.',
              style: TextStyle(color: Rs.textSecondary, fontSize: 12))
        else
          for (final c in candidates)
            Padding(
              padding: const EdgeInsets.only(bottom: Rs.s1),
              child: Row(children: [
                _SlotChip(slot: c.mealSlot),
                const SizedBox(width: Rs.s2),
                Expanded(
                  child: Text(
                    '${c.name} — ${_fmt(c.calories)} kcal, ${_fmt(c.proteinG)} g protein',
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
                IconButton(
                  tooltip: 'Remove ${c.name}',
                  onPressed: () => onRemove(c),
                  icon: const Icon(Icons.close, size: 18),
                ),
              ]),
            ),
        const SizedBox(height: Rs.s2),
        Semantics(
          label: 'Allergens to avoid, comma separated',
          textField: true,
          child: TextField(
            controller: allergensCtrl,
            decoration: const InputDecoration(
              labelText: 'Allergens to avoid (optional)',
              hintText: 'e.g. peanut, shellfish',
              isDense: true,
            ),
          ),
        ),
        const SizedBox(height: Rs.s3),
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: onAdd,
              icon: const Icon(Icons.add),
              label: const Text('Add meal option'),
            ),
          ),
          const SizedBox(width: Rs.s2),
          Expanded(
            child: FilledButton(
              onPressed:
                  candidates.isEmpty || composing ? null : onCompose,
              child: Text(composing ? 'Composing…' : 'Compose plan'),
            ),
          ),
        ]),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: Rs.s2),
            child: Text(error!, style: const TextStyle(color: Rs.danger)),
          ),
        if (plan != null)
          Padding(
            padding: const EdgeInsets.only(top: Rs.s3),
            child: _PlanResult(result: plan!),
          ),
      ]),
    );
  }
}

class _SlotChip extends StatelessWidget {
  const _SlotChip({required this.slot});
  final String slot;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Rs.s2, vertical: 2),
      decoration: BoxDecoration(
        color: Rs.surfaceLow,
        borderRadius: BorderRadius.circular(Rs.rSm),
        border: Border.all(color: Rs.outline),
      ),
      child: Text(slot,
          style: const TextStyle(
              color: Rs.textSecondary,
              fontSize: 11,
              fontWeight: FontWeight.w700)),
    );
  }
}

/// The composed plan: per-slot picks, totals vs the targets actually used,
/// within-targets flag, planner warnings and the allergen disclaimer —
/// everything the wire returned, verbatim.
class _PlanResult extends StatelessWidget {
  const _PlanResult({required this.result});
  final DayPlanResult result;

  static String _fmt(double v) =>
      v == v.roundToDouble() ? '${v.toInt()}' : v.toStringAsFixed(0);

  @override
  Widget build(BuildContext context) {
    final plan = result.plan;
    return Container(
      padding: const EdgeInsets.all(Rs.s3),
      decoration: BoxDecoration(
        color: Rs.surfaceLow,
        borderRadius: BorderRadius.circular(Rs.rLg),
        border: Border.all(color: Rs.outline),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Expanded(
            child: Text('Suggested plan',
                style: TextStyle(fontWeight: FontWeight.w800)),
          ),
          Container(
            padding:
                const EdgeInsets.symmetric(horizontal: Rs.s2, vertical: 2),
            decoration: BoxDecoration(
              color: (plan.withinTargets ? Rs.lime : Colors.amber)
                  .withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(Rs.rSm),
              border: Border.all(
                  color: plan.withinTargets ? Rs.lime : Colors.amber),
            ),
            child: Text(
              plan.withinTargets ? 'Within targets' : 'Outside targets',
              style: TextStyle(
                  color: plan.withinTargets ? Rs.lime : Colors.amber,
                  fontSize: 11,
                  fontWeight: FontWeight.w700),
            ),
          ),
        ]),
        const SizedBox(height: Rs.s2),
        if (plan.meals.isEmpty)
          const Text('No slot could be filled from your options.',
              style: TextStyle(color: Rs.textSecondary, fontSize: 12))
        else
          for (final m in plan.meals)
            Padding(
              padding: const EdgeInsets.only(bottom: Rs.s1),
              child: Row(children: [
                _SlotChip(slot: m.slot),
                const SizedBox(width: Rs.s2),
                Expanded(
                  child: Text(
                    '${m.name} — ${_fmt(m.calories)} kcal, ${_fmt(m.proteinG)} g protein',
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
              ]),
            ),
        const Divider(height: Rs.s5, color: Rs.outline),
        Text(
          'Totals: ${_fmt(plan.totals.calories)} kcal • '
          '${_fmt(plan.totals.proteinG)} g protein vs '
          '${_fmt(result.targetsUsed.calories)} kcal • '
          '${_fmt(result.targetsUsed.proteinG)} g target',
          style: const TextStyle(color: Rs.textSecondary, fontSize: 12),
        ),
        for (final w in plan.warnings)
          Padding(
            padding: const EdgeInsets.only(top: Rs.s1),
            child: Text(w,
                style: const TextStyle(color: Colors.amber, fontSize: 12)),
          ),
        if (result.disclaimer.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: Rs.s2),
            child: Text(result.disclaimer,
                style: const TextStyle(
                    color: Rs.textSecondary, fontSize: 11)),
          ),
      ]),
    );
  }
}

/// Bottom-sheet form for one declared meal option: name, slot, and macros.
/// All four macros are required by the `MealCandidate` contract.
class _CandidateSheet extends StatefulWidget {
  const _CandidateSheet();

  @override
  State<_CandidateSheet> createState() => _CandidateSheetState();
}

class _CandidateSheetState extends State<_CandidateSheet> {
  final _name = TextEditingController();
  final _kcal = TextEditingController();
  final _protein = TextEditingController();
  final _carbs = TextEditingController();
  final _fat = TextEditingController();
  String _slot = MealSlots.breakfast;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _kcal.dispose();
    _protein.dispose();
    _carbs.dispose();
    _fat.dispose();
    super.dispose();
  }

  double? _parse(String s) => double.tryParse(s.trim());

  void _save() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Name the meal option.');
      return;
    }
    final kcal = _parse(_kcal.text);
    final protein = _parse(_protein.text);
    final carbs = _parse(_carbs.text);
    final fat = _parse(_fat.text);
    if (kcal == null || kcal < 0) {
      setState(() => _error = 'Calories must be a number ≥ 0.');
      return;
    }
    if (protein == null || carbs == null || fat == null) {
      setState(
          () => _error = 'Protein, carbs and fat are required numbers.');
      return;
    }
    Navigator.of(context).pop(MealCandidateInput(
      name: name,
      mealSlot: _slot,
      calories: kcal,
      proteinG: protein,
      carbsG: carbs,
      fatG: fat,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(Rs.s5, Rs.s5, Rs.s5, Rs.s5 + bottom),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text('Add meal option',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: Rs.s4),
        Semantics(
          label: 'Meal name',
          textField: true,
          child: TextField(
            controller: _name,
            decoration: const InputDecoration(
              labelText: 'Name',
              hintText: 'e.g. Chicken bowl',
            ),
          ),
        ),
        const SizedBox(height: Rs.s3),
        Semantics(
          label: 'Meal slot',
          child: DropdownButtonFormField<String>(
            initialValue: _slot,
            decoration: const InputDecoration(labelText: 'Slot'),
            items: [
              for (final s in MealSlots.all)
                DropdownMenuItem(value: s, child: Text(s)),
            ],
            onChanged: (v) => setState(() => _slot = v ?? _slot),
          ),
        ),
        const SizedBox(height: Rs.s3),
        Row(children: [
          Expanded(
            child: Semantics(
              label: 'Calories',
              textField: true,
              child: TextField(
                controller: _kcal,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'kcal'),
              ),
            ),
          ),
          const SizedBox(width: Rs.s2),
          Expanded(
            child: Semantics(
              label: 'Protein grams',
              textField: true,
              child: TextField(
                controller: _protein,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'protein g'),
              ),
            ),
          ),
        ]),
        const SizedBox(height: Rs.s3),
        Row(children: [
          Expanded(
            child: Semantics(
              label: 'Carbs grams',
              textField: true,
              child: TextField(
                controller: _carbs,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'carbs g'),
              ),
            ),
          ),
          const SizedBox(width: Rs.s2),
          Expanded(
            child: Semantics(
              label: 'Fat grams',
              textField: true,
              child: TextField(
                controller: _fat,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'fat g'),
              ),
            ),
          ),
        ]),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: Rs.s3),
            child:
                Text(_error!, style: const TextStyle(color: Rs.danger)),
          ),
        const SizedBox(height: Rs.s4),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: _save,
            child: const Text('Add option'),
          ),
        ),
      ]),
    );
  }
}
