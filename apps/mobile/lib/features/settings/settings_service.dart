/// Typed access for `GET/PUT /v1/notifications/preferences`,
/// `POST /v1/notifications/devices` and `GET /v1/notifications`.
///
/// Preferences are a full-replace resource guarded by optimistic concurrency:
/// [savePreferences] sends `If-Match: "<version>"` (quoted integer per
/// ADR-0001); a stale version throws [ApiError] with status 409 and the
/// server's authoritative `current` on [ApiError.conflictCurrent] — the screen
/// offers "reload latest" from that payload.
library;

import '../../core/api/repsense_api.dart';

/// The nine notification categories, in stable display order — mirrors
/// `NotificationCategories` in packages/contracts/src/notifications.ts.
const kNotificationCategories = <(String, String)>[
  ('workout_reminders', 'Workout reminders'),
  ('recovery_reminders', 'Recovery reminders'),
  ('hydration_reminders', 'Hydration reminders'),
  ('weekly_report', 'Weekly report'),
  ('prs', 'Personal records'),
  ('achievements', 'Achievements'),
  ('challenge_updates', 'Challenge updates'),
  ('friend_activity', 'Friend activity'),
  ('security', 'Security alerts'),
];

/// `HH:MM` 24h quiet-hours window (`null` = no quiet hours).
class QuietHours {
  const QuietHours({required this.start, required this.end});

  final String start;
  final String end;

  factory QuietHours.fromJson(Map<String, dynamic> j) => QuietHours(
        start: j['start'] as String? ?? '22:00',
        end: j['end'] as String? ?? '07:00',
      );

  Map<String, dynamic> toJson() => {'start': start, 'end': end};
}

/// The full preferences row — every field round-trips on PUT.
class NotificationPreferences {
  const NotificationPreferences({
    required this.categories,
    required this.quietHours,
    required this.timezone,
    required this.pushEnabled,
    required this.version,
  });

  /// `category -> enabled` for all nine keys.
  final Map<String, bool> categories;
  final QuietHours? quietHours;
  final String timezone;
  final bool pushEnabled;

  /// Row version for the `If-Match` header. 0 means "no row stored yet —
  /// server defaults"; PUT with `"0"` creates the row.
  final int version;

  NotificationPreferences copy({
    Map<String, bool>? categories,
    QuietHours? Function()? quietHours,
    String? timezone,
    bool? pushEnabled,
    int? version,
  }) =>
      NotificationPreferences(
        categories: categories ?? this.categories,
        quietHours:
            quietHours != null ? quietHours() : this.quietHours,
        timezone: timezone ?? this.timezone,
        pushEnabled: pushEnabled ?? this.pushEnabled,
        version: version ?? this.version,
      );

  factory NotificationPreferences.fromJson(Map<String, dynamic> j) {
    final cats = <String, bool>{
      for (final (key, _) in kNotificationCategories) key: true,
    };
    final raw = j['categories'];
    if (raw is Map) {
      raw.forEach((k, v) {
        if (cats.containsKey('$k')) cats['$k'] = v == true;
      });
    }
    final quiet = j['quiet_hours'];
    return NotificationPreferences(
      categories: cats,
      quietHours: quiet is Map
          ? QuietHours.fromJson(Map<String, dynamic>.from(quiet))
          : null,
      timezone: j['timezone'] as String? ?? 'UTC',
      pushEnabled: j['push_enabled'] as bool? ?? true,
      version: (j['version'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'categories': {for (final (k, _) in kNotificationCategories) k: categories[k] ?? true},
        'quiet_hours': quietHours?.toJson(),
        'timezone': timezone,
        'push_enabled': pushEnabled,
      };
}

/// Typed read/write for notification preferences. Throws [ApiError] on
/// non-2xx; on 409 inspect [ApiError.conflictCurrent] (the server's `current`
/// preference row including its newer `version`).
class NotificationPrefsService {
  NotificationPrefsService(this._api);

  final RepSenseApi _api;

  Future<NotificationPreferences> fetchPreferences() async {
    final body = await _api.getJson('/v1/notifications/preferences');
    final j = body['data'] is Map
        ? Map<String, dynamic>.from(body['data'] as Map)
        : const <String, dynamic>{};
    return NotificationPreferences.fromJson(j);
  }

  /// Full replace guarded by `If-Match: "<version>"`.
  Future<NotificationPreferences> savePreferences(
      NotificationPreferences prefs) async {
    final body = await _api.putJson(
      '/v1/notifications/preferences',
      prefs.toJson(),
      headers: {'If-Match': '"${prefs.version}"'},
    );
    final j = body['data'] is Map
        ? Map<String, dynamic>.from(body['data'] as Map)
        : const <String, dynamic>{};
    return NotificationPreferences.fromJson(j);
  }

  /// Registers a push device token. Only `platform: 'fcm'` is used today —
  /// no APNs/web push provider is wired in this build.
  Future<void> registerDevice(String token) async {
    await _api.postJson('/v1/notifications/devices',
        {'platform': 'fcm', 'token': token});
  }
}
