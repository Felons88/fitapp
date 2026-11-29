/// F17 — coach suggestion card on the Train screen.
///
/// 'Get suggestion' POSTs `/v1/progression/suggest` for the active exercise
/// (with an optional 'I felt pain' flag — which always suppresses increases
/// server-side). The result renders verbatim: action chip, suggested weight,
/// the engine's [reason], confidence and the mandatory advisory disclaimer.
/// It is never applied to the draft — the user changes weight themselves.
library;

import 'package:flutter/material.dart';

import '../../../design/tokens.dart';
import '../../../design/widgets.dart';
import '../progression_service.dart';

class CoachSuggestionCard extends StatefulWidget {
  const CoachSuggestionCard({super.key, required this.service, required this.exerciseId});
  final ProgressionService? service;
  final String exerciseId;

  @override
  State<CoachSuggestionCard> createState() => _CoachSuggestionCardState();
}

class _CoachSuggestionCardState extends State<CoachSuggestionCard> {
  ProgressionSuggestion? _suggestion;
  bool _pain = false;
  bool _loading = false;
  String? _error;

  Future<void> _ask() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final s = await widget.service!.suggest(
          exerciseId: widget.exerciseId, painReported: _pain);
      if (mounted) setState(() => _suggestion = s);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not get a suggestion. Try again.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = widget.service;
    if (service == null) return const SizedBox.shrink();
    final s = _suggestion;
    return RsCard(
      semanticLabel: 'Coach progression suggestion',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Expanded(
            child: Text('Coach suggestion',
                style: TextStyle(fontWeight: FontWeight.w700)),
          ),
          Row(children: [
            const Text('I felt pain',
                style: TextStyle(color: Rs.textSecondary, fontSize: 12)),
            Semantics(
              label: 'I felt pain',
              child: Checkbox(
                value: _pain,
                onChanged: (v) => setState(() => _pain = v ?? false),
              ),
            ),
          ]),
        ]),
        if (s != null) ...[
          const SizedBox(height: Rs.s2),
          Row(children: [
            Chip(
              label: Text(s.action.replaceAll('_', ' ')),
              visualDensity: VisualDensity.compact,
              backgroundColor: switch (s.action) {
                'increase' => Rs.lime,
                'decrease' => Rs.danger,
                _ => Rs.surfaceLow,
              },
              labelStyle: TextStyle(
                  color: s.action == 'increase' ? Rs.onLime : Rs.text),
            ),
            if (s.weightKg != null) ...[
              const SizedBox(width: Rs.s2),
              Text('${s.weightKg} kg',
                  style: const TextStyle(fontWeight: FontWeight.w800)),
            ],
            const Spacer(),
            Text('${s.confidence} confidence',
                style: const TextStyle(color: Rs.textSecondary, fontSize: 12)),
          ]),
          const SizedBox(height: Rs.s2),
          Text(s.reason, style: const TextStyle(color: Rs.textSecondary)),
          const SizedBox(height: Rs.s2),
          Text(s.disclaimer,
              style: const TextStyle(color: Rs.textSecondary, fontSize: 12, fontStyle: FontStyle.italic)),
        ],
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: Rs.s2),
            child: Text(_error!, style: const TextStyle(color: Rs.danger)),
          ),
        const SizedBox(height: Rs.s2),
        Align(
          alignment: Alignment.centerRight,
          child: Semantics(
            button: true,
            label: 'Get coach suggestion',
            child: TextButton.icon(
              onPressed: _loading ? null : _ask,
              icon: const Icon(Icons.psychology_outlined),
              label: Text(_loading ? 'Asking…' : (s == null ? 'Get suggestion' : 'Ask again')),
            ),
          ),
        ),
      ]),
    );
  }
}
