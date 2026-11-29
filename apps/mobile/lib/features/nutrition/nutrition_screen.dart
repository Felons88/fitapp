/// Nutrition — a per-day food + water log pushed from the Progress tab.
///
/// Totals and targets come from `/v1/nutrition/day`; water from
/// `/v1/hydration/day` (the API exposes no water target, so none is shown).
/// Writes are `POST /v1/nutrition/entries` and `/v1/hydration/entries` with
/// contract-shaped bodies; each write triggers a refetch so the totals shown
/// are always server truth.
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
      if (!mounted) return;
      setState(() {
        _day = day;
        _hydration = hydration;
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
