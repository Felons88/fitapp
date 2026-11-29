/// F39 — wearable provider status + sync transport.
///
/// `GET /v1/wearables/providers` reports the server-side adapter honestly —
/// currently `adapter: 'sandbox'` because Health Connect/HealthKit/Garmin
/// OAuth credentials are pending (orchestrator/blockers.json). The screen
/// renders whatever adapter status the API returns rather than pretending a
/// real OAuth flow exists.
///
/// `POST /v1/wearables/sync` asks the provider for samples. Under the
/// sandbox adapter it authorizes and returns `synced: 0` with an honest
/// note — the caller displays that verbatim.
library;

import '../../core/api/repsense_api.dart';

class WearablesService {
  WearablesService(this._api);

  final RepSenseApi _api;

  Future<WearableProviderStatus?> providerStatus() async {
    final body = await _api.getJson('/v1/wearables/providers');
    final list = (body['data'] as Map<String, dynamic>)['providers'] as List;
    if (list.isEmpty) return null;
    final s = (list.first as Map<String, dynamic>)['status'] as Map<String, dynamic>;
    return WearableProviderStatus(
      adapter: s['adapter'] as String? ?? 'unknown',
      provider: s['provider'] as String? ?? 'unknown',
      note: s['note'] as String? ?? '',
    );
  }

  /// Returns the verbatim API result (`synced`, `adapter`, `note`) — the
  /// screen shows it as-is.
  Future<Map<String, dynamic>> sync() async {
    final res = await _api.postJson('/v1/wearables/sync', {});
    return res['data'] as Map<String, dynamic>;
  }
}

class WearableProviderStatus {
  const WearableProviderStatus({required this.adapter, required this.provider, required this.note});
  final String adapter;
  final String provider;
  final String note;
}
