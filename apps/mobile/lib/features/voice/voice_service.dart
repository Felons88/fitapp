/// F02/F09 — typed access for the conversational voice coach:
/// `POST /v1/voice/session` mints a short-lived client token and
/// `POST /v1/voice/validate-tool` re-validates a parsed model tool call
/// server-side (apps/api/src/routes-voice.ts).
///
/// Honesty note: until realtime voice credentials land (blockers.json B01)
/// the server returns `available=false` with `client_token=null`. This
/// service surfaces that faithfully — it never fakes a connected session.
library;

import '../../core/api/repsense_api.dart';

/// Response of `POST /v1/voice/session` (`wrap` envelope unwrapped).
class VoiceSession {
  const VoiceSession({
    required this.sessionId,
    required this.clientToken,
    required this.expiresAt,
    required this.model,
    required this.sandbox,
    required this.provider,
    required this.available,
  });
  final String sessionId;
  final String? clientToken;
  final String? expiresAt;
  final String? model;
  final bool sandbox;
  final String provider;
  final bool available;

  static VoiceSession fromJson(Map<String, dynamic> j) => VoiceSession(
        sessionId: j['session_id'] as String? ?? '',
        clientToken: j['client_token'] as String?,
        expiresAt: j['expires_at'] as String?,
        model: j['model'] as String?,
        sandbox: j['sandbox'] as bool? ?? false,
        provider: j['provider'] as String? ?? 'sandbox',
        available: j['available'] as bool? ?? false,
      );
}

/// Result of `POST /v1/voice/validate-tool`.
class ToolValidation {
  const ToolValidation({required this.valid, required this.requiresConfirmation});
  final bool valid;
  final bool requiresConfirmation;
}

class VoiceService {
  const VoiceService(this._api);
  final RepSenseApi _api;

  /// Mints a session. Throws [ApiError] 403 `entitlement_required` when the
  /// caller's tier is below Pro.
  Future<VoiceSession> createSession() async {
    final r = await _api.postJson('/v1/voice/session', const {});
    return VoiceSession.fromJson(
        Map<String, dynamic>.from(r['data'] as Map? ?? const {}));
  }

  /// Server mirror of the client tool-call gate (F09). Write tools always
  /// come back `requiresConfirmation=true`.
  Future<ToolValidation> validateToolCall(Map<String, dynamic> call) async {
    final r = await _api.postJson('/v1/voice/validate-tool', call);
    final d = Map<String, dynamic>.from(r['data'] as Map? ?? const {});
    return ToolValidation(
      valid: d['valid'] as bool? ?? false,
      requiresConfirmation: d['requires_confirmation'] as bool? ?? true,
    );
  }
}
