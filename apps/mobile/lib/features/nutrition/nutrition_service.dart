/// Read/write service for nutrition + hydration:
/// `GET  /v1/nutrition/day?date=`,     `POST /v1/nutrition/entries`,
/// `GET  /v1/hydration/day?date=`,     `POST /v1/hydration/entries`,
/// `GET  /v1/nutrition/targets`,       `POST /v1/nutrition/targets`.
///
/// POST bodies match the FoodEntry/WaterEntry/NutritionInput contracts
/// exactly; `Idempotency-Key` is injected by [RepSenseApi.postJson].
///
/// Targets note: the API computes kcal/protein/carbs/fat itself
/// (Mifflin-St Jeor) from the NutritionInput profile — the client can never
/// send the macro numbers directly, so the editor collects the inputs, not
/// the outputs.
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

/// The `nutrition_targets` row / POST result. `status` is `estimate` (macros
/// present) or `refer_professional` (macros null; [reason] explains — the
/// domain engine declines minors, pregnancy/nursing and medical restrictions
/// instead of emitting numbers). Tolerates both wire shapes: `GET` returns
/// snake_case row fields, `POST` returns the domain result's camelCase.
class NutritionTargets {
  const NutritionTargets({
    required this.status,
    this.kcal,
    this.proteinG,
    this.fatG,
    this.carbsG,
    this.bmr,
    this.tdee,
    this.method,
    this.reason,
    this.notes = const [],
    this.version = 0,
  });

  /// `estimate` | `refer_professional`.
  final String status;
  final int? kcal;
  final int? proteinG;
  final int? fatG;
  final int? carbsG;
  final int? bmr;
  final int? tdee;

  /// Estimation method, e.g. `mifflin-st-jeor`; null on referrals.
  final String? method;

  /// Referral explanation — only populated by the POST response.
  final String? reason;

  /// Domain notes ("Estimate based on the Mifflin-St Jeor equation…").
  final List<String> notes;

  /// Row version from the response envelope (0 when absent — the POST route
  /// currently wraps its result with version 0).
  final int version;

  bool get isEstimate => status == 'estimate';

  static int? _int(Map<String, dynamic> j, String snake, String camel) =>
      (j[snake] ?? j[camel]) is num ? ((j[snake] ?? j[camel]) as num).toInt() : null;

  factory NutritionTargets.fromJson(Map<String, dynamic> j,
          {int version = 0}) =>
      NutritionTargets(
        status: j['status'] as String? ?? 'refer_professional',
        kcal: _int(j, 'kcal', 'kcal'),
        proteinG: _int(j, 'protein_g', 'proteinG'),
        fatG: _int(j, 'fat_g', 'fatG'),
        carbsG: _int(j, 'carbs_g', 'carbsG'),
        bmr: _int(j, 'bmr', 'bmr'),
        tdee: _int(j, 'tdee', 'tdee'),
        method: j['method'] as String?,
        reason: j['reason'] as String?,
        notes: [
          for (final n in (j['notes'] as List? ?? const [])) '$n',
        ],
        version: version,
      );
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

  /// `GET /v1/nutrition/targets` — `null` when the user has no computed
  /// targets yet (the route answers 404 `not_found` in that case). Other
  /// failures still throw [ApiError] so the screen can say "unavailable"
  /// rather than misreporting a missing row.
  Future<NutritionTargets?> fetchTargets() async {
    try {
      final body = await _api.getJson('/v1/nutrition/targets');
      final j = body['data'] is Map
          ? Map<String, dynamic>.from(body['data'] as Map)
          : const <String, dynamic>{};
      return NutritionTargets.fromJson(j,
          version: (body['version'] as num?)?.toInt() ?? 0);
    } on ApiError catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  /// `POST /v1/nutrition/targets` — strict `NutritionInput` contract body;
  /// the server derives the macros (Mifflin-St Jeor) and saves the row.
  /// Returns the computed result: `estimate` carries the new targets,
  /// `refer_professional` carries [NutritionTargets.reason] (the row is still
  /// saved with referral status server-side).
  ///
  /// [expectedVersion] is sent as `If-Match: "<v>"` when known — the route
  /// does not enforce it today (upsert RPC), but sending it keeps the same
  /// optimistic-concurrency posture as every other mutation.
  Future<NutritionTargets> saveTargets({
    required int age,
    required String sex,
    required double weightKg,
    required double heightCm,
    required String activity,
    required String goal,
    bool pregnantOrNursing = false,
    bool medicalRestriction = false,
    int? expectedVersion,
  }) async {
    final body = await _api.postJson(
      '/v1/nutrition/targets',
      {
        'age': age,
        'sex': sex,
        'weightKg': weightKg,
        'heightCm': heightCm,
        'activity': activity,
        'goal': goal,
        'pregnantOrNursing': pregnantOrNursing,
        'medicalRestriction': medicalRestriction,
      },
      headers: {
        if (expectedVersion != null) 'If-Match': '"$expectedVersion"',
      },
    );
    final j = body['data'] is Map
        ? Map<String, dynamic>.from(body['data'] as Map)
        : const <String, dynamic>{};
    return NutritionTargets.fromJson(j,
        version: (body['version'] as num?)?.toInt() ?? 0);
  }
}
