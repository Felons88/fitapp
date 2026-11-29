/// F25 — private progress photo timeline.
///
/// A grid of photo *metadata* cards ordered by `taken_on` (server ordering).
/// The storage adapter is a labeled sandbox in this environment, so cards are
/// honest about what exists: date, dimensions, caption, status — never a fake
/// thumbnail. "Add photo" records an upload *intent* (`pending_upload`); the
/// server answers `upload_url: null` and the screen says so instead of
/// pretending bytes were stored.
///
/// Pushed as a full-screen route from the Progress tab and deep-linkable via
/// `/photos`; compare lives on `/photos/compare` ([PhotoCompareScreen]).
library;

import 'package:flutter/material.dart';

import '../../core/api/repsense_api.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import 'compare_screen.dart';
import 'photos_service.dart';

class PhotosScreen extends StatefulWidget {
  const PhotosScreen({super.key, this.service});

  /// Null only when no [RepSenseApi] was wired; renders "not connected".
  final PhotosService? service;

  @override
  State<PhotosScreen> createState() => _PhotosScreenState();
}

class _PhotosScreenState extends State<PhotosScreen> {
  List<ProgressPhoto>? _photos;
  String? _error;
  bool _loading = false;

  /// Set once an upload intent answers without an upload URL — kept alongside
  /// the list-derived sandbox banner so the confirmation survives a refresh
  /// that races the write.
  bool _intentSandboxed = false;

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
      final photos = await service.fetchPhotos();
      if (!mounted) return;
      setState(() {
        _photos = photos;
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

  bool get _sandboxVisible =>
      _intentSandboxed ||
      (_photos?.any((p) => p.isSandbox || p.isPendingUpload) ?? false);

  void _openCompare() {
    final service = widget.service;
    final photos = _photos;
    if (service == null || photos == null || photos.length < 2) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) =>
            PhotoCompareScreen(service: service, photos: photos)));
  }

  Future<void> _addPhoto() async {
    final service = widget.service;
    if (service == null) return;
    final entry = await showModalBottomSheet<_PhotoEntry>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _AddPhotoSheet(),
    );
    if (entry == null || !mounted) return;
    try {
      final result = await service.uploadIntent(
        takenOn: entry.takenOn,
        width: entry.width,
        height: entry.height,
        caption: entry.caption,
      );
      if (!mounted) return;
      if (result.canUploadBytes) {
        // A live adapter would get a signed PUT URL here; byte upload is not
        // wired yet, so say exactly what happened.
        _toast('Photo record saved — image upload is not wired in this build.');
      } else {
        setState(() => _intentSandboxed = true);
        _toast('Photo record saved — upload is in sandbox, no image stored.');
      }
      await _load();
    } on ApiError catch (e) {
      _toast(e.message);
    } catch (e) {
      _toast(e.toString());
    }
  }

  Future<void> _confirmDelete(ProgressPhoto photo) async {
    final service = widget.service;
    if (service == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete photo?'),
        content: Text(
            'Remove the photo taken on ${photo.takenOn}? This cannot be undone.'),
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
      await service.deletePhoto(photo);
      _toast('Photo deleted.');
      await _load();
    } on ApiError catch (e) {
      if (!mounted) return;
      if (e.status == 409 || e.status == 404) {
        // Changed elsewhere or already gone — reload server truth.
        _toast('${e.message} Reloading the list.');
        await _load();
      } else {
        _toast(e.message);
      }
    } catch (e) {
      _toast(e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = widget.service;
    final photos = _photos;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Rs.bg,
        title: const Text('Progress photos'),
        actions: [
          IconButton(
            icon: const Icon(Icons.compare_arrows),
            tooltip: 'Compare two photos',
            onPressed:
                service != null && (photos?.length ?? 0) >= 2
                    ? _openCompare
                    : null,
          ),
        ],
      ),
      body: _body(service, photos),
      floatingActionButton: service == null
          ? null
          : FloatingActionButton.extended(
              onPressed: _addPhoto,
              icon: const Icon(Icons.add_a_photo_outlined),
              label: const Text('Add photo'),
            ),
    );
  }

  Widget _body(PhotosService? service, List<ProgressPhoto>? photos) {
    if (service == null) {
      return const SafeArea(
        child: Center(
          child: RsUnavailable(
            icon: Icons.cloud_off_outlined,
            title: 'Photos not connected',
            subtitle: 'No API client is configured for this session.',
          ),
        ),
      );
    }
    if (_loading && photos == null) {
      return const SafeArea(child: RsLoading(label: 'Loading photos'));
    }
    if (_error != null && photos == null) {
      return SafeArea(child: RsErrorView(message: _error!, onRetry: _load));
    }
    if (photos == null) return const SizedBox.shrink();

    return SafeArea(
      child: RefreshIndicator(
        color: Rs.lime,
        onRefresh: _load,
        child: Column(children: [
          if (_sandboxVisible)
            const Padding(
              padding: EdgeInsets.fromLTRB(Rs.s4, Rs.s4, Rs.s4, 0),
              child: _SandboxBanner(),
            ),
          Expanded(
            child: photos.isEmpty
                ? ListView(
                    // Always scrollable so pull-to-refresh works on empty.
                    padding: const EdgeInsets.all(Rs.s4),
                    children: const [
                      SizedBox(height: Rs.s8),
                      _EmptyPhotos(),
                    ],
                  )
                : GridView.builder(
                    padding: const EdgeInsets.all(Rs.s4),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      mainAxisSpacing: Rs.s3,
                      crossAxisSpacing: Rs.s3,
                      childAspectRatio: 0.78,
                    ),
                    itemCount: photos.length,
                    itemBuilder: (context, i) => _PhotoCard(
                      photo: photos[i],
                      canDelete: service.canDelete,
                      onDelete: () => _confirmDelete(photos[i]),
                    ),
                  ),
          ),
        ]),
      ),
    );
  }
}

/// Honest sandbox state: upload intents persist metadata rows but no image
/// bytes exist until a storage provider is connected.
class _SandboxBanner extends StatelessWidget {
  const _SandboxBanner();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label:
          'Photo upload is in sandbox — storage provider not connected. Saved entries are metadata records; no image bytes are stored yet.',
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
              'Photo upload is in sandbox — storage provider not connected. '
              'Saved entries are metadata records; no image bytes are stored yet.',
              style: TextStyle(color: Rs.textSecondary, fontSize: 12),
            ),
          ),
        ]),
      ),
    );
  }
}

class _EmptyPhotos extends StatelessWidget {
  const _EmptyPhotos();

  @override
  Widget build(BuildContext context) {
    return const RsCard(
      semanticLabel: 'No progress photos yet',
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.photo_library_outlined, color: Rs.lime, size: 30),
        SizedBox(height: Rs.s2),
        Text('No progress photos yet',
            style: TextStyle(fontWeight: FontWeight.w700)),
        SizedBox(height: Rs.s1),
        Text(
          'Tap "Add photo" to record one. Photos stay private to your account.',
          textAlign: TextAlign.center,
          style: TextStyle(color: Rs.textSecondary, fontSize: 12),
        ),
      ]),
    );
  }
}

class _PhotoCard extends StatelessWidget {
  const _PhotoCard({
    required this.photo,
    required this.canDelete,
    required this.onDelete,
  });

  final ProgressPhoto photo;
  final bool canDelete;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return RsCard(
      padding: const EdgeInsets.all(Rs.s3),
      semanticLabel:
          'Photo taken ${photo.takenOn}, ${photo.isPendingUpload ? 'upload pending' : photo.status}${photo.isSandbox ? ', sandbox' : ''}',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text(photo.takenOn,
                style: const TextStyle(
                    fontWeight: FontWeight.w800, fontSize: 15)),
          ),
          SizedBox(
            width: Rs.minTarget,
            height: 36,
            child: IconButton(
              padding: EdgeInsets.zero,
              iconSize: 20,
              icon: const Icon(Icons.delete_outline, color: Rs.danger),
              tooltip: canDelete
                  ? 'Delete photo'
                  : 'Delete requires a signed-in connection',
              onPressed: canDelete ? onDelete : null,
            ),
          ),
        ]),
        const SizedBox(height: Rs.s1),
        Expanded(
          child: Container(
            width: double.infinity,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Rs.surfaceLow,
              borderRadius: BorderRadius.circular(Rs.rMd),
            ),
            child: Semantics(
              label: 'Image unavailable — sandbox storage',
              child: const Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.photo_outlined,
                      color: Rs.textSecondary, size: 28),
                  SizedBox(height: Rs.s1),
                  Text('No image stored',
                      style:
                          TextStyle(color: Rs.textSecondary, fontSize: 10)),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: Rs.s2),
        Text(
          [
            if (photo.width != null && photo.height != null)
              '${photo.width}×${photo.height}',
            photo.isPendingUpload ? 'Pending upload' : 'Uploaded',
            if (photo.isSandbox) 'Sandbox',
          ].join(' • '),
          style: const TextStyle(color: Rs.textSecondary, fontSize: 11),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        if (photo.caption != null && photo.caption!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: Rs.s1),
            child: Text(photo.caption!,
                style: const TextStyle(fontSize: 12),
                maxLines: 2,
                overflow: TextOverflow.ellipsis),
          ),
      ]),
    );
  }
}

/// What the add-photo sheet collects: contract fields for the upload intent
/// (`taken_on`, optional `width`/`height`/`caption`). There is deliberately
/// no file picker — the sandbox adapter cannot store bytes anyway, and the
/// intent contract takes metadata only.
class _PhotoEntry {
  const _PhotoEntry({
    required this.takenOn,
    this.width,
    this.height,
    this.caption,
  });
  final String takenOn;
  final int? width;
  final int? height;
  final String? caption;
}

class _AddPhotoSheet extends StatefulWidget {
  const _AddPhotoSheet();

  @override
  State<_AddPhotoSheet> createState() => _AddPhotoSheetState();
}

class _AddPhotoSheetState extends State<_AddPhotoSheet> {
  DateTime _takenOn = DateTime.now();
  final _captionCtrl = TextEditingController();
  final _widthCtrl = TextEditingController();
  final _heightCtrl = TextEditingController();
  String? _dimError;
  bool _saving = false;

  @override
  void dispose() {
    _captionCtrl.dispose();
    _widthCtrl.dispose();
    _heightCtrl.dispose();
    super.dispose();
  }

  static String _dateOnly(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _takenOn,
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
    );
    if (picked != null) setState(() => _takenOn = picked);
  }

  int? _parseDim(TextEditingController c) {
    final t = c.text.trim();
    if (t.isEmpty) return null;
    return int.tryParse(t);
  }

  void _save() {
    final w = _parseDim(_widthCtrl);
    final h = _parseDim(_heightCtrl);
    if ((_widthCtrl.text.trim().isNotEmpty && (w == null || w < 1)) ||
        (_heightCtrl.text.trim().isNotEmpty && (h == null || h < 1))) {
      setState(() =>
          _dimError = 'Width and height must be whole numbers, or empty.');
      return;
    }
    setState(() => _saving = true);
    Navigator.of(context).pop(_PhotoEntry(
      takenOn: _dateOnly(_takenOn),
      width: w,
      height: h,
      caption: _captionCtrl.text,
    ));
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
        const Text('Add photo',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: Rs.s2),
        const Text(
          'Uploads are in sandbox: this saves a dated photo record. '
          'No image file is picked or stored yet.',
          style: TextStyle(color: Rs.textSecondary, fontSize: 12),
        ),
        const SizedBox(height: Rs.s4),
        Semantics(
          label: 'Date the photo was taken, ${_dateOnly(_takenOn)}',
          button: true,
          child: InkWell(
            borderRadius: BorderRadius.circular(Rs.rLg),
            onTap: _pickDate,
            child: Container(
              width: double.infinity,
              height: Rs.minTarget,
              padding: const EdgeInsets.symmetric(horizontal: Rs.s3),
              decoration: BoxDecoration(
                color: Rs.surfaceLow,
                borderRadius: BorderRadius.circular(Rs.rLg),
                border: Border.all(color: Rs.outline),
              ),
              child: Row(children: [
                const Expanded(
                  child: Text('Date taken',
                      style:
                          TextStyle(color: Rs.textSecondary, fontSize: 12)),
                ),
                Text(_dateOnly(_takenOn),
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(width: Rs.s2),
                const Icon(Icons.calendar_today_outlined,
                    color: Rs.textSecondary, size: 18),
              ]),
            ),
          ),
        ),
        const SizedBox(height: Rs.s3),
        TextField(
          controller: _captionCtrl,
          maxLength: 200,
          decoration: InputDecoration(
            labelText: 'Caption (optional)',
            filled: true,
            fillColor: Rs.surfaceLow,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(Rs.rLg),
            ),
          ),
        ),
        const SizedBox(height: Rs.s2),
        Row(children: [
          Expanded(
            child: TextField(
              controller: _widthCtrl,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Width px (optional)',
                filled: true,
                fillColor: Rs.surfaceLow,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(Rs.rLg),
                ),
              ),
            ),
          ),
          const SizedBox(width: Rs.s3),
          Expanded(
            child: TextField(
              controller: _heightCtrl,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Height px (optional)',
                filled: true,
                fillColor: Rs.surfaceLow,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(Rs.rLg),
                ),
              ),
            ),
          ),
        ]),
        if (_dimError != null)
          Padding(
            padding: const EdgeInsets.only(top: Rs.s2),
            child: Text(_dimError!,
                style: const TextStyle(color: Rs.danger, fontSize: 12)),
          ),
        const SizedBox(height: Rs.s4),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _saving ? null : _save,
            icon: const Icon(Icons.save_outlined),
            label: Text(_saving ? 'Saving…' : 'Save photo record'),
          ),
        ),
      ]),
    );
  }
}
