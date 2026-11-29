/// Value objects describing a GoTrue session — the credential the app holds
/// after sign-in. Dependency-free; shared by the auth client and stores.
library;

/// Authenticated user identity carried inside the GoTrue token response.
class AuthUser {
  const AuthUser({required this.id, required this.email});

  final String id;
  final String email;

  factory AuthUser.fromJson(Map<String, dynamic> j) =>
      AuthUser(id: j['id'] as String? ?? '', email: j['email'] as String? ?? '');

  Map<String, dynamic> toJson() => {'id': id, 'email': email};
}

/// A GoTrue access/refresh token pair with a client-computed expiry instant.
///
/// GoTrue answers token calls with `expires_in` (seconds); we convert to an
/// absolute [expiresAt] at receipt so a persisted session still compares
/// correctly after an app restart.
class AuthSession {
  AuthSession({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
    this.user,
  });

  /// Bearer token sent as `Authorization: Bearer <accessToken>` on API calls.
  final String accessToken;

  /// Long-lived credential exchanged for a new pair via
  /// `POST /token?grant_type=refresh_token`.
  final String refreshToken;

  /// UTC instant after which [accessToken] must no longer be sent.
  final DateTime expiresAt;

  final AuthUser? user;

  /// True when the token is expired — or within [leeway] of expiring — at
  /// [now]. Callers refresh before use so a request never rides a stale token.
  bool isExpiring(DateTime now, Duration leeway) =>
      !expiresAt.isAfter(now.add(leeway));

  /// Builds a session from a GoTrue token response (`POST /token`, `/signup`):
  /// `{access_token, refresh_token, expires_in, user}`.
  factory AuthSession.fromTokenResponse(
    Map<String, dynamic> body, {
    DateTime Function()? clock,
  }) {
    final access = body['access_token'] as String?;
    if (access == null || access.isEmpty) {
      throw const FormatException('token response has no access_token');
    }
    final expiresIn = (body['expires_in'] as num?)?.toInt() ?? 3600;
    final user = body['user'];
    return AuthSession(
      accessToken: access,
      refreshToken: body['refresh_token'] as String? ?? '',
      expiresAt:
          (clock ?? DateTime.now)().toUtc().add(Duration(seconds: expiresIn)),
      user: user is Map
          ? AuthUser.fromJson(Map<String, dynamic>.from(user))
          : null,
    );
  }

  /// Stable persisted format — distinct from the wire token response.
  Map<String, dynamic> toJson() => {
        'access_token': accessToken,
        'refresh_token': refreshToken,
        'expires_at': expiresAt.toIso8601String(),
        'user': user?.toJson(),
      };

  factory AuthSession.fromJson(Map<String, dynamic> j) => AuthSession(
        accessToken: j['access_token'] as String,
        refreshToken: j['refresh_token'] as String? ?? '',
        expiresAt: DateTime.parse(j['expires_at'] as String).toUtc(),
        user: j['user'] is Map
            ? AuthUser.fromJson(Map<String, dynamic>.from(j['user'] as Map))
            : null,
      );
}
