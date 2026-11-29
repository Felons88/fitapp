/// F27 — body measurement tracking (dedicated screen).
///
/// Latest-per-kind summary (`GET /v1/measurements/latest`), an add-entry
/// form (`POST /v1/measurements`: kind, value, date, notes — the stored
/// unit is server-derived, never client-chosen), kind filter chips for
/// per-metric history (`GET /v1/measurements?kind=`), and edit/delete on
/// each row (`PATCH` with `If-Match`, `DELETE`) shown only when the service
/// was wired with an [AuthClient].
///
/// Values render with the server-stored unit verbatim — the screen never
/// converts or guesses units. A failed submit keeps entered data for
/// retry; a 422 surfaces the server's field-level message verbatim.
///
/// Pushed from the Progress tab and deep-linkable via `/measurements`.
library;

import 'package:flutter/material.dart';

import '../../core/api/repsense_api.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import 'measurements_service.dart';

class MeasurementsScreen extends StatefulWidget {
  const MeasurementsScreen({super.key, this.service});

  /// Null only when no [RepSenseApi] was wired; renders "not connected".
  final MeasurementsService? service;

  @override
  State<MeasurementsScreen> createState() => _MeasurementsScreenState();
}

class _MeasurementsScreenState extends State<MeasurementsScreen> {
  List<Measurement>? _measurements;
  List<Measurement>? _latest;
  String? _kind; // null = All
  String? _error;
  bool _loading = false;

  static String _today() {
    final n = DateTime.now();
    return '${n.year.toString().padLeft(4, '0')}-'
        '${n.month.toString().padLeft(2, '0')}-'
        '${n.day.toString().padLeft(2, '0')}';
  }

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
      final results = await Future.wait([
        service.fetchMeasurements(kind: _kind),
        service.fetchLatest(),
      ]);
      if (!mounted) return;
      setState(() {
        _measurements = results[0];
        _latest = results[1];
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

  void _filter(String? kind) {
    setState(() {
      _kind = kind;
      _measurements = null;
    });
    _load();
  }

  Future<void> _confirmDelete(Measurement m) async {
    final service = widget.service;
    if (service == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete measurement?'),
        content: Text(
            'Delete the ${measurementKindLabel(m.kind)} entry from ${m.measuredOn}?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await service.deleteMeasurement(m);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Measurement deleted')));
      await _load();
    } on ApiError catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _openAdd() async {
    final service = widget.service;
    if (service == null) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => _MeasurementDialog(
        title: 'Add measurement',
        initialDate: _today(),
        onSave: (kind, value, date, notes) => service.addMeasurement(
            kind: kind, value: value, measuredOn: date, notes: notes),
      ),
    );
    if (saved != true || !mounted) return;
    await _load();
  }

  Future<void> _openEdit(Measurement m) async {
    final service = widget.service;
    if (service == null) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => _MeasurementDialog(
        title: 'Edit measurement',
        initialDate: m.measuredOn,
        initialKind: m.kind,
        kindLocked: true,
        initialValue: m.value,
        initialNotes: m.notes,
        onSave: (kind, value, date, notes) =>
            service.updateMeasurement(m,
                value: value,
                measuredOn: date,
                notes: notes,
                clearNotes: notes == null || notes.trim().isEmpty),
      ),
    );
    if (saved != true || !mounted) return;
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
          backgroundColor: Rs.bg, title: const Text('Measurements')),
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
            title: 'Measurements not connected',
            subtitle: 'No API client is configured for this session.',
          ),
        ),
      );
    }
    final measurements = _measurements;
    if (_loading && measurements == null) {
      return const SafeArea(
          child: RsLoading(label: 'Loading measurements'));
    }
    if (_error != null && measurements == null) {
      return SafeArea(child: RsErrorView(message: _error!, onRetry: _load));
    }
    if (measurements == null) return const SizedBox.shrink();

    final latest = _latest ?? const <Measurement>[];
    return SafeArea(
      child: RefreshIndicator(
        color: Rs.lime,
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(Rs.s4),
          children: [
            RsCard(
              semanticLabel: 'Latest measurement per metric',
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Current',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w700)),
                    const SizedBox(height: Rs.s2),
                    if (latest.isEmpty)
                      const Text('No measurements yet — add one below.',
                          style: TextStyle(color: Rs.textSecondary))
                    else
                      Wrap(spacing: Rs.s2, runSpacing: Rs.s2, children: [
                        for (final m in latest)
                          Semantics(
                            label:
                                'Latest ${measurementKindLabel(m.kind)}: ${_fmt(m.value)} ${m.unit} on ${m.measuredOn}',
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: Rs.s3, vertical: Rs.s2),
                              decoration: BoxDecoration(
                                color: Rs.surfaceLow,
                                borderRadius:
                                    BorderRadius.circular(Rs.rSm),
                                border: Border.all(color: Rs.outline),
                              ),
                              child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                        measurementKindLabel(m.kind),
                                        style: const TextStyle(
                                            color: Rs.textSecondary,
                                            fontSize: 11)),
                                    Text(
                                        '${_fmt(m.value)} ${m.unit}',
                                        style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight:
                                                FontWeight.w700)),
                                  ]),
                            ),
                          ),
                      ]),
                  ]),
            ),
            const SizedBox(height: Rs.s3),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _openAdd,
                icon: const Icon(Icons.add),
                label: const Text('Add measurement'),
              ),
            ),
            const SizedBox(height: Rs.s3),
            RsCard(
              semanticLabel: 'Filter history by metric',
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('History',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w700)),
                    const SizedBox(height: Rs.s2),
                    Wrap(spacing: Rs.s2, runSpacing: Rs.s2, children: [
                      ChoiceChip(
                        label: const Text('All'),
                        selected: _kind == null,
                        onSelected: (_) => _filter(null),
                      ),
                      for (final k in kMeasurementKinds)
                        ChoiceChip(
                          label: Text(measurementKindLabel(k)),
                          selected: _kind == k,
                          onSelected: (_) => _filter(k),
                        ),
                    ]),
                  ]),
            ),
            const SizedBox(height: Rs.s3),
            RsCard(
              semanticLabel: _kind == null
                  ? 'Measurement history'
                  : '${measurementKindLabel(_kind!)} history',
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (measurements.isEmpty)
                      Text(
                        _kind == null
                            ? 'No measurements recorded yet.'
                            : 'No ${measurementKindLabel(_kind!)} entries yet.',
                        style:
                            const TextStyle(color: Rs.textSecondary),
                      )
                    else
                      for (final m in measurements)
                        _MeasurementRow(
                          measurement: m,
                          canMutate: service.canMutate,
                          onEdit: () => _openEdit(m),
                          onDelete: () => _confirmDelete(m),
                        ),
                  ]),
            ),
            const SizedBox(height: Rs.s6),
          ],
        ),
      ),
    );
  }

  static String _fmt(double v) =>
      v == v.roundToDouble() ? '${v.toInt()}' : v.toStringAsFixed(1);
}

/// Add/edit dialog: kind picker (locked when editing — kind is immutable),
/// value, date and notes. Returns true after a successful save; field-level
/// 422s surface inline and keep the entered data.
class _MeasurementDialog extends StatefulWidget {
  const _MeasurementDialog({
    required this.title,
    required this.initialDate,
    this.initialKind,
    this.kindLocked = false,
    this.initialValue,
    this.initialNotes,
    this.onSave,
  });

  final String title;
  final String initialDate;
  final String? initialKind;
  final bool kindLocked;
  final double? initialValue;
  final String? initialNotes;

  /// `(kind, value, measuredOn, notes)` → the saved row (POST for add,
  /// PATCH for edit).
  final Future<Measurement> Function(
          String kind, double value, String date, String? notes)?
      onSave;

  @override
  State<_MeasurementDialog> createState() => _MeasurementDialogState();
}

class _MeasurementDialogState extends State<_MeasurementDialog> {
  late String _kind = widget.initialKind ?? 'weight';
  late final TextEditingController _value = TextEditingController(
      text: widget.initialValue == null
          ? ''
          : _fmt(widget.initialValue!));
  late final TextEditingController _notes =
      TextEditingController(text: widget.initialNotes ?? '');
  late String _date = widget.initialDate;
  String? _error;
  bool _saving = false;

  static String _fmt(double v) =>
      v == v.roundToDouble() ? '${v.toInt()}' : '$v';

  @override
  void dispose() {
    _value.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime.tryParse(_date) ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
    );
    if (picked == null || !mounted) return;
    setState(() => _date =
        '${picked.year.toString().padLeft(4, '0')}-'
        '${picked.month.toString().padLeft(2, '0')}-'
        '${picked.day.toString().padLeft(2, '0')}');
  }

  Future<void> _save() async {
    final value = double.tryParse(_value.text.trim());
    if (value == null || value <= 0) {
      setState(() => _error = 'Enter a positive numeric value.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final notes = _notes.text.trim().isEmpty ? null : _notes.text;
      await widget.onSave!(_kind, value, _date, notes);
      if (!mounted) return;
      Navigator.pop(context, true);
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Measurement saved')));
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.fieldErrors.values.isNotEmpty
            ? e.fieldErrors.values.join(' ')
            : e.message;
        _saving = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _saving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<String>(
            initialValue: _kind,
            decoration: const InputDecoration(labelText: 'Metric'),
            items: [
              for (final k in kMeasurementKinds)
                DropdownMenuItem(
                    value: k, child: Text(measurementKindLabel(k))),
            ],
            onChanged: widget.kindLocked
                ? null
                : (v) => setState(() => _kind = v ?? _kind),
          ),
          TextField(
            controller: _value,
            keyboardType:
                const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
                labelText: 'Value',
                hintText: 'Unit is set by your profile'),
          ),
          const SizedBox(height: Rs.s2),
          Row(children: [
            Expanded(
                child: Text('Date: $_date',
                    style: const TextStyle(fontSize: 13))),
            TextButton(
                onPressed: _pickDate, child: const Text('Pick')),
          ]),
          TextField(
            controller: _notes,
            maxLength: 500,
            decoration: const InputDecoration(
                labelText: 'Notes (optional)', counterText: ''),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: Rs.s2),
              child: Text(_error!,
                  style:
                      const TextStyle(color: Rs.danger, fontSize: 12)),
            ),
        ]),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel')),
        FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'Saving…' : 'Save')),
      ],
    );
  }
}

class _MeasurementRow extends StatelessWidget {
  const _MeasurementRow({
    required this.measurement,
    required this.canMutate,
    required this.onEdit,
    required this.onDelete,
  });

  final Measurement measurement;
  final bool canMutate;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  static String _fmt(double v) =>
      v == v.roundToDouble() ? '${v.toInt()}' : v.toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    final m = measurement;
    return Semantics(
      label:
          '${measurementKindLabel(m.kind)} ${_fmt(m.value)} ${m.unit} on ${m.measuredOn}',
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Rs.s2),
        child: Row(children: [
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(measurementKindLabel(m.kind),
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w700)),
              Text(m.measuredOn,
                  style: const TextStyle(
                      color: Rs.textSecondary, fontSize: 12)),
              if (m.notes != null)
                Text(m.notes!,
                    style: const TextStyle(
                        color: Rs.textSecondary, fontSize: 11)),
            ]),
          ),
          Text('${_fmt(m.value)} ${m.unit}',
              style: const TextStyle(
                  fontSize: 14, fontWeight: FontWeight.w700)),
          if (canMutate) ...[
            IconButton(
              tooltip: 'Edit measurement',
              icon: const Icon(Icons.edit_outlined,
                  color: Rs.textSecondary, size: 20),
              onPressed: onEdit,
            ),
            IconButton(
              tooltip: 'Delete measurement',
              icon: const Icon(Icons.delete_outline,
                  color: Rs.textSecondary, size: 20),
              onPressed: onDelete,
            ),
          ],
        ]),
      ),
    );
  }
}
