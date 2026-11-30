/// Nutrition — a per-day food + water log pushed from the Progress tab.
///
/// Totals and targets come from `/v1/nutrition/day`; water from
/// `/v1/hydration/day` (the API exposes no water target, so none is shown).
/// Writes are `POST /v1/nutrition/entries` and `/v1/hydration/entries` with
/// contract-shaped bodies; each write triggers a refetch so the totals shown
/// are always server truth.
///
/// F33: the targets card reads `GET /v1/nutrition/targets` and its editor
/// posts the `NutritionInput` contract to `POST /v1/nutrition/targets` — the
/// server computes the macros (it never accepts them as input), so the
/// sheet collects the profile inputs and the card shows the server result.
///
/// F35: the protein card plots the day's `protein_g` total against the
/// targets row's `protein_g` — progress bar plus remaining grams, with
/// honest "no targets"/"unavailable" states that point at the editor.
library;

import 'package:flutter/material.dart';

import '../../core/api/repsense_api.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import 'nutrition_service.dart';

class NutritionScreen extends StatefulWidget {
  const NutritionScreen({super.key, required this.service});

  final NutritionService service;

  @override
  State<NutritionScreen> createState() => _NutritionScreenState();
}

class _NutritionScreenState extends State<NutritionScreen> {
  DateTime _date = DateTime.now();
  NutritionDay? _day;
  HydrationDay? _hydration;
  NutritionTargets? _targets;
  bool _targetsFailed = false;
  String? _error;
  bool _loading = false;
  bool _posting = false;

  String get _dateKey => localDateKey(_date);
  bool get _isToday => _dateKey == localDateKey(DateTime.now());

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
      final day = await widget.service.fetchDay(_dateKey);
      HydrationDay? hydration;
      try {
        hydration = await widget.service.fetchHydration(_dateKey);
      } catch (_) {
        // Water total is a bonus — a failed hydration read must not blank
        // the whole day view.
        hydration = null;
      }
      NutritionTargets? targets;
      var targetsFailed = false;
      try {
        targets = await widget.service.fetchTargets();
      } catch (_) {
        // Same bonus rule as hydration — but we keep the failure explicit so
        // the card says "unavailable" instead of "no targets".
        targetsFailed = true;
      }
      if (!mounted) return;
      setState(() {
        _day = day;
        _hydration = hydration;
        _targets = targets;
        _targetsFailed = targetsFailed;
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

  Future<void> _addWater() async {
    setState(() => _posting = true);
    try {
      await widget.service.addWaterEntry(localDate: _dateKey, ml: 250);
      if (!mounted) return;
      await _load();
    } on ApiError catch (e) {
      if (!mounted) return;
      _toast(e.message);
    } catch (e) {
      if (!mounted) return;
      _toast(e.toString());
    } finally {
      if (mounted) setState(() => _posting = false);
    }
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openAddFood() async {
    final added = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Rs.surfaceLow,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(Rs.rLg)),
      ),
      builder: (_) => _AddFoodSheet(
        localDate: _dateKey,
        service: widget.service,
      ),
    );
    if (added == true && mounted) await _load();
  }

  Future<void> _openTargets() async {
    final saved = await showModalBottomSheet<NutritionTargets>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Rs.surfaceLow,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(Rs.rLg)),
      ),
      builder: (_) => _TargetsSheet(
        service: widget.service,
        expectedVersion: _targets?.version,
      ),
    );
    if (saved == null || !mounted) return;
    await _load();
    if (!mounted) return;
    _toast(saved.isEstimate
        ? 'Targets updated — ${saved.kcal ?? '—'} kcal/day'
        : (saved.reason ?? 'No estimate — see a professional for targets.'));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Nutrition')),
      body: _buildBody(),
      floatingActionButton: _day == null
          ? null
          : Semantics(
              label: 'Add food entry',
              button: true,
              child: FloatingActionButton.extended(
                onPressed: _openAddFood,
                backgroundColor: Rs.lime,
                foregroundColor: Rs.onLime,
                icon: const Icon(Icons.add),
                label: const Text('Add food'),
              ),
            ),
    );
  }

  Widget _buildBody() {
    if (_loading && _day == null) {
      return const RsLoading(label: 'Loading nutrition day');
    }
    if (_error != null && _day == null) {
      return RsErrorView(message: _error!, onRetry: _load);
    }
    final day = _day;
    if (day == null) return const SizedBox.shrink();

    return ListView(padding: const EdgeInsets.all(Rs.s4), children: [
      _DateBar(
        dateKey: _dateKey,
        canGoForward: !_isToday,
        onBack: () => _shiftDay(-1),
        onForward: () => _shiftDay(1),
        onPick: _pickDate,
      ),
      const SizedBox(height: Rs.s4),
      _TotalsCard(
        day: day,
        hydration: _hydration,
        posting: _posting,
        onAddWater: _addWater,
      ),
      const SizedBox(height: Rs.s4),
      _ProteinCard(
        consumedG: day.totalProteinG,
        targets: _targets,
        loadFailed: _targetsFailed,
        onSetTargets: _openTargets,
      ),
      const SizedBox(height: Rs.s4),
      _TargetsCard(
        targets: _targets,
        loadFailed: _targetsFailed,
        onEdit: _openTargets,
      ),
      const SizedBox(height: Rs.s4),
      const Text('Food log',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
      const SizedBox(height: Rs.s2),
      if (day.entries.isEmpty)
        RsCard(
          semanticLabel: 'No food logged for this day',
          child: Column(children: [
            const Icon(Icons.restaurant_outlined, color: Rs.lime, size: 28),
            const SizedBox(height: Rs.s2),
            const Text('Nothing logged yet',
                style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: Rs.s1),
            const Text('Add your first food entry for this day.',
                style: TextStyle(color: Rs.textSecondary)),
            const SizedBox(height: Rs.s3),
            FilledButton.icon(
              onPressed: _openAddFood,
              icon: const Icon(Icons.add),
              label: const Text('Add food'),
            ),
          ]),
        )
      else
        for (final e in day.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: Rs.s2),
            child: _FoodRow(entry: e),
          ),
      const SizedBox(height: Rs.s8 * 2),
    ]);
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
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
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
          // Forward of today is disabled — the API has no future days.
          onPressed: canGoForward ? onForward : null,
          icon: const Icon(Icons.chevron_right),
        ),
      ]);
}

class _TotalsCard extends StatelessWidget {
  const _TotalsCard({
    required this.day,
    required this.hydration,
    required this.posting,
    required this.onAddWater,
  });

  final NutritionDay day;
  final HydrationDay? hydration;
  final bool posting;
  final VoidCallback onAddWater;

  @override
  Widget build(BuildContext context) {
    return RsCard(
      semanticLabel: 'Daily totals',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (day.allEstimated && day.entries.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: Rs.s2),
            child: _badge('estimate'),
          ),
        _TotalRow(
          label: 'Calories',
          value: '${day.totalKcal}',
          target: day.targetKcal == null ? null : '${day.targetKcal} kcal',
          unit: 'kcal',
        ),
        const SizedBox(height: Rs.s2),
        _TotalRow(
          label: 'Protein',
          value: _fmt(day.totalProteinG),
          target:
              day.targetProteinG == null ? null : '${_fmt(day.targetProteinG!)} g',
          unit: 'g',
        ),
        if (day.targetKcal == null && day.targetProteinG == null)
          const Padding(
            padding: EdgeInsets.only(top: Rs.s2),
            child: Text('No targets set yet — totals only.',
                style: TextStyle(color: Rs.textSecondary, fontSize: 12)),
          ),
        const Divider(height: Rs.s6, color: Rs.outline),
        Row(children: [
          const Icon(Icons.water_drop_outlined, color: Rs.lime, size: 20),
          const SizedBox(width: Rs.s2),
          Expanded(
            child: Text(
              hydration == null
                  ? 'Water: unavailable'
                  : 'Water: ${hydration!.totalMl} ml',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          Semantics(
            label: 'Add 250 millilitres of water',
            button: true,
            child: FilledButton.tonalIcon(
              onPressed: posting ? null : onAddWater,
              icon: const Icon(Icons.add),
              label: const Text('+250 ml'),
              style: FilledButton.styleFrom(
                minimumSize: const Size(Rs.minTarget, Rs.minTarget),
              ),
            ),
          ),
        ]),
      ]),
    );
  }

  static String _fmt(double v) =>
      v == v.roundToDouble() ? '${v.toInt()}' : v.toStringAsFixed(0);
}

Widget _badge(String text) => Container(
      padding: const EdgeInsets.symmetric(horizontal: Rs.s2, vertical: 2),
      decoration: BoxDecoration(
        color: Rs.surfaceLow,
        borderRadius: BorderRadius.circular(Rs.rSm),
        border: Border.all(color: Rs.lime),
      ),
      child: Text(text,
          style: const TextStyle(
              color: Rs.lime, fontSize: 11, fontWeight: FontWeight.w700)),
    );

class _TotalRow extends StatelessWidget {
  const _TotalRow({
    required this.label,
    required this.value,
    required this.unit,
    this.target,
  });

  final String label;
  final String value;
  final String unit;
  final String? target;

  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(child: Text(label, style: const TextStyle(fontSize: 16))),
        Text('$value $unit',
            style:
                const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        if (target != null)
          Text(' / $target',
              style: const TextStyle(color: Rs.textSecondary)),
      ]);
}

class _FoodRow extends StatelessWidget {
  const _FoodRow({required this.entry});
  final FoodEntry entry;

  @override
  Widget build(BuildContext context) {
    final parts = <String>[
      if (entry.kcal != null) '${entry.kcal} kcal',
      if (entry.proteinG != null)
        '${entry.proteinG!.toStringAsFixed(0)} g protein',
    ];
    return RsCard(
      padding: const EdgeInsets.symmetric(horizontal: Rs.s4, vertical: Rs.s3),
      semanticLabel:
          'Food ${entry.description}${parts.isEmpty ? '' : ', ${parts.join(', ')}'}',
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(entry.description,
                style: const TextStyle(fontWeight: FontWeight.w600)),
            if (parts.isNotEmpty)
              Text(parts.join(' • '),
                  style: const TextStyle(
                      color: Rs.textSecondary, fontSize: 13)),
          ]),
        ),
        if (entry.isEstimate) _badge('estimate'),
      ]),
    );
  }
}

/// Bottom-sheet form: description (required), kcal, protein. Posts the
/// FoodEntry contract for the sheet's [localDate].
class _AddFoodSheet extends StatefulWidget {
  const _AddFoodSheet({required this.localDate, required this.service});

  final String localDate;
  final NutritionService service;

  @override
  State<_AddFoodSheet> createState() => _AddFoodSheetState();
}

class _AddFoodSheetState extends State<_AddFoodSheet> {
  final _description = TextEditingController();
  final _kcal = TextEditingController();
  final _protein = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _description.dispose();
    _kcal.dispose();
    _protein.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final desc = _description.text.trim();
    if (desc.isEmpty) {
      setState(() => _error = 'Describe what you ate.');
      return;
    }
    final kcal = int.tryParse(_kcal.text.trim());
    if (_kcal.text.trim().isNotEmpty && kcal == null) {
      setState(() => _error = 'Calories must be a whole number.');
      return;
    }
    final protein = double.tryParse(_protein.text.trim());
    if (_protein.text.trim().isNotEmpty && protein == null) {
      setState(() => _error = 'Protein must be a number of grams.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.service.addFoodEntry(
        localDate: widget.localDate,
        description: desc,
        kcal: kcal,
        proteinG: protein,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(Rs.s5, Rs.s5, Rs.s5, Rs.s5 + bottom),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('Add food — ${widget.localDate}',
            style:
                const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: Rs.s4),
        Semantics(
          label: 'Food description',
          textField: true,
          child: TextField(
            controller: _description,
            decoration: const InputDecoration(
              labelText: 'Description',
              hintText: 'e.g. Chicken bowl',
            ),
          ),
        ),
        const SizedBox(height: Rs.s3),
        Row(children: [
          Expanded(
            child: Semantics(
              label: 'Calories, optional',
              textField: true,
              child: TextField(
                controller: _kcal,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'kcal (optional)'),
              ),
            ),
          ),
          const SizedBox(width: Rs.s3),
          Expanded(
            child: Semantics(
              label: 'Protein grams, optional',
              textField: true,
              child: TextField(
                controller: _protein,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration:
                    const InputDecoration(labelText: 'protein g (optional)'),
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
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'Saving…' : 'Save entry'),
          ),
        ),
      ]),
    );
  }
}

/// F35 — protein progress for the viewed day: [consumedG] (the day totals
/// already on screen) against the `protein_g` from `GET /v1/nutrition/targets`.
/// Every state is honest: a failed targets read says "unavailable" but still
/// shows the grams eaten; no row / referral / a missing protein_g says so
/// plainly and points at the targets editor — never a fabricated goal.
class _ProteinCard extends StatelessWidget {
  const _ProteinCard({
    required this.consumedG,
    required this.targets,
    required this.loadFailed,
    required this.onSetTargets,
  });

  /// Summed protein for the viewed day (`/v1/nutrition/day` totals).
  final double consumedG;
  final NutritionTargets? targets;

  /// True when `GET /v1/nutrition/targets` failed (not merely absent).
  final bool loadFailed;
  final VoidCallback onSetTargets;

  static String _fmt(double v) =>
      v == v.roundToDouble() ? '${v.toInt()}' : v.toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    final t = targets;
    final targetG = (t != null && t.isEstimate) ? t.proteinG : null;
    return RsCard(
      semanticLabel: 'Protein progress',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.egg_alt_outlined, color: Rs.lime, size: 20),
          const SizedBox(width: Rs.s2),
          const Expanded(
            child: Text('Protein today',
                style: TextStyle(fontWeight: FontWeight.w700)),
          ),
          Text('${_fmt(consumedG)} g',
              style: const TextStyle(
                  fontSize: 18, fontWeight: FontWeight.w800)),
          if (targetG != null)
            Text(' / $targetG g',
                style: const TextStyle(color: Rs.textSecondary)),
        ]),
        const SizedBox(height: Rs.s2),
        if (loadFailed)
          const Text(
              'Protein target unavailable right now — grams eaten are still shown.',
              style: TextStyle(color: Rs.textSecondary, fontSize: 13))
        else if (t == null)
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text(
                'No targets set — compute your daily targets to track protein progress.',
                style: TextStyle(color: Rs.textSecondary, fontSize: 13)),
            const SizedBox(height: Rs.s2),
            Semantics(
              label: 'Set targets to track protein',
              button: true,
              child: FilledButton.tonal(
                onPressed: onSetTargets,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(Rs.minTarget, Rs.minTarget),
                ),
                child: const Text('Set up targets'),
              ),
            ),
          ])
        else if (!t.isEstimate)
          const Text(
              'No protein target — your details point to professional guidance, so no number is estimated.',
              style: TextStyle(color: Rs.textSecondary, fontSize: 13))
        else if (targetG == null)
          const Text('Targets saved without a protein goal.',
              style: TextStyle(color: Rs.textSecondary, fontSize: 13))
        else ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(Rs.rSm),
            child: LinearProgressIndicator(
              value: (consumedG / targetG).clamp(0.0, 1.0).toDouble(),
              minHeight: 8,
              backgroundColor: Rs.surfaceLow,
              valueColor: const AlwaysStoppedAnimation(Rs.lime),
            ),
          ),
          const SizedBox(height: Rs.s2),
          Text(
            consumedG >= targetG
                ? 'Target reached — ${_fmt(consumedG - targetG)} g over.'
                : '${_fmt(targetG - consumedG)} g remaining today.',
            style: const TextStyle(color: Rs.textSecondary, fontSize: 13),
          ),
        ],
      ]),
    );
  }
}

/// F33 — the server-computed nutrition targets with an entry point to the
/// editor. Every state is honest: `estimate` shows the computed macros,
/// `refer_professional` says guidance is needed, absent says "not set", and
/// a failed read says "unavailable" (the editor still opens — the POST is
/// independent of the GET).
class _TargetsCard extends StatelessWidget {
  const _TargetsCard({
    required this.targets,
    required this.loadFailed,
    required this.onEdit,
  });

  final NutritionTargets? targets;
  final bool loadFailed;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final t = targets;
    final buttonLabel = t == null ? 'Set targets' : 'Edit targets';
    return RsCard(
      semanticLabel: 'Nutrition targets',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.track_changes_outlined, color: Rs.lime, size: 20),
          const SizedBox(width: Rs.s2),
          const Expanded(
            child: Text('Daily targets',
                style: TextStyle(fontWeight: FontWeight.w700)),
          ),
          Semantics(
            label: buttonLabel,
            button: true,
            child: FilledButton.tonal(
              onPressed: onEdit,
              style: FilledButton.styleFrom(
                minimumSize: const Size(Rs.minTarget, Rs.minTarget),
              ),
              child: Text(buttonLabel),
            ),
          ),
        ]),
        const SizedBox(height: Rs.s2),
        if (loadFailed)
          const Text('Targets unavailable right now — you can still update them.',
              style: TextStyle(color: Rs.textSecondary, fontSize: 13))
        else if (t == null)
          const Text(
              'No targets computed yet — tell us about you and the server estimates them.',
              style: TextStyle(color: Rs.textSecondary, fontSize: 13))
        else if (t.isEstimate) ...[
          _TargetLine(label: 'Calories', value: '${t.kcal} kcal'),
          if (t.proteinG != null)
            _TargetLine(label: 'Protein', value: '${t.proteinG} g'),
          if (t.carbsG != null)
            _TargetLine(label: 'Carbs', value: '${t.carbsG} g'),
          if (t.fatG != null)
            _TargetLine(label: 'Fat', value: '${t.fatG} g'),
          const SizedBox(height: Rs.s1),
          Text(
            'Estimated${t.method == null ? '' : ' (${t.method})'} — individual needs vary.',
            style: const TextStyle(color: Rs.textSecondary, fontSize: 12),
          ),
        ] else
          const Text(
              'No estimate — your details point to professional guidance. A doctor or registered dietitian should set these.',
              style: TextStyle(color: Rs.textSecondary, fontSize: 13)),
      ]),
    );
  }
}

class _TargetLine extends StatelessWidget {
  const _TargetLine({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Row(children: [
          Expanded(
            child:
                Text(label, style: const TextStyle(color: Rs.textSecondary)),
          ),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w700)),
        ]),
      );
}

/// F33 edit sheet — collects the `NutritionInput` contract fields and posts
/// them; the macros are computed server-side and come back in the response.
/// Ranges match the contract so obviously-invalid input is caught locally.
class _TargetsSheet extends StatefulWidget {
  const _TargetsSheet({required this.service, this.expectedVersion});

  final NutritionService service;

  /// Version from `GET /v1/nutrition/targets`, sent as `If-Match` when known.
  final int? expectedVersion;

  @override
  State<_TargetsSheet> createState() => _TargetsSheetState();
}

class _TargetsSheetState extends State<_TargetsSheet> {
  final _age = TextEditingController();
  final _weight = TextEditingController();
  final _height = TextEditingController();
  String? _sex;
  String _activity = 'moderate';
  String _goal = 'maintain';
  bool _pregnantOrNursing = false;
  bool _medicalRestriction = false;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _age.dispose();
    _weight.dispose();
    _height.dispose();
    super.dispose();
  }

  void _fail(String message) => setState(() => _error = message);

  Future<void> _save() async {
    final age = int.tryParse(_age.text.trim());
    if (age == null || age < 13 || age > 110) {
      return _fail('Age must be a whole number between 13 and 110.');
    }
    final sex = _sex;
    if (sex == null) return _fail('Choose a sex for the estimate.');
    final weight = double.tryParse(_weight.text.trim());
    if (weight == null || weight < 30 || weight > 400) {
      return _fail('Weight must be between 30 and 400 kg.');
    }
    final height = double.tryParse(_height.text.trim());
    if (height == null || height < 120 || height > 250) {
      return _fail('Height must be between 120 and 250 cm.');
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final result = await widget.service.saveTargets(
        age: age,
        sex: sex,
        weightKg: weight,
        heightCm: height,
        activity: _activity,
        goal: _goal,
        pregnantOrNursing: _pregnantOrNursing,
        medicalRestriction: _medicalRestriction,
        expectedVersion: widget.expectedVersion,
      );
      if (!mounted) return;
      Navigator.of(context).pop(result);
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(Rs.s5, Rs.s5, Rs.s5, Rs.s5 + bottom),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Edit nutrition targets',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: Rs.s2),
          const Text(
            'Targets are estimated on the server (Mifflin-St Jeor) from your details — the API does not accept hand-entered macros.',
            style: TextStyle(color: Rs.textSecondary, fontSize: 12),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: Rs.s4),
          Row(children: [
            Expanded(
              child: Semantics(
                label: 'Age in years',
                textField: true,
                child: TextField(
                  controller: _age,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Age'),
                ),
              ),
            ),
            const SizedBox(width: Rs.s3),
            Expanded(
              child: Semantics(
                label: 'Weight in kilograms',
                textField: true,
                child: TextField(
                  controller: _weight,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Weight kg'),
                ),
              ),
            ),
            const SizedBox(width: Rs.s3),
            Expanded(
              child: Semantics(
                label: 'Height in centimetres',
                textField: true,
                child: TextField(
                  controller: _height,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Height cm'),
                ),
              ),
            ),
          ]),
          const SizedBox(height: Rs.s3),
          Semantics(
            label: 'Sex used by the estimate',
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<String>(
                showSelectedIcon: false,
                // Sex is required by the contract but starts unchosen —
                // _save() reports the honest "choose a sex" error.
                emptySelectionAllowed: true,
                segments: const [
                  ButtonSegment(value: 'female', label: Text('Female')),
                  ButtonSegment(value: 'male', label: Text('Male')),
                ],
                selected: {?_sex},
                onSelectionChanged: (s) => setState(() => _sex = s.first),
              ),
            ),
          ),
          const SizedBox(height: Rs.s3),
          Semantics(
            label: 'Activity level',
            child: DropdownButtonFormField<String>(
              initialValue: _activity,
              decoration: const InputDecoration(labelText: 'Activity'),
              items: const [
                DropdownMenuItem(
                    value: 'sedentary', child: Text('Sedentary')),
                DropdownMenuItem(
                    value: 'light', child: Text('Light activity')),
                DropdownMenuItem(
                    value: 'moderate', child: Text('Moderate activity')),
                DropdownMenuItem(value: 'active', child: Text('Active')),
              ],
              onChanged: (v) =>
                  setState(() => _activity = v ?? _activity),
            ),
          ),
          const SizedBox(height: Rs.s3),
          Semantics(
            label: 'Goal',
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<String>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: 'maintain', label: Text('Maintain')),
                  ButtonSegment(value: 'lose', label: Text('Lose')),
                  ButtonSegment(value: 'gain', label: Text('Gain')),
                ],
                selected: {_goal},
                onSelectionChanged: (s) => setState(() => _goal = s.first),
              ),
            ),
          ),
          CheckboxListTile(
            title: const Text('Pregnant or nursing'),
            value: _pregnantOrNursing,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            onChanged: (v) =>
                setState(() => _pregnantOrNursing = v ?? false),
          ),
          CheckboxListTile(
            title: const Text('Medical condition or dietary restriction'),
            value: _medicalRestriction,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            onChanged: (v) =>
                setState(() => _medicalRestriction = v ?? false),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: Rs.s2),
              child: Text(_error!, style: const TextStyle(color: Rs.danger)),
            ),
          const SizedBox(height: Rs.s4),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? 'Saving…' : 'Save targets'),
            ),
          ),
        ]),
      ),
    );
  }
}
