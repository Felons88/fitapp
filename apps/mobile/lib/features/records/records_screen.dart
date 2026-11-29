/// F22 — personal record tracker.
///
/// Renders the `records` array of `GET /v1/progress` as a table: exercise,
/// best set weight, estimated 1RM and the date achieved. The wire carries
/// `exercise_id` only — names resolve through the optional
/// [CatalogService] with a shortened-id fallback, matching the Progress
/// tab's behavior. An empty array renders the honest 'no records yet'
/// state; the screen never computes or invents a record.
///
/// Pushed from the Progress tab and deep-linkable via `/records`.
library;

import 'package:flutter/material.dart';

import '../../core/api/repsense_api.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import '../history/history_screen.dart' show fmtDateTime;
import '../library/catalog_service.dart';
import '../progress/progress_service.dart' show PersonalRecord;
import 'records_service.dart';

class RecordsScreen extends StatefulWidget {
  const RecordsScreen({super.key, this.service, this.catalog});

  /// Null only when no [RepSenseApi] was wired; renders "not connected".
  final RecordsService? service;

  /// Resolves exercise names; null or a failed fetch falls back to ids.
  final CatalogService? catalog;

  @override
  State<RecordsScreen> createState() => _RecordsScreenState();
}

class _RecordsScreenState extends State<RecordsScreen> {
  List<PersonalRecord>? _records;
  Map<String, String> _names = const {};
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
      final records = await service.fetchRecords();
      var names = _names;
      final catalog = widget.catalog;
      if (catalog != null && names.isEmpty) {
        try {
          names = {
            for (final e in await catalog.fetchExercises()) e.id: e.name
          };
        } catch (_) {
          // Names are cosmetic for records — fall back to ids.
        }
      }
      if (!mounted) return;
      setState(() {
        _records = records;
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

  String _name(PersonalRecord r) =>
      _names[r.exerciseId] ??
      'Exercise ${r.exerciseId.length > 8 ? r.exerciseId.substring(0, 8) : r.exerciseId}';

  static String _fmt(double v) =>
      v == v.roundToDouble() ? '${v.toInt()}' : v.toStringAsFixed(1);

  static String _date(DateTime? dt) =>
      dt == null ? '' : fmtDateTime(dt).split(',').take(2).join(',');

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
          backgroundColor: Rs.bg, title: const Text('Personal records')),
      body: _body(),
    );
  }

  Widget _body() {
    if (widget.service == null) {
      return const SafeArea(
        child: Center(
          child: RsUnavailable(
            icon: Icons.cloud_off_outlined,
            title: 'Records not connected',
            subtitle: 'No API client is configured for this session.',
          ),
        ),
      );
    }
    final records = _records;
    if (_loading && records == null) {
      return const SafeArea(child: RsLoading(label: 'Loading records'));
    }
    if (_error != null && records == null) {
      return SafeArea(child: RsErrorView(message: _error!, onRetry: _load));
    }
    if (records == null) return const SizedBox.shrink();

    return SafeArea(
      child: RefreshIndicator(
        color: Rs.lime,
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(Rs.s4),
          children: [
            const Text(
              'Best confirmed set per exercise — detected and recomputed '
              'on the server.',
              style: TextStyle(color: Rs.textSecondary, fontSize: 12),
            ),
            const SizedBox(height: Rs.s3),
            if (records.isEmpty)
              const RsCard(
                semanticLabel: 'No personal records',
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.emoji_events_outlined,
                      color: Rs.lime, size: 30),
                  SizedBox(height: Rs.s2),
                  Text('No records yet',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  SizedBox(height: Rs.s1),
                  Text(
                    'Your best sets appear here after a completed workout.',
                    textAlign: TextAlign.center,
                    style:
                        TextStyle(color: Rs.textSecondary, fontSize: 12),
                  ),
                ]),
              )
            else
              RsCard(
                semanticLabel:
                    'Personal records table, ${records.length} exercises',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const _HeaderRow(),
                    const Divider(color: Rs.outline, height: Rs.s4),
                    for (final r in records)
                      _RecordRow(
                        record: r,
                        name: _name(r),
                        fmt: _fmt,
                        date: _date(r.achievedAt),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: Rs.s6),
          ],
        ),
      ),
    );
  }
}

class _HeaderRow extends StatelessWidget {
  const _HeaderRow();

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(color: Rs.textSecondary, fontSize: 11);
    return const Row(children: [
      Expanded(flex: 4, child: Text('Exercise', style: style)),
      Expanded(
          flex: 2,
          child: Text('Best', style: style, textAlign: TextAlign.end)),
      Expanded(
          flex: 2,
          child:
              Text('e1RM', style: style, textAlign: TextAlign.end)),
      Expanded(
          flex: 3,
          child:
              Text('Date', style: style, textAlign: TextAlign.end)),
    ]);
  }
}

class _RecordRow extends StatelessWidget {
  const _RecordRow({
    required this.record,
    required this.name,
    required this.fmt,
    required this.date,
  });

  final PersonalRecord record;
  final String name;
  final String Function(double) fmt;
  final String date;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label:
          '$name, best ${fmt(record.bestWeightKg)} kilograms'
          '${record.bestE1rmKg != null ? ', estimated one rep max ${fmt(record.bestE1rmKg!)} kilograms' : ''}'
          '${date.isNotEmpty ? ', achieved $date' : ''}',
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Rs.s2),
        child: Row(children: [
          Expanded(
            flex: 4,
            child: Text(name,
                style: const TextStyle(
                    fontSize: 13, fontWeight: FontWeight.w700)),
          ),
          Expanded(
            flex: 2,
            child: Text('${fmt(record.bestWeightKg)} kg',
                textAlign: TextAlign.end,
                style: const TextStyle(fontSize: 13)),
          ),
          Expanded(
            flex: 2,
            child: Text(
              record.bestE1rmKg == null
                  ? '—'
                  : '${fmt(record.bestE1rmKg!)} kg',
              textAlign: TextAlign.end,
              style: const TextStyle(color: Rs.lime, fontSize: 13),
            ),
          ),
          Expanded(
            flex: 3,
            child: Text(date,
                textAlign: TextAlign.end,
                style: const TextStyle(
                    color: Rs.textSecondary, fontSize: 11)),
          ),
        ]),
      ),
    );
  }
}
