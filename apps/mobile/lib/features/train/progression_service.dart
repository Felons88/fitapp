/// F17 — typed access for `POST /v1/progression/suggest`: a bounded,
/// advisory-only progression recommendation computed from the caller's own
/// logged sets (apps/api/src/routes-insights.ts). The endpoint never mutates
/// anything; the UI must always render [disclaimer] alongside the suggestion.
library;

import '../../core/api/repsense_api.dart';

class ProgressionSuggestion {
  const ProgressionSuggestion({
    required this.action,
    required this.weightKg,
    required this.reason,
    required this.confidence,
    required this.disclaimer,
  });
  final String action; // increase | hold | decrease | insufficient_data
  final double? weightKg;
  final String reason;
  final String confidence; // low | medium | high
  final String disclaimer;

  static ProgressionSuggestion fromJson(Map<String, dynamic> j) =>
      ProgressionSuggestion(
        action: j['action'] as String? ?? 'hold',
        weightKg: (j['weightKg'] as num?)?.toDouble(),
        reason: j['reason'] as String? ?? '',
        confidence: j['confidence'] as String? ?? 'low',
        disclaimer: j['disclaimer'] as String? ?? 'Advisory only.',
      );
}

class ProgressionService {
  const ProgressionService(this._api);
  final RepSenseApi _api;

  Future<ProgressionSuggestion> suggest({
    required String exerciseId,
    int repMin = 8,
    int repMax = 12,
    bool painReported = false,
  }) async {
    final r = await _api.postJson('/v1/progression/suggest', {
      'exercise_id': exerciseId,
      'rep_min': repMin,
      'rep_max': repMax,
      'pain_reported': painReported,
    });
    return ProgressionSuggestion.fromJson(
        Map<String, dynamic>.from(r['data'] as Map? ?? const {}));
  }
}
