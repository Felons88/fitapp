/// F15 — equipment recognition.
///
/// "Scan equipment" records a scan (`POST /v1/equipment/scan`) and shows the
/// classifier's answer honestly: in this environment `classifier.adapter` is
/// `sandbox`, the banner says so, and an empty `candidates` list renders
/// 'No detections — pick your equipment below' — never fabricated matches.
/// The published catalog (`GET /v1/equipment`) is grouped by category so the
/// user can pick manually; confirming POSTs `{equipment_id, confirmed}` with
/// `If-Match: "<version>"`, so an already-resolved or changed-elsewhere scan
/// is a visible 409 (the list reloads server truth).
///
/// There is no camera picker wired — the scan sheet collects an
/// `image_ref` string and labels itself accordingly.
///
/// Pushed as a full-screen route from the Progress tab and deep-linkable via
/// `/equipment`.
library;

import 'package:flutter/material.dart';

import '../../core/api/repsense_api.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import 'equipment_service.dart';

class EquipmentScreen extends StatefulWidget {
  const EquipmentScreen({super.key, this.service});

  /// Null only when no [RepSenseApi] was wired; renders "not connected".
  final EquipmentService? service;

  @override
  State<EquipmentScreen> createState() => _EquipmentScreenState();
}

class _EquipmentScreenState extends State<EquipmentScreen> {
  List<EquipmentScan>? _scans;
  List<EquipmentItem>? _catalog;
  String? _error;
  bool _loading = false;
  bool _busy = false;

  /// The scan currently being resolved (fresh from the scan POST, or an
  /// unconfirmed row the user tapped 'Resolve' on).
  EquipmentScan? _activeScan;
  ClassifierStatus? _activeClassifier;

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
        service.fetchScans(),
        service.fetchEquipment(),
      ]);
      if (!mounted) return;
      setState(() {
        _scans = results[0] as List<EquipmentScan>;
        _catalog = results[1] as List<EquipmentItem>;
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

  String _equipmentName(String? id) {
    if (id == null) return '';
    for (final e in _catalog ?? const <EquipmentItem>[]) {
      if (e.id == id) return e.name;
    }
    return 'Unknown equipment';
  }

  Future<void> _openScanSheet() async {
    final service = widget.service;
    if (service == null) return;
    final result = await showModalBottomSheet<ScanResult>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _ScanSheet(service: service),
    );
    if (result == null || !mounted) return;
    setState(() {
      _activeScan = result.scan;
      _activeClassifier = result.classifier;
    });
    await _load();
  }

  /// Tapping 'Resolve' on a still-unconfirmed scan from history.
  void _resolveFromHistory(EquipmentScan scan) {
    setState(() {
      _activeScan = scan;
      // History rows don't echo the classifier status — candidates carry the
      // truth (empty in sandbox), and the banner falls back to the row's own
      // classifier_source label.
      _activeClassifier = null;
    });
  }

  Future<void> _confirm(EquipmentItem item) async {
    final service = widget.service;
    final scan = _activeScan;
    if (service == null || scan == null || _busy) return;
    setState(() => _busy = true);
    try {
      final updated = await service.resolveScan(scan,
          equipmentId: item.id, confirmed: true);
      if (!mounted) return;
      setState(() => _activeScan = null);
      _toast('Marked ${item.name} as confirmed.');
      await _applyResolved(updated);
    } on ApiError catch (e) {
      if (!mounted) return;
      if (e.status == 409 || e.status == 404) {
        _toast('${e.message} Reloading the latest scans.');
        setState(() => _activeScan = null);
        await _load();
      } else {
        _toast(e.message);
      }
    } catch (e) {
      _toast(e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reject() async {
    final service = widget.service;
    final scan = _activeScan;
    if (service == null || scan == null || _busy) return;
    setState(() => _busy = true);
    try {
      final updated = await service.resolveScan(scan, confirmed: false);
      if (!mounted) return;
      setState(() => _activeScan = null);
      _toast('Scan rejected.');
      await _applyResolved(updated);
    } on ApiError catch (e) {
      if (!mounted) return;
      if (e.status == 409 || e.status == 404) {
        _toast('${e.message} Reloading the latest scans.');
        setState(() => _activeScan = null);
        await _load();
      } else {
        _toast(e.message);
      }
    } catch (e) {
      _toast(e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Merge a resolved scan into the visible list without waiting on a full
  /// refetch (the refetch still runs — server truth stays authoritative).
  Future<void> _applyResolved(EquipmentScan updated) async {
    setState(() {
      final scans = _scans;
      if (scans != null) {
        _scans = [
          for (final s in scans) s.id == updated.id ? updated : s,
        ];
      }
    });
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Rs.bg,
        title: const Text('Equipment'),
      ),
      floatingActionButton: widget.service == null
          ? null
          : Semantics(
              label: 'Scan equipment',
              button: true,
              child: FloatingActionButton.extended(
                onPressed: _openScanSheet,
                icon: const Icon(Icons.photo_camera_outlined),
                label: const Text('Scan equipment'),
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
            title: 'Equipment not connected',
            subtitle: 'No API client is configured for this session.',
          ),
        ),
      );
    }
    final scans = _scans;
    if (_loading && scans == null) {
      return const SafeArea(child: RsLoading(label: 'Loading equipment'));
    }
    if (_error != null && scans == null) {
      return SafeArea(child: RsErrorView(message: _error!, onRetry: _load));
    }
    if (scans == null) return const SizedBox.shrink();

    final sandboxBanner = _activeClassifier?.isSandbox == true ||
        (_activeClassifier == null &&
            _activeScan?.classifierSource == 'sandbox');

    return SafeArea(
      child: RefreshIndicator(
        color: Rs.lime,
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(Rs.s4),
          children: [
            if (sandboxBanner) ...[
              const _SandboxBanner(),
              const SizedBox(height: Rs.s3),
            ],
            if (_activeScan != null) ...[
              _ResolveCard(
                scan: _activeScan!,
                catalog: _catalog ?? const [],
                busy: _busy,
                onPick: _confirm,
                onReject: _reject,
                onDismiss: () => setState(() => _activeScan = null),
              ),
              const SizedBox(height: Rs.s3),
            ],
            if (scans.isEmpty && _activeScan == null)
              const Padding(
                padding: EdgeInsets.all(Rs.s6),
                child: Text(
                  'No scans yet — tap Scan equipment to identify the machines in your gym.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Rs.textSecondary),
                ),
              )
            else
              for (final s in scans)
                Padding(
                  padding: const EdgeInsets.only(bottom: Rs.s3),
                  child: _ScanTile(
                    scan: s,
                    confirmedName: _equipmentName(s.confirmedEquipmentId),
                    onResolve:
                        s.isUnconfirmed ? () => _resolveFromHistory(s) : null,
                  ),
                ),
            const SizedBox(height: 80), // clear of the FAB
          ],
        ),
      ),
    );
  }
}

/// Honest disclosure that the wired classifier is the sandbox adapter: it
/// never returns detections, so candidates are empty by design.
class _SandboxBanner extends StatelessWidget {
  const _SandboxBanner();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Classifier is sandbox — no AI detections yet.',
      container: true,
      child: Container(
        padding: const EdgeInsets.all(Rs.s3),
        decoration: BoxDecoration(
          color: Rs.surfaceLow,
          borderRadius: BorderRadius.circular(Rs.rLg),
          border: Border.all(color: Rs.lime),
        ),
        child: const Row(children: [
          Icon(Icons.science_outlined, color: Rs.lime),
          SizedBox(width: Rs.s2),
          Expanded(
            child: Text(
              'Classifier is sandbox — no AI detections yet. '
              'Pick your equipment from the catalog to resolve a scan.',
              style: TextStyle(color: Rs.textSecondary, fontSize: 12),
            ),
          ),
        ]),
      ),
    );
  }
}

/// The scan being resolved: image ref, classifier candidates (or the honest
/// empty state), the catalog grouped by category for manual pick, and a
/// reject action.
class _ResolveCard extends StatelessWidget {
  const _ResolveCard({
    required this.scan,
    required this.catalog,
    required this.busy,
    required this.onPick,
    required this.onReject,
    required this.onDismiss,
  });

  final EquipmentScan scan;
  final List<EquipmentItem> catalog;
  final bool busy;
  final ValueChanged<EquipmentItem> onPick;
  final VoidCallback onReject;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final byCategory = <String, List<EquipmentItem>>{};
    for (final e in catalog) {
      byCategory.putIfAbsent(e.category, () => []).add(e);
    }
    final categories = byCategory.keys.toList()..sort();

    return RsCard(
      semanticLabel: 'Resolve equipment scan',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Expanded(
            child: Text('Resolve scan',
                style:
                    TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          ),
          IconButton(
            icon: const Icon(Icons.close),
            tooltip: 'Resolve later',
            onPressed: busy ? null : onDismiss,
          ),
        ]),
        Text('Reference: ${scan.imageRef}',
            style: const TextStyle(
                color: Rs.textSecondary, fontSize: 11)),
        const SizedBox(height: Rs.s3),
        if (scan.candidates.isEmpty)
          const Text('No detections — pick your equipment below.',
              style: TextStyle(color: Rs.textSecondary, fontSize: 12))
        else
          for (final c in scan.candidates)
            Padding(
              padding: const EdgeInsets.only(bottom: Rs.s1),
              child: Row(children: [
                const Icon(Icons.auto_awesome_outlined,
                    color: Rs.lime, size: 16),
                const SizedBox(width: Rs.s2),
                Expanded(
                  child: Text(
                    '${c.label} — ${(c.confidence * 100).toStringAsFixed(0)}% confident. Confirm below.',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ]),
            ),
        const SizedBox(height: Rs.s3),
        if (categories.isEmpty)
          const Text('Equipment catalog is empty.',
              style: TextStyle(color: Rs.textSecondary, fontSize: 12))
        else
          for (final category in categories) ...[
            Text(category,
                style: const TextStyle(
                    color: Rs.lime,
                    fontSize: 12,
                    fontWeight: FontWeight.w700)),
            const SizedBox(height: Rs.s1),
            Wrap(spacing: Rs.s2, runSpacing: Rs.s2, children: [
              for (final e in byCategory[category]!)
                Semantics(
                  label: 'Confirm equipment ${e.name}',
                  button: true,
                  child: ActionChip(
                    label: Text(e.name),
                    onPressed: busy ? null : () => onPick(e),
                  ),
                ),
            ]),
            const SizedBox(height: Rs.s3),
          ],
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: busy ? null : onReject,
            icon: const Icon(Icons.block, size: 18),
            label: const Text('None of these — reject scan'),
            style: TextButton.styleFrom(
              foregroundColor: Rs.danger,
              minimumSize: const Size(Rs.minTarget, 36),
            ),
          ),
        ),
      ]),
    );
  }
}

/// One scan history row: image ref, status chip, and the confirmed
/// equipment name (looked up from the catalog) once confirmed.
class _ScanTile extends StatelessWidget {
  const _ScanTile({
    required this.scan,
    required this.confirmedName,
    required this.onResolve,
  });

  final EquipmentScan scan;
  final String confirmedName;
  final VoidCallback? onResolve;

  @override
  Widget build(BuildContext context) {
    final (chipColor, chipLabel) = switch (scan.status) {
      ScanStatuses.confirmed => (Rs.lime, 'Confirmed'),
      ScanStatuses.rejected => (Rs.danger, 'Rejected'),
      _ => (Colors.amber, 'Unconfirmed'),
    };
    return RsCard(
      padding: const EdgeInsets.all(Rs.s3),
      semanticLabel:
          'Equipment scan, ${scan.status}${scan.isConfirmed && confirmedName.isNotEmpty ? ', $confirmedName' : ''}',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text(
              scan.imageRef,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          _StatusChip(label: chipLabel, color: chipColor),
        ]),
        const SizedBox(height: Rs.s1),
        Text(
          [
            'Classifier: ${scan.classifierSource}',
            if (scan.candidates.isNotEmpty)
              '${scan.candidates.length} candidate(s)',
          ].join(' • '),
          style: const TextStyle(color: Rs.textSecondary, fontSize: 11),
        ),
        if (scan.isConfirmed && confirmedName.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: Rs.s2),
            child: _StatusChip(
                label: 'Confirmed: $confirmedName', color: Rs.lime),
          ),
        if (scan.isUnconfirmed && onResolve != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: onResolve,
              icon: const Icon(Icons.check_circle_outline, size: 18),
              label: const Text('Resolve'),
              style: TextButton.styleFrom(
                foregroundColor: Rs.lime,
                minimumSize: const Size(Rs.minTarget, 36),
              ),
            ),
          ),
      ]),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.label, required this.color});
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

/// The scan-request sheet. No camera picker is wired in this build — the
/// field collects an `image_ref` string and says exactly that.
class _ScanSheet extends StatefulWidget {
  const _ScanSheet({required this.service});

  final EquipmentService service;

  @override
  State<_ScanSheet> createState() => _ScanSheetState();
}

class _ScanSheetState extends State<_ScanSheet> {
  final _refCtrl = TextEditingController();
  String? _formError;
  bool _busy = false;

  @override
  void dispose() {
    _refCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final ref = _refCtrl.text.trim();
    if (ref.isEmpty) {
      setState(() => _formError = 'Reference a photo before scanning.');
      return;
    }
    if (ref.length > 500) {
      setState(() => _formError = 'Keep the reference under 500 characters.');
      return;
    }
    setState(() {
      _busy = true;
      _formError = null;
    });
    try {
      final result = await widget.service.requestScan(imageRef: ref);
      if (mounted) Navigator.of(context).pop(result);
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _formError = e.fieldErrors['image_ref'] ?? e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.toString())));
    }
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
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text('Scan equipment',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: Rs.s2),
        const Text(
          'Camera picker not connected — reference a photo '
          '(e.g. a file name or note) and the scan runs against it.',
          style: TextStyle(color: Rs.textSecondary, fontSize: 12),
        ),
        const SizedBox(height: Rs.s4),
        Semantics(
          label: 'Photo reference',
          textField: true,
          child: TextField(
            controller: _refCtrl,
            maxLength: 500,
            decoration: InputDecoration(
              labelText: 'Photo reference',
              hintText: 'e.g. gym-cable-machine.jpg',
              counterText: '',
              filled: true,
              fillColor: Rs.surfaceLow,
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(Rs.rLg)),
            ),
            onChanged: (_) {
              if (_formError != null) setState(() => _formError = null);
            },
          ),
        ),
        if (_formError != null)
          Padding(
            padding: const EdgeInsets.only(top: Rs.s1),
            child: Text(_formError!,
                style: const TextStyle(color: Rs.danger, fontSize: 12)),
          ),
        const SizedBox(height: Rs.s3),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _busy ? null : _submit,
            icon: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Rs.onLime))
                : const Icon(Icons.document_scanner_outlined),
            label: Text(_busy ? 'Scanning…' : 'Run scan'),
          ),
        ),
      ]),
    );
  }
}
