/// F34/F35 — meal-plan composition plus the per-day totals view:
/// `GET  /v1/nutrition/day?date=` (delegated to [NutritionService] — don't
/// duplicate the contract) and `POST /v1/meals/plan`
/// (apps/api/src/routes-meals.ts).
///
/// There is no `GET /v1/meals/day-plan` endpoint: the "plan" for a picked
/// date is the user's logged day — entries plus protein/calorie totals vs
/// their saved `nutrition_targets`. An empty log renders the honest
/// 'Log foods to see your plan' state.
///
/// Plan composition is deterministic server-side (`planDay`) over
/// client-supplied candidates — the user declares meal options per slot and
/// confirms; nothing is auto-logged. Targets come from the saved
/// `nutrition_targets` row unless the caller passes explicit ones; the
/// server 409s when neither exists and that message surfaces verbatim.
library;

import '../../core/api/repsense_api.dart';
import '../nutrition/nutrition_service.dart';

/// The four meal slots `planDay` fills (`SLOTS` in the domain planner).
abstract final class MealSlots {
  static const breakfast = 'breakfast';
  static const lunch = 'lunch';
  static const dinner = 'dinner';
  static const snack = 'snack';
  static const all = [breakfast, lunch, dinner, snack];
}

/// A client-declared meal option sent in `POST /v1/meals/plan`
/// (`MealCandidate`: `{id, name, mealSlot, calories, proteinG, carbsG,
/// fatG, priceCents?, allergens?, tags?}`). `mealSlot` must be one of
/// [MealSlots.all] — the server 422s anything else.
class MealCandidateInput {
  const MealCandidateInput({
    required this.name,
    required this.mealSlot,
    required this.calories,
    required this.proteinG,
    required this.carbsG,
    required this.fatG,
    this.allergens,
    this.tags,
  });

  final String name;
  final String mealSlot;
  final double calories;
  final double proteinG;
  final double carbsG;
  final double fatG;
  final List<String>? allergens;
  final List<String>? tags;

  Map<String, dynamic> toJson(String id) => {
        'id': id,
        'name': name,
        'mealSlot': mealSlot,
        'calories': calories,
        'proteinG': proteinG,
        'carbsG': carbsG,
        'fatG': fatG,
        if (allergens != null) 'allergens': allergens,
        if (tags != null) 'tags': tags,
      };
}

/// One chosen meal in the composed plan (`{slot, meal, warnings}`) plus the
/// meal's own macro block.
class PlannedMeal {
  const PlannedMeal({
    required this.slot,
    required this.name,
    required this.calories,
    required this.proteinG,
    required this.carbsG,
    required this.fatG,
    required this.warnings,
  });

  final String slot;
  final String name;
  final double calories;
  final double proteinG;
  final double carbsG;
  final double fatG;

  /// Planner warnings attached to this pick (currently always empty
  /// server-side, but rendered if the wire ever carries them).
  final List<String> warnings;

  factory PlannedMeal.fromJson(Map<String, dynamic> j) {
    final meal = j['meal'] is Map
        ? Map<String, dynamic>.from(j['meal'] as Map)
        : const <String, dynamic>{};
    return PlannedMeal(
      slot: j['slot'] as String? ?? '',
      name: meal['name'] as String? ?? 'Unnamed meal',
      calories: (meal['calories'] as num?)?.toDouble() ?? 0,
      proteinG: (meal['proteinG'] as num?)?.toDouble() ?? 0,
      carbsG: (meal['carbsG'] as num?)?.toDouble() ?? 0,
      fatG: (meal['fatG'] as num?)?.toDouble() ?? 0,
      warnings: [
        for (final w in (j['warnings'] as List? ?? const [])) w.toString(),
      ],
    );
  }
}

/// `{calories, proteinG, carbsG, fatG}` — plan totals and `targets_used`
/// share this shape.
class MacroTotals {
  const MacroTotals({
    required this.calories,
    required this.proteinG,
    required this.carbsG,
    required this.fatG,
  });

  final double calories;
  final double proteinG;
  final double carbsG;
  final double fatG;

  factory MacroTotals.fromJson(Map<String, dynamic> j) => MacroTotals(
        calories: (j['calories'] as num?)?.toDouble() ?? 0,
        proteinG: (j['proteinG'] as num?)?.toDouble() ?? 0,
        carbsG: (j['carbsG'] as num?)?.toDouble() ?? 0,
        fatG: (j['fatG'] as num?)?.toDouble() ?? 0,
      );
}

/// The composed `plan` block: `{meals, totals, budget_cents, within_targets,
/// warnings}`.
class DayPlan {
  const DayPlan({
    required this.meals,
    required this.totals,
    this.budgetCents,
    required this.withinTargets,
    required this.warnings,
  });

  final List<PlannedMeal> meals;
  final MacroTotals totals;
  final double? budgetCents;
  final bool withinTargets;

  /// Planner-level warnings — e.g. 'no eligible dinner option',
  /// 'protein below target'. Rendered verbatim, never hidden.
  final List<String> warnings;

  factory DayPlan.fromJson(Map<String, dynamic> j) => DayPlan(
        meals: [
          for (final m in (j['meals'] as List? ?? const []))
            if (m is Map) PlannedMeal.fromJson(Map<String, dynamic>.from(m)),
        ],
        totals: j['totals'] is Map
            ? MacroTotals.fromJson(
                Map<String, dynamic>.from(j['totals'] as Map))
            : const MacroTotals(calories: 0, proteinG: 0, carbsG: 0, fatG: 0),
        budgetCents: (j['budget_cents'] as num?)?.toDouble(),
        withinTargets: j['within_targets'] as bool? ?? false,
        warnings: [
          for (final w in (j['warnings'] as List? ?? const [])) w.toString(),
        ],
      );
}

/// Full `POST /v1/meals/plan` response: the plan, the targets the planner
/// actually used (saved server-side or caller-supplied), and the allergen
/// disclaimer that must stay visible next to suggestions.
class DayPlanResult {
  const DayPlanResult({
    required this.plan,
    required this.targetsUsed,
    required this.disclaimer,
  });

  final DayPlan plan;
  final MacroTotals targetsUsed;
  final String disclaimer;
}

/// Typed access for the Meals screen. Day totals delegate to
/// [NutritionService.fetchDay] — the same `/v1/nutrition/day` contract —
/// so targets stay whatever the user already saved.
class MealsService {
  MealsService(this._api) : _nutrition = NutritionService(_api);

  final RepSenseApi _api;
  final NutritionService _nutrition;

  /// `GET /v1/nutrition/day?date=` — the logged day that doubles as the
  /// day-plan view (entries + protein/calorie totals vs saved targets).
  Future<NutritionDay> fetchDayPlan(String localDate) =>
      _nutrition.fetchDay(localDate);

  /// `POST /v1/meals/plan` `{candidates, targets?, prefs?}` — deterministic
  /// slot-filling over the user's declared options. Candidates get fresh
  /// uuids server-side-safe ids here so the body always matches the
  /// contract's required `id` field. Throws [ApiError] on 422 (invalid
  /// candidates) and 409 (no targets saved — 'Set nutrition targets before
  /// requesting a meal plan').
  Future<DayPlanResult> composePlan({
    required List<MealCandidateInput> candidates,
    List<String>? allergens,
    List<String>? dislikedTags,
    double? dailyBudgetCents,
  }) async {
    final res = await _api.postJson('/v1/meals/plan', {
      'candidates': [
        for (var i = 0; i < candidates.length; i++)
          candidates[i].toJson('candidate-$i'),
      ],
      'prefs': {
        if (allergens != null && allergens.isNotEmpty) 'allergens': allergens,
        if (dislikedTags != null && dislikedTags.isNotEmpty)
          'disliked_tags': dislikedTags,
        'daily_budget_cents': ?dailyBudgetCents,
      },
    });
    final j = res['data'] is Map
        ? Map<String, dynamic>.from(res['data'] as Map)
        : const <String, dynamic>{};
    if (j['plan'] is! Map) {
      throw ApiError(
          status: 0,
          code: 'bad_response',
          message: 'Meal plan response was missing the plan.');
    }
    return DayPlanResult(
      plan: DayPlan.fromJson(Map<String, dynamic>.from(j['plan'] as Map)),
      targetsUsed: j['targets_used'] is Map
          ? MacroTotals.fromJson(
              Map<String, dynamic>.from(j['targets_used'] as Map))
          : const MacroTotals(calories: 0, proteinG: 0, carbsG: 0, fatG: 0),
      disclaimer: j['disclaimer'] as String? ?? '',
    );
  }
}
