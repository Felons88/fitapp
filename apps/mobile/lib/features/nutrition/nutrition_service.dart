/// Read/write service for nutrition + hydration:
/// `GET  /v1/nutrition/day?date=`,   `POST /v1/nutrition/entries`,
/// `GET  /v1/hydration/day?date=`,   `POST /v1/hydration/entries`.
///
/// POST bodies match the FoodEntry/WaterEntry contracts exactly
/// ({id, local_date, ...}); `Idempotency-Key` is injected by
/// [RepSenseApi.postJson].
library;

import '../../core/api/repsense_api.dart';
import '../offline/journal.dart' show newUuid;

/// `YYYY-MM-DD` local date key the API expects.
String localDateKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// One `food_entries` row.
class FoodEntry {
  const FoodEntry({
    required this.id,
    required this.description,
    this.kcal,
    this.proteinG,
    required this.isEstimate,
  });

  final String id;
  final String description;
  final int? kcal;
  final double? proteinG;
  final bool isEstimate;

  factory FoodEntry.fromJson(Map<String, dynamic> j) => FoodEntry(
        id: j['id'] as String? ?? '',
        description: j['description'] as String? ?? '',
        kcal: (j['kcal'] as num?)?.toInt(),
        proteinG: (j['protein_g'] as num?)?.toDouble(),
        isEstimate: j['is_estimate'] as bool? ?? false,
      );
}

/// `/v1/nutrition/day` payload: entries + summed totals + optional target.
class NutritionDay {
  const NutritionDay({
    required this.entries,
    required this.totalKcal,
    required this.totalProteinG,
    this.targetKcal,
    this.targetProteinG,
    required this.allEstimated,
  });

  final List<FoodEntry> entries;
  final int totalKcal;
  final double totalProteinG;

  /// Null when the user hasn't computed targets (`nutrition_targets` empty).
  final int? targetKcal;
  final double? targetProteinG;

  /// Server flag: true when every entry was an estimate.
  final bool allEstimated;
}

/// `/v1/hydration/day` payload. NOTE: the API exposes no water target, so the
/// UI shows the total only — never a fabricated goal.
class HydrationDay {
  const HydrationDay({required this.totalMl});

  final int totalMl;
}

/// Typed access for the Nutrition screen. Throws [ApiError] on non-2xx.
class NutritionService {
  NutritionService(this._api);

  final RepSenseApi _api;

  Future<NutritionDay> fetchDay(String localDate) async {
    final body = await _api.getJson('/v1/nutrition/day?date=$localDate');
    final data = body['data'];
    final j = data is Map ? Map<String, dynamic>.from(data) : const <String, dynamic>{};
    final totals =
        j['totals'] is Map ? Map<String, dynamic>.from(j['totals'] as Map) : const <String, dynamic>{};
    final target =
        j['target'] is Map ? Map<String, dynamic>.from(j['target'] as Map) : null;
    return NutritionDay(
      entries: [
        for (final e in (j['entries'] as List? ?? const []))
          if (e is Map) FoodEntry.fromJson(Map<String, dynamic>.from(e)),
      ],
      totalKcal: (totals['kcal'] as num?)?.toInt() ?? 0,
      totalProteinG: (totals['protein_g'] as num?)?.toDouble() ?? 0,
      targetKcal: (target?['kcal'] as num?)?.toInt(),
      targetProteinG: (target?['protein_g'] as num?)?.toDouble(),
      allEstimated: j['estimate'] as bool? ?? false,
    );
  }

  Future<HydrationDay> fetchHydration(String localDate) async {
    final body = await _api.getJson('/v1/hydration/day?date=$localDate');
    final data = body['data'];
    final j = data is Map ? Map<String, dynamic>.from(data) : const <String, dynamic>{};
    return HydrationDay(totalMl: (j['total_ml'] as num?)?.toInt() ?? 0);
  }

  /// `POST /v1/nutrition/entries` — a manually logged food item.
  Future<void> addFoodEntry({
    required String localDate,
    required String description,
    int? kcal,
    double? proteinG,
    bool isEstimate = false,
  }) =>
      _api.postJson('/v1/nutrition/entries', {
        'id': newUuid(),
        'local_date': localDate,
        'description': description,
        'kcal': kcal,
        'protein_g': proteinG,
        'is_estimate': isEstimate,
      });

  /// `POST /v1/hydration/entries` — a logged water amount in millilitres.
  Future<void> addWaterEntry({
    required String localDate,
    required int ml,
  }) =>
      _api.postJson('/v1/hydration/entries', {
        'id': newUuid(),
        'local_date': localDate,
        'ml': ml,
      });
}
