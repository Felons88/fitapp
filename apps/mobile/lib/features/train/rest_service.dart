/// F08 — typed access for `POST /v1/rest/suggest`: deterministic rest-period
/// advice (goal + RPE based, `is_compound` enriched server-side from the
/// muscle map). Advisory only — the app never applies it automatically.
library;

import '../../core/api/repsense_api.dart';

class RestAdvice {
  const RestAdvice({
    required this.recommendedSec,
    required this.rationale,
    required this.source,
  });
  final int recommendedSec;
  final String rationale;
  final String source; // 'deterministic'

  static RestAdvice fromJson(Map<String, dynamic> j) => RestAdvice(
        recommendedSec: (j['recommendedSec'] as num?)?.toInt() ?? 0,
        rationale: j['rationale'] as String? ?? '',
        source: j['source'] as String? ?? 'deterministic',
      );
}

class RestCoachService {
  const RestCoachService(this._api);
  final RepSenseApi _api;

  Future<RestAdvice> suggest({
    String goal = 'general',
    double? rpe,
    String? exerciseId,
  }) async {
    final r = await _api.postJson('/v1/rest/suggest', {
      'goal': goal,
      'rpe': ?rpe,
      'exercise_id': ?exerciseId,
    });
    return RestAdvice.fromJson(
        Map<String, dynamic>.from(r['data'] as Map? ?? const {}));
  }
}
