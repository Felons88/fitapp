/// F39 — wearable integrations.
///
/// Honesty note: provider OAuth credentials (Health Connect / HealthKit /
/// Garmin) are still pending, so the API's `SandboxWearable` adapter makes
/// no real external calls. When a [WearablesService] is injected this screen
/// renders the adapter status the API actually reports and a Sync button
/// that shows the verbatim `synced` count (zero under sandbox) — no fake
/// OAuth flow, no invented samples. Without a service it renders the same
/// honest pending-credentials cards.
///
/// Sync would import heart-rate, sleep and activity data under the
/// separate, revocable `wearable_sync` consent — nothing is collected
/// without it.
///
/// Pushed from the Progress tab and deep-linkable via `/wearables`.
library;

import 'package:flutter/material.dart';

import '../../design/tokens.dart';
import '../../design/widgets.dart';
import 'wearables_service.dart';

/// A wearable provider the API's sandbox adapter stands in for. Kept as
/// data so the honest card list stays declarative.
class _WearableProvider {
  const _WearableProvider(this.name, this.icon, this.samples);

  final String name;
  final IconData icon;

  /// The sample kinds this provider would supply once credentials exist.
  final List<String> samples;
}

const _providers = [
  _WearableProvider('Health Connect', Icons.monitor_heart_outlined,
      ['heart rate', 'sleep', 'activity']),
  _WearableProvider('Apple HealthKit', Icons.favorite_border,
      ['heart rate', 'sleep', 'HRV']),
  _WearableProvider('Garmin', Icons.watch_outlined,
      ['resting heart rate', 'HRV', 'sleep']),
];

class WearablesScreen extends StatefulWidget {
  const WearablesScreen({super.key, this.service});

  /// Null when unauthenticated — the screen still renders the honest
  /// sandbox cards; status/sync calls are simply unavailable.
  final WearablesService? service;

  @override
  State<WearablesScreen> createState() => _WearablesScreenState();
}

class _WearablesScreenState extends State<WearablesScreen> {
  WearableProviderStatus? _status;
  String? _syncResult;

  @override
  void initState() {
    super.initState();
    widget.service?.providerStatus().then((s) {
      if (mounted) setState(() => _status = s);
    }).catchError((_) {});
  }

  Future<void> _sync() async {
    try {
      final d = await widget.service!.sync();
      if (mounted) setState(() => _syncResult = 'Synced ${d['synced']} sample(s) — adapter: ${d['adapter']}. ${d['note'] ?? ''}');
    } catch (e) {
      if (mounted) setState(() => _syncResult = 'Sync unavailable — $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
          backgroundColor: Rs.bg, title: const Text('Wearables')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(Rs.s4),
          children: [
            const Text(
              'Connect a wearable to import heart-rate, sleep and '
              'activity data into your training log.',
              style: TextStyle(color: Rs.textSecondary, fontSize: 12),
            ),
            const SizedBox(height: Rs.s3),
            for (final p in _providers) ...[
              _ProviderCard(provider: p),
              const SizedBox(height: Rs.s3),
            ],
            if (_status != null)
              Padding(
                padding: const EdgeInsets.only(bottom: Rs.s3),
                child: Text('Server adapter: ${_status!.adapter} (${_status!.provider}). ${_status!.note}',
                    style: const TextStyle(color: Rs.textSecondary, fontSize: 11)),
              ),
            if (widget.service != null)
              TextButton(onPressed: _sync, child: const Text('Sync now')),
            if (_syncResult != null)
              Padding(
                padding: const EdgeInsets.only(bottom: Rs.s3),
                child: Text(_syncResult!, style: const TextStyle(fontSize: 12)),
              ),
            const Text(
              'Wearable sync runs under the separate, revocable '
              "'wearable_sync' consent — nothing is imported without it. "
              'Connections become available when provider credentials '
              'are configured; the current adapters are sandboxed and '
              'make no external calls.',
              style: TextStyle(color: Rs.textSecondary, fontSize: 11),
            ),
            const SizedBox(height: Rs.s6),
          ],
        ),
      ),
    );
  }
}

/// One provider with its honest sandbox status — never a Connect button,
/// because there is no OAuth flow to start in this environment.
class _ProviderCard extends StatelessWidget {
  const _ProviderCard({required this.provider});

  final _WearableProvider provider;

  @override
  Widget build(BuildContext context) {
    return RsCard(
      semanticLabel:
          '${provider.name}: not connected, sandbox adapter, pending provider credentials',
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(provider.icon, color: Rs.lime, size: 28),
        const SizedBox(width: Rs.s3),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(provider.name,
                style: const TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(height: Rs.s1),
            Text('Imports: ${provider.samples.join(', ')}',
                style: const TextStyle(
                    color: Rs.textSecondary, fontSize: 12)),
            const SizedBox(height: Rs.s2),
            Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: Rs.s2, vertical: Rs.s1),
              decoration: BoxDecoration(
                color: Rs.surfaceLow,
                borderRadius: BorderRadius.circular(Rs.rSm),
                border: Border.all(color: Colors.amber),
              ),
              child: const Text(
                'Sandbox — connection pending provider credentials',
                style: TextStyle(color: Colors.amber, fontSize: 11),
              ),
            ),
          ]),
        ),
      ]),
    );
  }
}
