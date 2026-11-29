/// F31/F32 — food scanning.
///
/// Barcode: there is no camera plugin in this build, so the field collects
/// the printed digits and says exactly that ('Camera scanner not
/// connected'). `GET /v1/foods/barcode/:code` rides the live Open Food
/// Facts adapter — hits render a product card with a source badge, misses
/// render an honest not-found state, never a fabricated product.
///
/// Photo: `POST /v1/foods/photo-estimate` takes an `image_ref` string (the
/// same honest pattern as equipment scans). The sandbox classifier returns
/// `sandbox: true` + empty items, so the result card says 'No detections —
/// sandbox classifier' — driven by the wire flag, not assumed.
///
/// 'Log to today' on a product posts `/v1/nutrition/entries` through
/// [NutritionService] — user confirms before anything is logged (F32).
library;

import 'package:flutter/material.dart';

import '../../core/api/repsense_api.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import '../nutrition/nutrition_service.dart';
import 'scan_service.dart';

class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key, this.service, this.nutrition});

  /// Null only when no [RepSenseApi] was wired; renders "not connected".
  final ScanService? service;

  /// Optional — enables 'Log to today' on barcode hits when wired.
  final NutritionService? nutrition;

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  final _barcodeCtrl = TextEditingController();
  final _imageCtrl = TextEditingController();

  FoodProduct? _product;
  String? _barcodeState; // 'not_found' | error message | null
  bool _lookingUp = false;
  bool _logging = false;

  PhotoEstimate? _photo;
  String? _photoError;
  bool _estimating = false;

  @override
  void dispose() {
    _barcodeCtrl.dispose();
    _imageCtrl.dispose();
    super.dispose();
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _lookup() async {
    final service = widget.service;
    final code = _barcodeCtrl.text.trim();
    if (service == null) return;
    if (!RegExp(r'^[0-9]{4,14}$').hasMatch(code)) {
      setState(() => _barcodeState = 'Enter 4–14 digits.');
      return;
    }
    setState(() {
      _lookingUp = true;
      _barcodeState = null;
      _product = null;
    });
    try {
      final product = await service.lookupBarcode(code);
      if (!mounted) return;
      setState(() {
        _product = product;
        _lookingUp = false;
      });
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _lookingUp = false;
        _barcodeState = e.status == 404 ? 'not_found' : e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _lookingUp = false;
        _barcodeState = e.toString();
      });
    }
  }

  Future<void> _estimate() async {
    final service = widget.service;
    final ref = _imageCtrl.text.trim();
    if (service == null) return;
    if (ref.isEmpty) {
      setState(() => _photoError = 'Reference a photo before estimating.');
      return;
    }
    setState(() {
      _estimating = true;
      _photoError = null;
      _photo = null;
    });
    try {
      final result = await service.estimatePhoto(imageRef: ref);
      if (!mounted) return;
      setState(() {
        _photo = result;
        _estimating = false;
      });
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _estimating = false;
        _photoError = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _estimating = false;
        _photoError = e.toString();
      });
    }
  }

  /// F32 — confirm before log: posts a food entry for today with the
  /// product's per-serving macros (per-100g when no serving is declared).
  Future<void> _logProduct() async {
    final nutrition = widget.nutrition;
    final product = _product;
    if (nutrition == null || product == null || _logging) return;
    final serving = product.perServing ?? product.per100g;
    setState(() => _logging = true);
    try {
      await nutrition.addFoodEntry(
        localDate: localDateKey(DateTime.now()),
        description:
            [product.name, if (product.brand != null) product.brand!]
                .join(' — '),
        kcal: serving.kcal?.round(),
        proteinG: serving.proteinG,
      );
      if (!mounted) return;
      _toast('Logged ${product.name} to today.');
    } on ApiError catch (e) {
      _toast(e.message);
    } catch (e) {
      _toast(e.toString());
    } finally {
      if (mounted) setState(() => _logging = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Rs.bg,
        title: const Text('Food scan'),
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
            title: 'Food scan not connected',
            subtitle: 'No API client is configured for this session.',
          ),
        ),
      );
    }
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(Rs.s4),
        children: [
          _BarcodeSection(
            controller: _barcodeCtrl,
            busy: _lookingUp,
            onLookup: _lookup,
          ),
          const SizedBox(height: Rs.s3),
          if (_barcodeState == 'not_found')
            const _NotFoundCard()
          else if (_barcodeState != null)
            RsCard(
              semanticLabel: 'Barcode lookup failed',
              child: Text(_barcodeState!,
                  style: const TextStyle(color: Rs.danger)),
            ),
          if (_product != null) ...[
            _ProductCard(
              product: _product!,
              canLog: widget.nutrition != null,
              logging: _logging,
              onLog: _logProduct,
            ),
          ],
          const SizedBox(height: Rs.s6),
          _PhotoSection(
            controller: _imageCtrl,
            busy: _estimating,
            error: _photoError,
            estimate: _photo,
            onEstimate: _estimate,
          ),
        ],
      ),
    );
  }
}

/// Barcode entry — manual digits only; the honest note explains the camera
/// plugin isn't wired.
class _BarcodeSection extends StatelessWidget {
  const _BarcodeSection({
    required this.controller,
    required this.busy,
    required this.onLookup,
  });

  final TextEditingController controller;
  final bool busy;
  final VoidCallback onLookup;

  @override
  Widget build(BuildContext context) {
    return RsCard(
      semanticLabel: 'Barcode lookup',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Row(children: [
          Icon(Icons.qr_code_scanner_outlined, color: Rs.lime),
          SizedBox(width: Rs.s2),
          Text('Barcode lookup',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        ]),
        const SizedBox(height: Rs.s2),
        const Text(
          'Camera scanner not connected — type the digits printed under the barcode.',
          style: TextStyle(color: Rs.textSecondary, fontSize: 12),
        ),
        const SizedBox(height: Rs.s3),
        Semantics(
          label: 'Barcode digits',
          textField: true,
          child: TextField(
            controller: controller,
            keyboardType: TextInputType.number,
            maxLength: 14,
            decoration: InputDecoration(
              labelText: 'Barcode',
              hintText: 'e.g. 3017620422003',
              counterText: '',
              filled: true,
              fillColor: Rs.surfaceLow,
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(Rs.rLg)),
            ),
          ),
        ),
        const SizedBox(height: Rs.s2),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: busy ? null : onLookup,
            icon: busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Rs.onLime))
                : const Icon(Icons.search),
            label: Text(busy ? 'Looking up…' : 'Look up product'),
          ),
        ),
      ]),
    );
  }
}

/// Honest miss: the adapter found no product for the code.
class _NotFoundCard extends StatelessWidget {
  const _NotFoundCard();

  @override
  Widget build(BuildContext context) {
    return RsCard(
      semanticLabel: 'No product found for this barcode',
      child: const Row(children: [
        Icon(Icons.search_off_outlined, color: Rs.textSecondary),
        SizedBox(width: Rs.s2),
        Expanded(
          child: Text(
            'No product found for this barcode. Check the digits or log the food manually.',
            style: TextStyle(color: Rs.textSecondary, fontSize: 12),
          ),
        ),
      ]),
    );
  }
}

/// Product hit: name, brand, serving size, macros per serving (or per 100g
/// when no serving is declared — labeled), the source badge, and an
/// optional confirm-before-log action.
class _ProductCard extends StatelessWidget {
  const _ProductCard({
    required this.product,
    required this.canLog,
    required this.logging,
    required this.onLog,
  });

  final FoodProduct product;
  final bool canLog;
  final bool logging;
  final VoidCallback onLog;

  static String _fmt(double? v, String unit) =>
      v == null ? '—' : '${v == v.roundToDouble() ? v.toInt() : v.toStringAsFixed(1)} $unit';

  @override
  Widget build(BuildContext context) {
    final serving = product.perServing;
    final shown = serving ?? product.per100g;
    final basis = serving != null
        ? 'per ${product.servingG!.toStringAsFixed(0)} g serving'
        : 'per 100 g (no serving declared)';

    return RsCard(
      highlight: true,
      semanticLabel: 'Product ${product.name}',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text(product.name,
                style: const TextStyle(
                    fontSize: 16, fontWeight: FontWeight.w800)),
          ),
          _SourceBadge(source: product.source),
        ]),
        if (product.brand != null)
          Padding(
            padding: const EdgeInsets.only(top: Rs.s1),
            child: Text(product.brand!,
                style: const TextStyle(
                    color: Rs.textSecondary, fontSize: 12)),
          ),
        if (product.barcode != null)
          Padding(
            padding: const EdgeInsets.only(top: Rs.s1),
            child: Text('Barcode ${product.barcode}',
                style: const TextStyle(
                    color: Rs.textSecondary, fontSize: 11)),
          ),
        const SizedBox(height: Rs.s3),
        if (!shown.hasAny)
          const Text('No macro data on the catalog record.',
              style: TextStyle(color: Rs.textSecondary, fontSize: 12))
        else ...[
          Text('Macros — $basis',
              style: const TextStyle(
                  color: Rs.lime,
                  fontSize: 12,
                  fontWeight: FontWeight.w700)),
          const SizedBox(height: Rs.s1),
          _MacroRow(label: 'Calories', value: _fmt(shown.kcal, 'kcal')),
          _MacroRow(label: 'Protein', value: _fmt(shown.proteinG, 'g')),
          _MacroRow(label: 'Carbs', value: _fmt(shown.carbsG, 'g')),
          _MacroRow(label: 'Fat', value: _fmt(shown.fatG, 'g')),
        ],
        if (canLog) ...[
          const SizedBox(height: Rs.s3),
          SizedBox(
            width: double.infinity,
            child: FilledButton.tonalIcon(
              onPressed: logging ? null : onLog,
              icon: const Icon(Icons.add),
              label: Text(logging ? 'Logging…' : 'Log to today'),
            ),
          ),
        ],
      ]),
    );
  }
}

/// Source attribution — always shown so crowd-sourced data is labeled.
class _SourceBadge extends StatelessWidget {
  const _SourceBadge({required this.source});
  final String source;

  @override
  Widget build(BuildContext context) {
    final label =
        source == 'openfoodfacts' ? 'Open Food Facts' : 'Source: $source';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Rs.s2, vertical: 2),
      decoration: BoxDecoration(
        color: Rs.surfaceLow,
        borderRadius: BorderRadius.circular(Rs.rSm),
        border: Border.all(color: Rs.lime),
      ),
      child: Text(label,
          style: const TextStyle(
              color: Rs.lime, fontSize: 11, fontWeight: FontWeight.w700)),
    );
  }
}

class _MacroRow extends StatelessWidget {
  const _MacroRow({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(
          child: Text(label,
              style: const TextStyle(color: Rs.textSecondary, fontSize: 13)),
        ),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w700)),
      ]);
}

/// Photo estimate: an `image_ref` field (no camera picker wired) plus the
/// result — candidates when the wire carries them, otherwise the honest
/// sandbox state.
class _PhotoSection extends StatelessWidget {
  const _PhotoSection({
    required this.controller,
    required this.busy,
    required this.error,
    required this.estimate,
    required this.onEstimate,
  });

  final TextEditingController controller;
  final bool busy;
  final String? error;
  final PhotoEstimate? estimate;
  final VoidCallback onEstimate;

  @override
  Widget build(BuildContext context) {
    return RsCard(
      semanticLabel: 'Photo estimate',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Row(children: [
          Icon(Icons.photo_camera_outlined, color: Rs.lime),
          SizedBox(width: Rs.s2),
          Text('Photo estimate',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        ]),
        const SizedBox(height: Rs.s2),
        const Text(
          'Camera picker not connected — reference a photo '
          '(e.g. a file name) and the estimate runs against it.',
          style: TextStyle(color: Rs.textSecondary, fontSize: 12),
        ),
        const SizedBox(height: Rs.s3),
        Semantics(
          label: 'Photo reference',
          textField: true,
          child: TextField(
            controller: controller,
            decoration: InputDecoration(
              labelText: 'Photo reference',
              hintText: 'e.g. lunch-bowl.jpg',
              filled: true,
              fillColor: Rs.surfaceLow,
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(Rs.rLg)),
            ),
          ),
        ),
        const SizedBox(height: Rs.s2),
        SizedBox(
          width: double.infinity,
          child: FilledButton.tonalIcon(
            onPressed: busy ? null : onEstimate,
            icon: busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.auto_awesome_outlined),
            label: Text(busy ? 'Estimating…' : 'Estimate photo'),
          ),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: Rs.s2),
            child:
                Text(error!, style: const TextStyle(color: Rs.danger)),
          ),
        if (estimate != null)
          Padding(
            padding: const EdgeInsets.only(top: Rs.s3),
            child: _PhotoResult(estimate: estimate!),
          ),
      ]),
    );
  }
}

class _PhotoResult extends StatelessWidget {
  const _PhotoResult({required this.estimate});
  final PhotoEstimate estimate;

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (estimate.sandbox)
        Container(
          padding: const EdgeInsets.all(Rs.s2),
          decoration: BoxDecoration(
            color: Rs.surfaceLow,
            borderRadius: BorderRadius.circular(Rs.rSm),
            border: Border.all(color: Rs.lime),
          ),
          child: const Row(children: [
            Icon(Icons.science_outlined, color: Rs.lime, size: 18),
            SizedBox(width: Rs.s2),
            Expanded(
              child: Text(
                'Classifier is sandbox — no real photo analysis ran.',
                style: TextStyle(color: Rs.textSecondary, fontSize: 11),
              ),
            ),
          ]),
        ),
      const SizedBox(height: Rs.s2),
      if (estimate.items.isEmpty)
        const Text('No detections — sandbox classifier.',
            style: TextStyle(color: Rs.textSecondary, fontSize: 12))
      else ...[
        if (estimate.estimateOnly)
          const Text('Estimates — confirm before logging.',
              style: TextStyle(
                  color: Rs.lime,
                  fontSize: 11,
                  fontWeight: FontWeight.w700)),
        for (final item in estimate.items)
          Padding(
            padding: const EdgeInsets.only(top: Rs.s1),
            child: Row(children: [
              const Icon(Icons.auto_awesome_outlined,
                  color: Rs.lime, size: 16),
              const SizedBox(width: Rs.s2),
              Expanded(
                child: Text(
                  '${item.name} — ${(item.confidence * 100).toStringAsFixed(0)}% confident',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ]),
          ),
      ],
    ]);
  }
}
