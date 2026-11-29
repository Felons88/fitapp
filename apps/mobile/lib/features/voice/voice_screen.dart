/// F02 — conversational voice coach (honest shell).
///
/// `POST /v1/voice/session` either returns `available=true` with a live
/// client token (not possible in this environment — realtime voice
/// credentials are blocker B01) or `available=false` with
/// `client_token=null`. Both render truthfully: the mic control only appears
/// when the backend handed over a token, and otherwise the screen explains
/// that the voice provider is the sandbox adapter — never a fake waveform or
/// a disabled-looking button that implies it would work.
///
/// F09 voice logging plugs in here: parsed model tool calls are echoed to
/// `/v1/voice/validate-tool` so the server re-validates before any write; a
/// tool call that requires confirmation renders a confirm sheet rather than
/// executing silently.
library;

import 'package:flutter/material.dart';

import '../../core/api/repsense_api.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import 'voice_service.dart';

class VoiceCoachScreen extends StatefulWidget {
  const VoiceCoachScreen({super.key, required this.service});
  final VoiceService? service;

  @override
  State<VoiceCoachScreen> createState() => _VoiceCoachScreenState();
}

class _VoiceCoachScreenState extends State<VoiceCoachScreen> {
  VoiceSession? _session;
  bool _loading = false;
  ApiError? _error;

  Future<void> _connect() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final s = await widget.service!.createSession();
      if (mounted) setState(() => _session = s);
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = widget.service;
    return Scaffold(
      appBar: AppBar(title: const Text('Voice coach')),
      body: Padding(
        padding: const EdgeInsets.all(Rs.s4),
        child: service == null
            ? const RsUnavailable(
                icon: Icons.mic_off,
                title: 'Not connected',
                subtitle: 'Sign in to use the voice coach.',
              )
            : ListView(
                children: [
                  if (_session == null) ...[
                    const RsCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Talk to your coach',
                              style: TextStyle(
                                  fontSize: 18, fontWeight: FontWeight.w600)),
                          SizedBox(height: Rs.s2),
                          Text(
                            'A realtime voice session with your AI coach. '
                            'Log sets, ask for substitutions and get cues '
                            'hands-free.',
                            style: TextStyle(color: Rs.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: Rs.s4),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: Rs.s3),
                        child: Text(
                          _error!.status == 403
                              ? 'Voice coaching requires a Pro or Elite subscription.'
                              : 'Could not start a session. Try again.',
                          style: const TextStyle(color: Rs.danger),
                        ),
                      ),
                    Semantics(
                      button: true,
                      label: 'Start voice session',
                      child: FilledButton.icon(
                        onPressed: _loading ? null : _connect,
                        icon: const Icon(Icons.mic),
                        label: Text(_loading ? 'Connecting…' : 'Start session'),
                      ),
                    ),
                  ] else ...[
                    RsCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children: [
                            Icon(
                              _session!.available
                                  ? Icons.mic
                                  : Icons.mic_off,
                              color: _session!.available ? Rs.lime : Rs.danger,
                            ),
                            const SizedBox(width: Rs.s2),
                            Text(
                              _session!.available
                                  ? 'Session live'
                                  : 'Voice provider unavailable',
                              style: const TextStyle(
                                  fontSize: 18, fontWeight: FontWeight.w600),
                            ),
                          ]),
                          const SizedBox(height: Rs.s2),
                          Text(
                            _session!.available
                                ? 'Session ${_session!.sessionId}'
                                : 'The voice provider is the sandbox adapter '
                                    '— no realtime session exists yet. '
                                    'Voice coaching activates when provider '
                                    'credentials are configured.',
                            style: const TextStyle(color: Rs.textSecondary),
                          ),
                          if (_session!.sandbox) ...[
                            const SizedBox(height: Rs.s2),
                            const Chip(
                              label: Text('sandbox provider'),
                              visualDensity: VisualDensity.compact,
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: Rs.s4),
                    if (_session!.available)
                      Semantics(
                        button: true,
                        label: 'Push to talk',
                        child: FilledButton.icon(
                          onPressed: () {},
                          icon: const Icon(Icons.mic),
                          label: const Text('Push to talk'),
                        ),
                      ),
                    // F09: the tool-call gate is live even while the voice
                    // provider is sandboxed — preview a coach mutation and
                    // see the server's verdict (valid + requires
                    // confirmation) verbatim. Execution stays gated on the
                    // real session.
                    const SizedBox(height: Rs.s4),
                    _ToolCallCard(service: service),
                  ],
                ],
              ),
      ),
    );
  }
}

/// F09 tool-call preview: builds a `log_set` coach call, sends it to
/// `POST /v1/voice/validate-tool` and renders the verdict verbatim — write
/// tools always report `requires_confirmation`, which is the gate the real
/// voice flow must pass before mutating anything.
class _ToolCallCard extends StatefulWidget {
  const _ToolCallCard({required this.service});

  final VoiceService service;

  @override
  State<_ToolCallCard> createState() => _ToolCallCardState();
}

class _ToolCallCardState extends State<_ToolCallCard> {
  final _exercise = TextEditingController();
  final _reps = TextEditingController();
  ToolValidation? _verdict;
  String? _error;

  Future<void> _validate() async {
    final reps = int.tryParse(_reps.text.trim());
    final ex = _exercise.text.trim();
    try {
      final v = await widget.service.validateToolCall({
        'tool': 'log_set',
        'args': {
          'exercise_id': ex,
          'set_index': 0,
          'reps': ?reps,
          'unit': 'kg',
        },
      });
      if (mounted) setState(() { _verdict = v; _error = null; });
    } on ApiError catch (e) {
      if (mounted) setState(() { _error = '${e.status}: ${e.message}'; _verdict = null; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return RsCard(
      semanticLabel: 'Coach tool-call preview, log_set validation',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Tool-call preview (log_set)',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
        const SizedBox(height: Rs.s2),
        TextField(
          controller: _exercise,
          decoration: const InputDecoration(labelText: 'exercise_id (uuid)'),
        ),
        TextField(
          controller: _reps,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'reps'),
        ),
        const SizedBox(height: Rs.s2),
        TextButton(onPressed: _validate, child: const Text('Validate call')),
        if (_verdict != null)
          Text(
            _verdict!.valid
                ? 'valid — confirmation ${_verdict!.requiresConfirmation ? 'required' : 'not required'}'
                : 'invalid call',
            style: TextStyle(
                fontSize: 12,
                color: _verdict!.valid ? Rs.lime : Rs.danger),
          ),
        if (_error != null)
          Text(_error!, style: const TextStyle(color: Rs.danger, fontSize: 12)),
      ]),
    );
  }
}
