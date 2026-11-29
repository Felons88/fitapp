/// F10 — personalized AI coaching memory.
///
/// Everything the coach remembers, grouped by provenance so the source of
/// every fact is visible: 'From you' (user_stated), 'Inferred by AI'
/// (ai_inferred — badged 'provisional' because inferred rows are never
/// certain by contract) and 'System derived' (system_derived — badged
/// 'system'). The consent explainer states plainly what the coach can see.
///
/// Add/edit rides `PUT /v1/me/memory/:key` (upsert): new keys send no
/// `If-Match`, edits send the version last read; a 409 surfaces the server's
/// full `current` row and a reload-latest action adopts it. Delete asks for
/// explicit confirmation and removes retrieval eligibility. A 403 means
/// personalization consent is not granted — the server message is shown
/// as-is, not retried automatically. When no [AuthClient] is wired
/// ([MemoryService.canMutate] is false) delete renders disabled with the
/// reason.
///
/// Pushed as a full-screen route from the Progress tab and deep-linkable via
/// `/memory`.
library;

import 'package:flutter/material.dart';

import '../../core/api/repsense_api.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import 'memory_service.dart';

class MemoryScreen extends StatefulWidget {
  const MemoryScreen({super.key, this.service});

  /// Null only when no [RepSenseApi] was wired; renders "not connected".
  final MemoryService? service;

  @override
  State<MemoryScreen> createState() => _MemoryScreenState();
}

class _MemoryScreenState extends State<MemoryScreen> {
  List<CoachMemory>? _memories;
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
      final memories = await service.fetchMemories();
      if (!mounted) return;
      setState(() {
        _memories = memories;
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

  Future<void> _openEditor({CoachMemory? entry}) async {
    final service = widget.service;
    if (service == null) return;
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _MemoryEditor(service: service, entry: entry),
    );
    if (changed == true) await _load();
  }

  Future<void> _confirmDelete(CoachMemory memory) async {
    final service = widget.service;
    if (service == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete memory?'),
        content: Text(
            'Remove “${memory.key}” from coaching memory? The coach will no longer use it.'),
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
      await service.deleteMemory(memory);
      _toast('Memory deleted.');
      await _load();
    } on ApiError catch (e) {
      _toast(e.status == 404
          ? '${e.message} Reloading the latest memory.'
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
        title: const Text('Coach memory'),
      ),
      floatingActionButton: widget.service == null
          ? null
          : Semantics(
              label: 'Add a memory',
              button: true,
              child: FloatingActionButton.extended(
                onPressed: () => _openEditor(),
                icon: const Icon(Icons.add),
                label: const Text('Add memory'),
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
            title: 'Coach memory not connected',
            subtitle: 'No API client is configured for this session.',
          ),
        ),
      );
    }
    final memories = _memories;
    if (_loading && memories == null) {
      return const SafeArea(
          child: RsLoading(label: 'Loading coach memory'));
    }
    if (_error != null && memories == null) {
      return SafeArea(child: RsErrorView(message: _error!, onRetry: _load));
    }
    if (memories == null) return const SizedBox.shrink();

    final userStated = memories
        .where((m) => m.provenance == MemoryProvenance.userStated)
        .toList();
    final aiInferred = memories
        .where((m) => m.provenance == MemoryProvenance.aiInferred)
        .toList();
    final systemDerived = memories
        .where((m) => m.provenance == MemoryProvenance.systemDerived)
        .toList();

    return SafeArea(
      child: RefreshIndicator(
        color: Rs.lime,
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(Rs.s4),
          children: [
            const _ConsentExplainer(),
            const SizedBox(height: Rs.s4),
            if (memories.isEmpty)
              const Padding(
                padding: EdgeInsets.all(Rs.s6),
                child: Text(
                  'Nothing remembered yet — tap Add memory to tell your coach what matters.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Rs.textSecondary),
                ),
              )
            else ...[
              _Group(
                title: 'From you',
                entries: userStated,
                canMutate: service.canMutate,
                onEdit: (m) => _openEditor(entry: m),
                onDelete: _confirmDelete,
              ),
              _Group(
                title: 'Inferred by AI',
                entries: aiInferred,
                canMutate: service.canMutate,
                onEdit: (m) => _openEditor(entry: m),
                onDelete: _confirmDelete,
              ),
              _Group(
                title: 'System derived',
                entries: systemDerived,
                canMutate: service.canMutate,
                onEdit: (m) => _openEditor(entry: m),
                onDelete: _confirmDelete,
              ),
            ],
            const SizedBox(height: 80), // clear of the FAB
          ],
        ),
      ),
    );
  }
}

/// States the consent boundary in plain language — no hidden sharing.
class _ConsentExplainer extends StatelessWidget {
  const _ConsentExplainer();

  @override
  Widget build(BuildContext context) {
    return const RsCard(
      semanticLabel:
          'Coach only sees what you consent to share',
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.privacy_tip_outlined, color: Rs.lime, size: 22),
        SizedBox(width: Rs.s2),
        Expanded(
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Coach only sees what you consent to share',
                    style: TextStyle(fontWeight: FontWeight.w700)),
                SizedBox(height: Rs.s1),
                Text(
                    'Each memory names its consent basis. Provisional entries were inferred by the AI — confirm or delete them. Deleting a memory removes it from coaching context.',
                    style:
                        TextStyle(color: Rs.textSecondary, fontSize: 12)),
              ]),
        ),
      ]),
    );
  }
}

class _Group extends StatelessWidget {
  const _Group({
    required this.title,
    required this.entries,
    required this.canMutate,
    required this.onEdit,
    required this.onDelete,
  });

  final String title;
  final List<CoachMemory> entries;
  final bool canMutate;
  final void Function(CoachMemory) onEdit;
  final void Function(CoachMemory) onDelete;

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: Rs.s2),
          child: Text(title,
              style: const TextStyle(
                  fontSize: 16, fontWeight: FontWeight.w700)),
        ),
        for (final m in entries)
          _MemoryTile(
            memory: m,
            canMutate: canMutate,
            onEdit: () => onEdit(m),
            onDelete: () => onDelete(m),
          ),
        const SizedBox(height: Rs.s3),
      ],
    );
  }
}

class _MemoryTile extends StatelessWidget {
  const _MemoryTile({
    required this.memory,
    required this.canMutate,
    required this.onEdit,
    required this.onDelete,
  });

  final CoachMemory memory;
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
            'Memory ${memory.key}, ${memory.valueText}, ${memory.provenance.replaceAll('_', ' ')}',
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text(memory.key,
                  style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontFamily: 'monospace')),
            ),
            if (memory.provisional)
              const _Badge(label: 'provisional', color: Colors.amber)
            else if (memory.provenance ==
                MemoryProvenance.systemDerived)
              const _Badge(label: 'system', color: Rs.textSecondary),
          ]),
          const SizedBox(height: Rs.s2),
          Text(memory.valueText,
              style: const TextStyle(color: Rs.text, fontSize: 13)),
          const SizedBox(height: Rs.s2),
          Text(
            'consent: ${memory.consentBasis} • confidence ${(memory.confidence * 100).round()}%',
            style:
                const TextStyle(color: Rs.textSecondary, fontSize: 11),
          ),
          const SizedBox(height: Rs.s1),
          Row(children: [
            Tooltip(
              message: 'Edit this memory (saved as something you stated)',
              child: TextButton.icon(
                onPressed: onEdit,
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
                  ? 'Delete this memory'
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

class _Badge extends StatelessWidget {
  const _Badge({required this.label, required this.color});
  final String label;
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
      child: Text(label,
          style: TextStyle(
              color: color, fontSize: 11, fontWeight: FontWeight.w700)),
    );
  }
}

/// Add / edit sheet. New keys validate against the `MemoryKey` slug contract
/// and PUT without `If-Match`; edits lock the key and send `If-Match` with
/// the version last read. A 409 surfaces the server's `current` row — the
/// reload-latest action adopts its value + version. A 403 (personalization
/// consent not granted) shows the server message as a field error, never
/// retried automatically.
class _MemoryEditor extends StatefulWidget {
  const _MemoryEditor({required this.service, this.entry});

  final MemoryService service;

  /// Non-null = edit (If-Match required); null = add (upsert).
  final CoachMemory? entry;

  @override
  State<_MemoryEditor> createState() => _MemoryEditorState();
}

class _MemoryEditorState extends State<_MemoryEditor> {
  late final TextEditingController _keyCtrl;
  late final TextEditingController _valueCtrl;
  late String _consentBasis;
  late CoachMemory _entry; // current server version while editing
  String? _keyError;
  String? _valueError;
  bool _busy = false;
  CoachMemory? _conflict; // server's current row from a 409

  bool get _isEdit => widget.entry != null;

  @override
  void initState() {
    super.initState();
    _entry = widget.entry ??
        const CoachMemory(
            key: '',
            value: null,
            provenance: MemoryProvenance.userStated,
            confidence: 1,
            provisional: false,
            consentBasis: MemoryPurposes.personalization,
            version: 0);
    _keyCtrl = TextEditingController(text: widget.entry?.key ?? '');
    _valueCtrl =
        TextEditingController(text: widget.entry?.valueText ?? '');
    _consentBasis =
        widget.entry?.consentBasis ?? MemoryPurposes.personalization;
  }

  @override
  void dispose() {
    _keyCtrl.dispose();
    _valueCtrl.dispose();
    super.dispose();
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _save() async {
    final key = _keyCtrl.text.trim();
    final value = _valueCtrl.text.trim();
    if (!_isEdit) {
      if (key.isEmpty) {
        setState(() => _keyError = 'Key is required.');
        return;
      }
      if (!isValidMemoryKey(key)) {
        setState(() => _keyError =
            'Use a lowercase slug: letters, digits and underscores (e.g. training_goal).');
        return;
      }
    }
    if (value.isEmpty) {
      setState(() => _valueError = 'Value is required.');
      return;
    }
    setState(() {
      _busy = true;
      _keyError = null;
      _valueError = null;
    });
    try {
      await widget.service.upsert(
        key: _isEdit ? _entry.key : key,
        value: value,
        consentBasis: _consentBasis,
        expectedVersion: _isEdit ? _entry.version : null,
      );
      _toast(_isEdit ? 'Memory updated.' : 'Memory added.');
      if (mounted) Navigator.of(context).pop(true);
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      if (e.status == 409 && e.conflictCurrent != null) {
        setState(
            () => _conflict = CoachMemory.fromJson(e.conflictCurrent!));
      } else if (e.status == 403) {
        // Personalization consent is required — surface the server message,
        // no automatic retry.
        setState(() => _valueError = e.message);
      } else if (e.fieldErrors.isNotEmpty) {
        setState(() {
          _keyError = e.fieldErrors['key'];
          _valueError = e.fieldErrors['value'] ??
              e.fieldErrors['consent_basis'];
        });
      } else {
        _toast(e.message);
        if (e.status == 404) Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _toast(e.toString());
    }
  }

  /// Adopt the server's `current` row (value + newer version) so the next
  /// save's `If-Match` matches.
  void _reloadLatest() {
    final cur = _conflict;
    if (cur == null) return;
    setState(() {
      _entry = cur;
      _valueCtrl.text = cur.valueText;
      _consentBasis = cur.consentBasis;
      _conflict = null;
    });
    _toast('Loaded the latest version.');
  }

  @override
  Widget build(BuildContext context) {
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
            Text(_isEdit ? 'Edit memory' : 'Add a memory',
                style: const TextStyle(
                    fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: Rs.s4),
            if (_conflict != null) ...[
              _ConflictBanner(onReload: _reloadLatest),
              const SizedBox(height: Rs.s3),
            ],
            Semantics(
              label: 'Memory key',
              textField: true,
              child: TextField(
                controller: _keyCtrl,
                enabled: !_isEdit && !_busy,
                autocorrect: false,
                decoration: InputDecoration(
                  labelText: 'Key',
                  hintText: 'e.g. training_goal',
                  errorText: _keyError,
                  filled: true,
                  fillColor: Rs.surfaceLow,
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(Rs.rLg)),
                ),
                onChanged: (_) {
                  if (_keyError != null) {
                    setState(() => _keyError = null);
                  }
                },
              ),
            ),
            const SizedBox(height: Rs.s3),
            Semantics(
              label: 'Memory value',
              textField: true,
              child: TextField(
                controller: _valueCtrl,
                maxLines: 3,
                minLines: 1,
                decoration: InputDecoration(
                  labelText: 'Value',
                  hintText: 'e.g. Run a 10k in under 50 minutes',
                  errorText: _valueError,
                  filled: true,
                  fillColor: Rs.surfaceLow,
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(Rs.rLg)),
                ),
                onChanged: (_) {
                  if (_valueError != null) {
                    setState(() => _valueError = null);
                  }
                },
              ),
            ),
            const SizedBox(height: Rs.s3),
            DropdownButtonFormField<String>(
              initialValue: _consentBasis,
              decoration: InputDecoration(
                labelText: 'Consent basis',
                helperText:
                    'Which coach features may use this memory',
                filled: true,
                fillColor: Rs.surfaceLow,
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(Rs.rLg)),
              ),
              items: [
                for (final p in MemoryPurposes.all)
                  DropdownMenuItem(value: p, child: Text(p)),
              ],
              onChanged:
                  _busy ? null : (v) => setState(() => _consentBasis = v!),
            ),
            if (_isEdit && _entry.provisional)
              const Padding(
                padding: EdgeInsets.only(top: Rs.s2),
                child: Text(
                    'Saving confirms this as something you stated.',
                    style: TextStyle(
                        color: Rs.textSecondary, fontSize: 11)),
              ),
            const SizedBox(height: Rs.s3),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _busy ? null : _save,
                icon: _busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Rs.onLime))
                    : const Icon(Icons.save_outlined),
                label: Text(_isEdit ? 'Save changes' : 'Add memory'),
              ),
            ),
            const SizedBox(height: Rs.s2),
          ],
        ),
      ),
    );
  }
}

/// 409 surface: the conflict payload is the server's full `current` memory
/// row — 'Reload latest' adopts its value and newer version.
class _ConflictBanner extends StatelessWidget {
  const _ConflictBanner({required this.onReload});
  final VoidCallback onReload;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Memory changed elsewhere',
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
              'This memory was updated elsewhere since you opened it. Reload the latest version to keep editing.',
              style: TextStyle(color: Rs.textSecondary, fontSize: 12)),
          const SizedBox(height: Rs.s2),
          SizedBox(
            width: double.infinity,
            height: Rs.minTarget,
            child: FilledButton.icon(
              onPressed: onReload,
              icon: const Icon(Icons.refresh),
              label: const Text('Reload latest'),
            ),
          ),
        ]),
      ),
    );
  }
}
