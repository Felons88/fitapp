/// F30 — fitness assessments (dedicated screen).
///
/// Protocol picker over the server's fixed catalog (`GET
/// /v1/assessments/protocols`), a record form (`POST /v1/assessments`:
/// value, date, fatigued flag, notes — all fields optional per contract),
/// the per-protocol comparison card (`GET
/// /v1/assessments/:protocol/compare`: baseline or latest-vs-previous with
/// the server caveat verbatim; a 404 is the honest "no results yet" state),
/// and the result history with delete (`DELETE /v1/assessments/:id`, shown
/// only when the service was wired with an [AuthClient]).
///
/// Benchmarks are only ever compared within one protocol — the screen never
/// offers cross-protocol comparison, and never computes a comparison
/// client-side. Entered form data is preserved on a failed submit.
///
/// Pushed from the Progress tab and deep-linkable via `/assessments`.
library;

import 'package:flutter/material.dart';

import '../../core/api/repsense_api.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import 'assessments_service.dart';

class AssessmentsScreen extends StatefulWidget {
  const AssessmentsScreen({super.key, this.service});

  /// Null only when no [RepSenseApi] was wired; renders "not connected".
  final AssessmentsService? service;

  @override
  State<AssessmentsScreen> createState() => _AssessmentsScreenState();
}

class _AssessmentsScreenState extends State<AssessmentsScreen> {
  List<AssessmentProtocol>? _protocols;
  AssessmentProtocol? _selected;
  List<AssessmentResult>? _results;
  AssessmentComparison? _comparison;

  /// Server message when compare 404s (e.g. 'No results for this protocol').
  String? _compareEmpty;
  String? _error;
  String? _formError;
  bool _loading = false;
  bool _submitting = false;

  final _value = TextEditingController();
  final _notes = TextEditingController();
  bool _fatigued = false;
  late String _date = _today();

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

  @override
  void dispose() {
    _value.dispose();
    _notes.dispose();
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
      final protocols = await service.fetchProtocols();
      final selected = _selected ?? (protocols.isEmpty ? null : protocols.first);
      List<AssessmentResult>? results;
      AssessmentComparison? comparison;
      String? compareEmpty;
      if (selected != null) {
        results = await service.fetchResults(protocol: selected.code);
        try {
          comparison = await service.fetchCompare(selected.code);
        } on ApiError catch (e) {
          if (e.status != 404) rethrow;
          compareEmpty = e.message;
        }
      }
      if (!mounted) return;
      setState(() {
        _protocols = protocols;
        _selected = selected;
        _results = results;
        _comparison = comparison;
        _compareEmpty = compareEmpty;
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

  /// Switch protocol: reload only that protocol's results + comparison.
  Future<void> _select(AssessmentProtocol p) async {
    final service = widget.service;
    if (service == null || p.code == _selected?.code) return;
    setState(() {
      _selected = p;
      _results = null;
      _comparison = null;
      _compareEmpty = null;
      _formError = null;
    });
    try {
      final results = await service.fetchResults(protocol: p.code);
      AssessmentComparison? comparison;
      String? compareEmpty;
      try {
        comparison = await service.fetchCompare(p.code);
      } on ApiError catch (e) {
        if (e.status != 404) rethrow;
        compareEmpty = e.message;
      }
      if (!mounted) return;
      setState(() {
        _results = results;
        _comparison = comparison;
        _compareEmpty = compareEmpty;
      });
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    }
  }

  Future<void> _submit() async {
    final service = widget.service;
    final protocol = _selected;
    if (service == null || protocol == null || _submitting) return;
    final value = double.tryParse(_value.text.trim());
    if (value == null) {
      setState(
          () => _formError = 'Enter a numeric ${protocol.metric} value.');
      return;
    }
    setState(() {
      _submitting = true;
      _formError = null;
    });
    try {
      await service.recordResult(
        protocol: protocol.code,
        value: value,
        localDate: _date,
        fatigued: _fatigued,
        notes: _notes.text,
      );
      if (!mounted) return;
      setState(() {
        _value.clear();
        _notes.clear();
        _fatigued = false;
        _date = _today();
        _submitting = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Result recorded')));
      await _load();
    } on ApiError catch (e) {
      // Field-level 422 surfaces verbatim; entered data stays put for retry.
      if (!mounted) return;
      setState(() {
        _formError = e.fieldErrors.values.isNotEmpty
            ? e.fieldErrors.values.join(' ')
            : e.message;
        _submitting = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _formError = e.toString();
        _submitting = false;
      });
    }
  }

  Future<void> _confirmDelete(AssessmentResult r) async {
    final service = widget.service;
    if (service == null) return;
    final protocol = _selected;
    final name = protocol?.name ?? r.protocol;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete result?'),
        content:
            Text('Delete the $name result from ${r.localDate}?'),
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
      await service.deleteResult(r);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Result deleted')));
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
          backgroundColor: Rs.bg, title: const Text('Assessments')),
      body: _body(),
    );
  }

  Widget _body() {
    if (widget.service == null) {
      return const SafeArea(
        child: Center(
          child: RsUnavailable(
            icon: Icons.cloud_off_outlined,
            title: 'Assessments not connected',
            subtitle: 'No API client is configured for this session.',
          ),
        ),
      );
    }
    final protocols = _protocols;
    if (_loading && protocols == null) {
      return const SafeArea(
          child: RsLoading(label: 'Loading assessments'));
    }
    if (_error != null && protocols == null) {
      return SafeArea(child: RsErrorView(message: _error!, onRetry: _load));
    }
    if (protocols == null) return const SizedBox.shrink();

    final selected = _selected;
    return SafeArea(
      child: RefreshIndicator(
        color: Rs.lime,
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(Rs.s4),
          children: [
            const Text(
              'Benchmark yourself against an approved protocol. Results '
              'are only compared within the same protocol.',
              style: TextStyle(color: Rs.textSecondary, fontSize: 12),
            ),
            const SizedBox(height: Rs.s3),
            RsCard(
              semanticLabel: 'Assessment protocol picker',
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Protocol',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w700)),
                    const SizedBox(height: Rs.s2),
                    if (protocols.isEmpty)
                      const Text('No protocols published.',
                          style: TextStyle(color: Rs.textSecondary))
                    else
                      Wrap(spacing: Rs.s2, runSpacing: Rs.s2, children: [
                        for (final p in protocols)
                          ChoiceChip(
                            label: Text(p.name),
                            selected: p.code == selected?.code,
                            onSelected: (_) => _select(p),
                          ),
                      ]),
                  ]),
            ),
            if (selected != null) ...[
              const SizedBox(height: Rs.s3),
              RsCard(
                semanticLabel:
                    '${selected.name} instructions and valid range',
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(selected.instructions,
                          style: const TextStyle(fontSize: 13)),
                      const SizedBox(height: Rs.s1),
                      Text('Valid range: ${selected.rangeLabel}',
                          style: const TextStyle(
                              color: Rs.textSecondary, fontSize: 12)),
                    ]),
              ),
              const SizedBox(height: Rs.s3),
              _RecordForm(
                protocol: selected,
                value: _value,
                notes: _notes,
                fatigued: _fatigued,
                date: _date,
                submitting: _submitting,
                error: _formError,
                onFatigued: (v) => setState(() => _fatigued = v),
                onPickDate: _pickDate,
                onSubmit: _submit,
              ),
              const SizedBox(height: Rs.s3),
              _CompareCard(
                comparison: _comparison,
                emptyMessage: _compareEmpty,
                metric: selected.metric,
              ),
              const SizedBox(height: Rs.s3),
              _HistoryCard(
                protocol: selected,
                results: _results,
                canDelete: widget.service!.canDelete,
                onDelete: _confirmDelete,
              ),
            ],
            if (_error != null && protocols.isNotEmpty) ...[
              const SizedBox(height: Rs.s3),
              Text(_error!,
                  style: const TextStyle(color: Rs.danger, fontSize: 12)),
            ],
            const SizedBox(height: Rs.s6),
          ],
        ),
      ),
    );
  }
}

/// Record form: value, local date, fatigued flag and notes (the contract's
/// `conditions` object). Failed submits keep every field for retry.
class _RecordForm extends StatelessWidget {
  const _RecordForm({
    required this.protocol,
    required this.value,
    required this.notes,
    required this.fatigued,
    required this.date,
    required this.submitting,
    required this.error,
    required this.onFatigued,
    required this.onPickDate,
    required this.onSubmit,
  });

  final AssessmentProtocol protocol;
  final TextEditingController value;
  final TextEditingController notes;
  final bool fatigued;
  final String date;
  final bool submitting;
  final String? error;
  final ValueChanged<bool> onFatigued;
  final VoidCallback onPickDate;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    return RsCard(
      semanticLabel: 'Record a ${protocol.name} result',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Record ${protocol.name}',
            style:
                const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        const SizedBox(height: Rs.s3),
        TextField(
          controller: value,
          keyboardType:
              const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: 'Value (${protocol.metric})',
            hintText: 'e.g. ${protocol.min.toInt()}',
          ),
        ),
        const SizedBox(height: Rs.s2),
        Row(children: [
          Expanded(
            child: Text('Date: $date',
                style: const TextStyle(fontSize: 13)),
          ),
          TextButton.icon(
            onPressed: onPickDate,
            icon: const Icon(Icons.calendar_today_outlined, size: 18),
            label: const Text('Pick date'),
          ),
        ]),
        CheckboxListTile(
          value: fatigued,
          onChanged: (v) => onFatigued(v ?? false),
          title: const Text('Recorded while fatigued',
              style: TextStyle(fontSize: 14)),
          subtitle: const Text('Weakens comparisons — noted honestly',
              style: TextStyle(color: Rs.textSecondary, fontSize: 11)),
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: EdgeInsets.zero,
        ),
        TextField(
          controller: notes,
          maxLength: 500,
          decoration: const InputDecoration(
            labelText: 'Notes (optional)',
            counterText: '',
          ),
        ),
        if (error != null) ...[
          const SizedBox(height: Rs.s2),
          Text(error!,
              style: const TextStyle(color: Rs.danger, fontSize: 12)),
        ],
        const SizedBox(height: Rs.s3),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: submitting ? null : onSubmit,
            icon: const Icon(Icons.save_outlined),
            label: Text(submitting ? 'Recording…' : 'Record result'),
          ),
        ),
      ]),
    );
  }
}

/// Compare card: baseline, latest-vs-previous (delta + direction-aware
/// verdict + caveat verbatim), or the honest "no results yet" state that a
/// compare-404 maps to.
class _CompareCard extends StatelessWidget {
  const _CompareCard({
    required this.comparison,
    required this.emptyMessage,
    required this.metric,
  });

  final AssessmentComparison? comparison;
  final String? emptyMessage;
  final String metric;

  static String _fmt(double v) =>
      v == v.roundToDouble() ? '${v.toInt()}' : v.toStringAsFixed(1);

  static String _delta(double d) =>
      '${d >= 0 ? '+' : ''}${_fmt(d)}';

  @override
  Widget build(BuildContext context) {
    final c = comparison;
    return RsCard(
      semanticLabel: 'Protocol comparison',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Compare',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        const SizedBox(height: Rs.s2),
        if (c == null && emptyMessage != null)
          Text(emptyMessage!,
              style: const TextStyle(color: Rs.textSecondary))
        else if (c == null)
          const Text('Loading comparison…',
              style: TextStyle(color: Rs.textSecondary))
        else if (c.isBaseline)
          Text(
            'Baseline: ${_fmt(c.value ?? 0)} $metric. Record another '
            'result to compare.',
            style: const TextStyle(color: Rs.textSecondary),
          )
        else if (c.isCompared) ...[
          Row(children: [
            Text('Latest ${_fmt(c.latest ?? 0)} $metric',
                style: const TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(width: Rs.s2),
            Text('vs ${_fmt(c.previous ?? 0)} previous',
                style: const TextStyle(
                    color: Rs.textSecondary, fontSize: 12)),
          ]),
          const SizedBox(height: Rs.s1),
          Semantics(
            label:
                'Change ${_delta(c.delta ?? 0)} $metric, ${c.improved == true ? 'improved' : 'not improved'}',
            child: Text(
              '${_delta(c.delta ?? 0)} $metric — '
              '${c.improved == true ? 'Improved' : 'No improvement'}',
              style: TextStyle(
                color: c.improved == true ? Rs.lime : Rs.textSecondary,
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
            ),
          ),
          if (c.caveat != null) ...[
            const SizedBox(height: Rs.s1),
            Text(c.caveat!,
                style: const TextStyle(
                    color: Colors.amber, fontSize: 12)),
          ],
        ] else
          const Text('No comparison available.',
              style: TextStyle(color: Rs.textSecondary)),
      ]),
    );
  }
}

/// Result history for the selected protocol, newest first (the server
/// returns oldest-first; the screen flips for display only). Rows can be
/// deleted when the service carries an [AuthClient].
class _HistoryCard extends StatelessWidget {
  const _HistoryCard({
    required this.protocol,
    required this.results,
    required this.canDelete,
    required this.onDelete,
  });

  final AssessmentProtocol protocol;
  final List<AssessmentResult>? results;
  final bool canDelete;
  final ValueChanged<AssessmentResult> onDelete;

  static String _fmt(double v) =>
      v == v.roundToDouble() ? '${v.toInt()}' : v.toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    final rows = (results ?? const <AssessmentResult>[]).reversed.toList();
    return RsCard(
      semanticLabel: 'Result history for ${protocol.name}',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('History',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        const SizedBox(height: Rs.s2),
        if (results == null)
          const Text('Loading history…',
              style: TextStyle(color: Rs.textSecondary))
        else if (rows.isEmpty)
          const Text('No results yet — record your first above.',
              style: TextStyle(color: Rs.textSecondary))
        else
          for (final r in rows)
            Semantics(
              label:
                  '${_fmt(r.value)} ${r.metric} on ${r.localDate}'
                  '${r.fatigued ? ', recorded while fatigued' : ''}',
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: Rs.s2),
                child: Row(children: [
                  Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${_fmt(r.value)} ${r.metric}'
                            '${r.fatigued ? ' • fatigued' : ''}',
                            style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700),
                          ),
                          Text(r.localDate,
                              style: const TextStyle(
                                  color: Rs.textSecondary,
                                  fontSize: 12)),
                          if (r.notes != null)
                            Text(r.notes!,
                                style: const TextStyle(
                                    color: Rs.textSecondary,
                                    fontSize: 11)),
                        ]),
                  ),
                  if (canDelete)
                    IconButton(
                      tooltip: 'Delete result',
                      icon: const Icon(Icons.delete_outline,
                          color: Rs.textSecondary),
                      onPressed: () => onDelete(r),
                    ),
                ]),
              ),
            ),
      ]),
    );
  }
}
