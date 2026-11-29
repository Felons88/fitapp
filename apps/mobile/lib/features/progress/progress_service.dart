/// Read service for progress data: `GET /v1/streak`, `GET /v1/progress`,
/// `GET /v1/achievements`.
library;

import '../../core/api/repsense_api.dart';

/// One week of the streak grid (`consistency()` output, snake_cased on the
/// wire? no — the worker serializes domain objects verbatim: camelCase).
class WeekSummary {
  const WeekSummary({
    required this.weekStart,
    required this.completedDays,
    required this.target,
    required this.met,
    required this.excused,
  });

  /// `YYYY-MM-DD` of the week's Monday.
  final String weekStart;
  final int completedDays;
  final int target;
  final bool met;
  final bool excused;

  factory WeekSummary.fromJson(Map<String, dynamic> j) => WeekSummary(
        weekStart: j['weekStart'] as String? ?? j['week_start'] as String? ?? '',
        completedDays:
            (j['completedDays'] as num? ?? j['completed_days'] as num?)
                    ?.toInt() ??
                0,
        target: (j['target'] as num?)?.toInt() ?? 3,
        met: j['met'] as bool? ?? false,
        excused: j['excused'] as bool? ?? false,
      );
}

class StreakData {
  const StreakData({required this.weeks, required this.streakWeeks});
  final List<WeekSummary> weeks;
  final int streakWeeks;
}

/// One week of `weekly_volume()`: sets and kg-volume.
class WeeklyVolume {
  const WeeklyVolume({
    required this.weekStart,
    required this.sets,
    required this.volumeKg,
  });

  final String weekStart;
  final int sets;
  final double volumeKg;

  factory WeeklyVolume.fromJson(Map<String, dynamic> j) => WeeklyVolume(
        weekStart: j['week_start'] as String? ?? '',
        sets: (j['sets'] as num?)?.toInt() ?? 0,
        volumeKg: (j['volume_kg'] as num?)?.toDouble() ?? 0,
      );
}

/// One row of `personal_records()`.
class PersonalRecord {
  const PersonalRecord({
    required this.exerciseId,
    required this.bestWeightKg,
    this.bestE1rmKg,
    required this.bestSetVolumeKg,
    required this.achievedAt,
  });

  final String exerciseId;
  final double bestWeightKg;
  final double? bestE1rmKg;
  final double bestSetVolumeKg;
  final DateTime? achievedAt;

  factory PersonalRecord.fromJson(Map<String, dynamic> j) => PersonalRecord(
        exerciseId: j['exercise_id'] as String? ?? '',
        bestWeightKg: (j['best_weight_kg'] as num?)?.toDouble() ?? 0,
        bestE1rmKg: (j['best_e1rm_kg'] as num?)?.toDouble(),
        bestSetVolumeKg: (j['best_set_volume_kg'] as num?)?.toDouble() ?? 0,
        achievedAt: DateTime.tryParse('${j['achieved_at']}'),
      );
}

class ProgressData {
  const ProgressData({required this.weeklyVolume, required this.records});
  final List<WeeklyVolume> weeklyVolume;
  final List<PersonalRecord> records;
}

/// A published achievement definition (may or may not be earned).
class Achievement {
  const Achievement({
    required this.code,
    required this.name,
    required this.description,
    required this.category,
  });

  final String code;
  final String name;
  final String description;
  final String category;

  factory Achievement.fromJson(Map<String, dynamic> j) => Achievement(
        code: j['code'] as String? ?? '',
        name: j['name'] as String? ?? '',
        description: j['description'] as String? ?? '',
        category: j['category'] as String? ?? '',
      );
}

class AchievementsData {
  const AchievementsData({required this.earned, required this.available});

  /// `code -> earned_at`.
  final Map<String, DateTime?> earned;
  final List<Achievement> available;
}

/// Typed read access for the Progress tab. Throws [ApiError] on non-2xx.
class ProgressService {
  ProgressService(this._api);

  final RepSenseApi _api;

  /// 12-week consistency + streak. `tz` stays at the server's UTC default:
  /// the device timezone name is not a valid IANA id, so sending it would 422.
  Future<StreakData> fetchStreak({int weeklyTarget = 3}) async {
    final body = await _api.getJson('/v1/streak?target=$weeklyTarget');
    final data = body['data'];
    final j = data is Map ? Map<String, dynamic>.from(data) : const <String, dynamic>{};
    return StreakData(
      weeks: [
        for (final w in (j['weeks'] as List? ?? const []))
          if (w is Map) WeekSummary.fromJson(Map<String, dynamic>.from(w)),
      ],
      streakWeeks: (j['streakWeeks'] as num?)?.toInt() ?? 0,
    );
  }

  Future<ProgressData> fetchProgress({int weeks = 12}) async {
    final body = await _api.getJson('/v1/progress?weeks=$weeks');
    final data = body['data'];
    final j = data is Map ? Map<String, dynamic>.from(data) : const <String, dynamic>{};
    return ProgressData(
      weeklyVolume: [
        for (final w in (j['weekly_volume'] as List? ?? const []))
          if (w is Map) WeeklyVolume.fromJson(Map<String, dynamic>.from(w)),
      ],
      records: [
        for (final r in (j['records'] as List? ?? const []))
          if (r is Map) PersonalRecord.fromJson(Map<String, dynamic>.from(r)),
      ],
    );
  }

  Future<AchievementsData> fetchAchievements() async {
    final body = await _api.getJson('/v1/achievements');
    final data = body['data'];
    final j = data is Map ? Map<String, dynamic>.from(data) : const <String, dynamic>{};
    return AchievementsData(
      earned: {
        for (final e in (j['earned'] as List? ?? const []))
          if (e is Map)
            '${e['code']}': DateTime.tryParse('${e['earned_at']}'),
      },
      available: [
        for (final a in (j['available'] as List? ?? const []))
          if (a is Map) Achievement.fromJson(Map<String, dynamic>.from(a)),
      ],
    );
  }
}
