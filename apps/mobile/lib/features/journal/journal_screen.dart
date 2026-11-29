/// F45 — private AI fitness journal.
///
/// Entries list newest first (server ordering) with the entry date, a
/// written/dictated kind chip and a body preview. `ai_summary` is always null
/// in this environment — every entry honestly shows 'AI summary unavailable'
/// instead of a fabricated reflection.
///
/// The composer (new entry) collects a date, a written/dictated kind and the
/// body, then POSTs a client uuid. Editing sends `PATCH` with `If-Match`; a
/// 409 surfaces a 'Changed elsewhere' banner with a reload-latest action that
/// refetches the entry (the conflict payload carries only the version) and
/// adopts server truth. Deleting asks for explicit confirmation. When no
/// [AuthClient] is wired ([JournalService.canMutate] is false) edit/delete
/// render disabled with the reason.
///
/// Pushed as a full-screen route from the Progress tab and deep-linkable via
/// `/journal`.
library;

import 'package:flutter/material.dart';

import '../../core/api/repsense_api.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import 'journal_service.dart';

const _months = [
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
];

String _dateKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

String _fmtDate(String localDate) {
  final d = DateTime.tryParse(localDate);
  if (d == null) return localDate;
  return '${_months[d.month - 1]} ${d.day}, ${d.year}';
}

class JournalScreen extends StatefulWidget {
  const JournalScreen({super.key, this.service});

  /// Null only when no [RepSenseApi] was wired; renders "not connected".
  final JournalService? service;

  @override
  State<JournalScreen> createState() => _JournalScreenState();
}

class _JournalScreenState extends State<JournalScreen> {
  List<JournalEntry>? _entries;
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
      final entries = await service.listEntries();
      if (!mounted) return;
      setState(() {
        _entries = entries;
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

  Future<void> _openComposer() async {
    final service = widget.service;
    if (service == null) return;
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _EntryComposer(service: service),
    );
    if (changed == true) await _load();
  }

  Future<void> _openEdit(JournalEntry entry) async {
    final service = widget.service;
    if (service == null) return;
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _EntryComposer(service: service, entry: entry),
    );
    // A 409/404 inside the sheet also pops true — the list's snapshot is no
    // longer authoritative either way.
    if (changed == true) await _load();
  }

  Future<void> _confirmDelete(JournalEntry entry) async {
    final service = widget.service;
    if (service == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete journal entry?'),
        content: Text(
            'Remove your entry from ${_fmtDate(entry.localDate)}? This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await service.deleteEntry(entry);
      _toast('Journal entry deleted.');
      await _load();
    } on ApiError catch (e) {
      _toast(e.status == 409 || e.status == 404
          ? '${e.message} Reloading the latest entries.'
          : e.message);
      await _load();
    } catch (e) {
      _toast(e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Rs.bg,
        title: const Text('Journal'),
      ),
      floatingActionButton: widget.service == null
          ? null
          : Semantics(
              label: 'New journal entry',
              button: true,
              child: FloatingActionButton.extended(
                onPressed: _openComposer,
                icon: const Icon(Icons.edit_note),
                label: const Text('New entry'),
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
            title: 'Journal not connected',
            subtitle: 'No API client is configured for this session.',
          ),
        ),
      );
    }
    final entries = _entries;
    if (_loading && entries == null) {
      return const SafeArea(child: RsLoading(label: 'Loading journal'));
    }
    if (_error != null && entries == null) {
      return SafeArea(child: RsErrorView(message: _error!, onRetry: _load));
    }
    if (entries == null) return const SizedBox.shrink();

    return SafeArea(
      child: RefreshIndicator(
        color: Rs.lime,
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(Rs.s4),
          children: [
            if (entries.isEmpty)
              const Padding(
                padding: EdgeInsets.all(Rs.s6),
                child: Text(
                  'No entries yet — tap New entry to write or dictate your first reflection.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Rs.textSecondary),
                ),
              )
            else
              for (final e in entries)
                _EntryTile(
                  entry: e,
                  canMutate: service.canMutate,
                  onEdit: () => _openEdit(e),
                  onDelete: () => _confirmDelete(e),
                ),
            const SizedBox(height: 80), // clear of the FAB
          ],
        ),
      ),
    );
  }
}

class _EntryTile extends StatelessWidget {
  const _EntryTile({
    required this.entry,
    required this.canMutate,
    required this.onEdit,
    required this.onDelete,
  });

  final JournalEntry entry;
  final bool canMutate;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: Rs.s3),
      child: RsCard(
        padding: const EdgeInsets.all(Rs.s3),
        semanticLabel:
            'Journal entry from ${_fmtDate(entry.localDate)}, ${entry.entryKind}',
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text(_fmtDate(entry.localDate),
                  style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
            _KindChip(kind: entry.entryKind),
          ]),
          const SizedBox(height: Rs.s2),
          Text(
            entry.body,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Rs.text, fontSize: 13),
          ),
          const SizedBox(height: Rs.s2),
          // ai_summary is null until a consented summarizer exists — say so
          // instead of showing a fabricated reflection.
          Text(
            entry.aiSummary ?? 'AI summary unavailable',
            style: TextStyle(
              color: Rs.textSecondary,
              fontSize: 11,
              fontStyle:
                  entry.aiSummary == null ? FontStyle.italic : FontStyle.normal,
            ),
          ),
          const SizedBox(height: Rs.s1),
          Row(children: [
            Tooltip(
              message: canMutate
                  ? 'Edit this entry'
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
            Tooltip(
              message: canMutate
                  ? 'Delete this entry'
                  : 'Delete requires a signed-in connection',
              child: TextButton.icon(
                onPressed: canMutate ? onDelete : null,
                icon: const Icon(Icons.delete_outline, size: 18),
                label: const Text('Delete'),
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

class _KindChip extends StatelessWidget {
  const _KindChip({required this.kind});
  final String kind;

  @override
  Widget build(BuildContext context) {
    final isDictated = kind == JournalEntryKinds.dictated;
    final color = isDictated ? Colors.amber : Rs.textSecondary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Rs.s2, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(Rs.rSm),
        border: Border.all(color: color),
      ),
      child: Text(kind,
          style: TextStyle(
              color: color, fontSize: 11, fontWeight: FontWeight.w700)),
    );
  }
}

/// New-entry / edit composer. New entries collect date + kind + body and
/// POST a uuid; edits PATCH only the body with `If-Match` (date and kind are
/// immutable server-side). A 409 shows a conflict banner with 'Reload
/// latest' — the server's conflict payload carries just the version, so
/// reload refetches the entry and adopts its body.
class _EntryComposer extends StatefulWidget {
  const _EntryComposer({required this.service, this.entry});

  final JournalService service;

  /// Non-null = edit mode (PATCH); null = create mode (POST).
  final JournalEntry? entry;

  @override
  State<_EntryComposer> createState() => _EntryComposerState();
}

class _EntryComposerState extends State<_EntryComposer> {
  late final TextEditingController _bodyCtrl;
  late DateTime _date;
  late String _kind;
  late JournalEntry _entry; // current server version while editing
  String? _formError;
  bool _busy = false;
  bool _conflict = false;

  bool get _isEdit => widget.entry != null;

  @override
  void initState() {
    super.initState();
    _entry = widget.entry ??
        const JournalEntry(
            id: '', localDate: '', body: '', entryKind: '', version: 0);
    _bodyCtrl = TextEditingController(text: widget.entry?.body ?? '');
    _date = widget.entry?.date ?? DateTime.now();
    _kind = widget.entry?.entryKind ?? JournalEntryKinds.written;
  }

  @override
  void dispose() {
    _bodyCtrl.dispose();
    super.dispose();
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: 'Entry date',
    );
    if (picked != null && mounted) setState(() => _date = picked);
  }

  Future<void> _save() async {
    final body = _bodyCtrl.text.trim();
    if (body.isEmpty) {
      setState(() => _formError = 'Write something before saving.');
      return;
    }
    if (body.length > 10000) {
      setState(() => _formError = 'Keep the entry under 10,000 characters.');
      return;
    }
    setState(() {
      _busy = true;
      _formError = null;
    });
    try {
      if (_isEdit) {
        await widget.service.patchEntry(_entry, body: body);
        _toast('Entry updated.');
      } else {
        await widget.service.createEntry(
          localDate: _dateKey(_date),
          body: body,
          entryKind: _kind,
        );
        _toast('Entry saved.');
      }
      if (mounted) Navigator.of(context).pop(true);
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      if (e.status == 409) {
        // The entry changed since we read it — offer reload-latest rather
        // than silently clobbering the newer version.
        setState(() => _conflict = true);
      } else if (e.status == 404) {
        _toast('${e.message} Reloading the latest entries.');
        Navigator.of(context).pop(true);
      } else {
        setState(() =>
            _formError = e.fieldErrors['body'] ?? e.message);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _toast(e.toString());
    }
  }

  /// 409 reload-latest: refetch the entry (conflict carries only a version)
  /// and adopt its body + version so the next save sends a matching
  /// `If-Match`.
  Future<void> _reloadLatest() async {
    setState(() => _busy = true);
    try {
      final latest = await widget.service.fetchEntry(_entry.id);
      if (!mounted) return;
      setState(() {
        _entry = latest;
        _bodyCtrl.text = latest.body;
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
    return Padding(
      padding: EdgeInsets.only(
        left: Rs.s4,
        right: Rs.s4,
        top: Rs.s4,
        bottom: MediaQuery.of(context).viewInsets.bottom + Rs.s4,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_isEdit ? 'Edit entry' : 'New journal entry',
                style: const TextStyle(
                    fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: Rs.s4),
            if (_conflict) ...[
              _ConflictBanner(onReload: _reloadLatest, busy: _busy),
              const SizedBox(height: Rs.s3),
            ],
            if (_isEdit)
              Text('Entry date: ${_fmtDate(_entry.localDate)}',
                  style: const TextStyle(
                      color: Rs.textSecondary, fontSize: 12))
            else
              Semantics(
                label: 'Entry date, ${_fmtDate(_dateKey(_date))}',
                button: true,
                child: InkWell(
                  borderRadius: BorderRadius.circular(Rs.rLg),
                  onTap: _busy ? null : _pickDate,
                  child: Container(
                    height: Rs.minTarget,
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.symmetric(horizontal: Rs.s3),
                    decoration: BoxDecoration(
                      color: Rs.surfaceLow,
                      borderRadius: BorderRadius.circular(Rs.rLg),
                      border: Border.all(color: Rs.outline),
                    ),
                    child: Row(children: [
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Date',
                                style: TextStyle(
                                    color: Rs.textSecondary, fontSize: 11)),
                            Text(_fmtDate(_dateKey(_date)),
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700)),
                          ],
                        ),
                      ),
                      const Icon(Icons.event_outlined,
                          color: Rs.textSecondary, size: 18),
                    ]),
                  ),
                ),
              ),
            const SizedBox(height: Rs.s3),
            if (!_isEdit) ...[
              const Text('How was it captured?',
                  style: TextStyle(color: Rs.textSecondary, fontSize: 11)),
              const SizedBox(height: Rs.s1),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(
                      value: JournalEntryKinds.written,
                      label: Text('Written'),
                      icon: Icon(Icons.edit_outlined)),
                  ButtonSegment(
                      value: JournalEntryKinds.dictated,
                      label: Text('Dictated'),
                      icon: Icon(Icons.mic_outlined)),
                ],
                selected: {_kind},
                onSelectionChanged: _busy
                    ? null
                    : (s) => setState(() => _kind = s.first),
              ),
              const SizedBox(height: Rs.s3),
            ],
            Semantics(
              label: 'Journal entry text',
              textField: true,
              child: TextField(
                controller: _bodyCtrl,
                maxLines: 6,
                minLines: 4,
                maxLength: 10000,
                decoration: InputDecoration(
                  labelText: 'Entry',
                  hintText: 'How did training go? How are you feeling?',
                  counterText: '',
                  filled: true,
                  fillColor: Rs.surfaceLow,
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(Rs.rLg)),
                ),
                onChanged: (_) {
                  if (_formError != null) {
                    setState(() => _formError = null);
                  }
                },
              ),
            ),
            if (_formError != null)
              Padding(
                padding: const EdgeInsets.only(top: Rs.s1),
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
                label: Text(_isEdit ? 'Save changes' : 'Save entry'),
              ),
            ),
            const SizedBox(height: Rs.s2),
          ],
        ),
      ),
    );
  }
}

/// 409 surface for the edit composer: refetches the entry and adopts server
/// truth (body + version) so the next save's `If-Match` matches.
class _ConflictBanner extends StatelessWidget {
  const _ConflictBanner({required this.onReload, required this.busy});
  final VoidCallback onReload;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Entry changed elsewhere',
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
              'This entry was updated on another device since you opened it. Reload the latest version to keep editing.',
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
