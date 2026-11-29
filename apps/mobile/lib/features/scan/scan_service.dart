/// F31/F32 — typed access for food scanning:
/// `GET  /v1/foods/barcode/:code` and `POST /v1/foods/photo-estimate`
/// (apps/api/src/routes-meals.ts).
///
/// The barcode adapter is the LIVE Open Food Facts lookup — a free, keyless,
/// crowd-sourced catalog. The UI must badge the source on every product it
/// shows and never imply the numbers are verified. Unknown codes surface as a
/// typed 404 [ApiError] (`code: 'not_found'`).
///
/// The photo adapter is `SandboxFoodPhoto`: the response echoes
/// `sandbox: true` and `items` is always empty in this environment, so the
/// UI renders an honest "no detections" state driven by that wire flag —
/// never fabricated candidates. `estimate_only` is always true: even when a
/// real vision adapter lands, photo results are estimates the user confirms.
library;

import '../../core/api/repsense_api.dart';

/// Per-100g macros exactly as the catalog reports them. Every nutrient is
/// nullable — crowd-sourced data has gaps, and missing stays missing rather
/// than reading as zero.
class MacroSet {
  const MacroSet({this.kcal, this.proteinG, this.carbsG, this.fatG});

  final double? kcal;
  final double? proteinG;
  final double? carbsG;
  final double? fatG;

  bool get hasAny =>
      kcal != null || proteinG != null || carbsG != null || fatG != null;

  factory MacroSet.fromJson(Map<String, dynamic> j) => MacroSet(
        kcal: (j['kcal'] as num?)?.toDouble(),
        proteinG: (j['proteinG'] as num?)?.toDouble(),
        carbsG: (j['carbsG'] as num?)?.toDouble(),
        fatG: (j['fatG'] as num?)?.toDouble(),
      );
}

/// A `FoodItem` from the lookup provider (`{barcode?, name, brand?,
/// servingG?, per100g, source}`).
class FoodProduct {
  const FoodProduct({
    this.barcode,
    required this.name,
    this.brand,
    this.servingG,
    required this.per100g,
    required this.source,
  });

  /// The scanned GTIN, when the product carries one.
  final String? barcode;
  final String name;
  final String? brand;

  /// Declared serving size in grams; absent on many catalog rows.
  final double? servingG;
  final MacroSet per100g;

  /// `openfoodfacts` | `sandbox` — which adapter produced this row. Always
  /// shown to the user as a source badge.
  final String source;

  bool get isOpenFoodFacts => source == 'openfoodfacts';

  /// Macros for one declared serving (per100g × servingG/100). Null when the
  /// product has no declared serving — the UI then shows per-100g numbers
  /// labeled as such.
  MacroSet? get perServing {
    final g = servingG;
    if (g == null || g <= 0) return null;
    double? scale(double? v) => v == null ? null : v * g / 100;
    return MacroSet(
      kcal: scale(per100g.kcal),
      proteinG: scale(per100g.proteinG),
      carbsG: scale(per100g.carbsG),
      fatG: scale(per100g.fatG),
    );
  }

  factory FoodProduct.fromJson(Map<String, dynamic> j) => FoodProduct(
        barcode: j['barcode'] as String?,
        name: j['name'] as String? ?? 'Unknown product',
        brand: j['brand'] as String?,
        servingG: (j['servingG'] as num?)?.toDouble(),
        per100g: j['per100g'] is Map
            ? MacroSet.fromJson(Map<String, dynamic>.from(j['per100g'] as Map))
            : const MacroSet(),
        source: j['source'] as String? ?? 'sandbox',
      );
}

/// One photo-analysis candidate (`{name, confidence}`). Always empty in the
/// sandbox — rendered only when the wire actually carries it.
class PhotoEstimateItem {
  const PhotoEstimateItem({required this.name, required this.confidence});

  final String name;
  final double confidence;

  factory PhotoEstimateItem.fromJson(Map<String, dynamic> j) =>
      PhotoEstimateItem(
        name: j['name'] as String? ?? '',
        confidence: (j['confidence'] as num?)?.toDouble() ?? 0,
      );
}

/// The `POST /v1/foods/photo-estimate` payload:
/// `{items, estimate_only, sandbox, provider}`.
class PhotoEstimate {
  const PhotoEstimate({
    required this.items,
    required this.estimateOnly,
    required this.sandbox,
    required this.provider,
  });

  final List<PhotoEstimateItem> items;

  /// Server flag: photo results are always estimates, never verified facts.
  final bool estimateOnly;

  /// True when the sandbox classifier answered — no real vision call ran.
  final bool sandbox;

  /// Provider label echoed by the adapter (`vision-ai` in sandbox).
  final String provider;

  factory PhotoEstimate.fromJson(Map<String, dynamic> j) => PhotoEstimate(
        items: [
          for (final i in (j['items'] as List? ?? const []))
            if (i is Map)
              PhotoEstimateItem.fromJson(Map<String, dynamic>.from(i)),
        ],
        estimateOnly: j['estimate_only'] as bool? ?? true,
        sandbox: j['sandbox'] as bool? ?? false,
        provider: j['provider'] as String? ?? '',
      );
}

/// Typed access to the F31/F32 food-scan endpoints. All verbs ride
/// [RepSenseApi]'s authed transport and throw [ApiError] on non-2xx —
/// a 404 on barcode means "no product for this code", not a failure.
class ScanService {
  ScanService(this._api);

  final RepSenseApi _api;

  /// `GET /v1/foods/barcode/:code` — product for a GTIN. The server
  /// validates the code shape (4–14 digits, 422) and 404s unknown codes.
  Future<FoodProduct> lookupBarcode(String code) async {
    final body = await _api.getJson('/v1/foods/barcode/$code');
    final j = body['data'] is Map
        ? Map<String, dynamic>.from(body['data'] as Map)
        : const <String, dynamic>{};
    if (j['item'] is! Map) {
      throw ApiError(
          status: 0,
          code: 'bad_response',
          message: 'Barcode lookup returned no product payload.');
    }
    return FoodProduct.fromJson(
        Map<String, dynamic>.from(j['item'] as Map));
  }

  /// `POST /v1/foods/photo-estimate` `{image_ref}` — runs the wired photo
  /// provider. `postJson` supplies the `Idempotency-Key`.
  Future<PhotoEstimate> estimatePhoto({required String imageRef}) async {
    final res =
        await _api.postJson('/v1/foods/photo-estimate', {'image_ref': imageRef});
    final j = res['data'] is Map
        ? Map<String, dynamic>.from(res['data'] as Map)
        : const <String, dynamic>{};
    return PhotoEstimate.fromJson(j);
  }
}
