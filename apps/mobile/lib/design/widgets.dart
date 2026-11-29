import 'package:flutter/material.dart';
import 'tokens.dart';

class RsCard extends StatelessWidget {
  const RsCard({super.key, required this.child, this.highlight = false, this.padding = const EdgeInsets.all(Rs.s4), this.onTap, this.semanticLabel});
  final Widget child;
  final bool highlight;
  final EdgeInsets padding;
  final VoidCallback? onTap;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final box = Ink(
      decoration: BoxDecoration(
        color: Rs.surface.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(Rs.rLg),
        border: Border.all(color: highlight ? Rs.lime : Rs.outline, width: highlight ? 1.5 : 1),
        boxShadow: highlight ? [BoxShadow(color: Rs.lime.withValues(alpha: 0.18), blurRadius: 18)] : null,
      ),
      child: Padding(padding: padding, child: child),
    );
    final tappable = onTap == null ? box : InkWell(borderRadius: BorderRadius.circular(Rs.rLg), onTap: onTap, child: box);
    return Semantics(label: semanticLabel, container: true, child: Material(color: Colors.transparent, child: tappable));
  }
}

class RsLogo extends StatelessWidget {
  const RsLogo({super.key});
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(color: Rs.lime, borderRadius: BorderRadius.circular(Rs.rSm)),
          child: const Icon(Icons.monitor_heart_outlined, color: Rs.onLime),
        ),
        const SizedBox(width: Rs.s3),
        const Text.rich(TextSpan(children: [
          TextSpan(text: 'RepSense ', style: TextStyle(fontWeight: FontWeight.w800, fontStyle: FontStyle.italic, fontSize: 22)),
          TextSpan(text: 'AI', style: TextStyle(fontWeight: FontWeight.w800, fontStyle: FontStyle.italic, fontSize: 22, color: Rs.lime)),
        ])),
      ]);
}

/// Centered spinner shown while a feature service is in flight. Real loading
/// state — never a fake skeleton.
class RsLoading extends StatelessWidget {
  const RsLoading({super.key, this.label = 'Loading'});
  final String label;
  @override
  Widget build(BuildContext context) => Center(
        child: Semantics(
          label: label,
          child: const Padding(
            padding: EdgeInsets.all(Rs.s6),
            child: CircularProgressIndicator(color: Rs.lime),
          ),
        ),
      );
}

/// Failed-load state: the surfaced message plus a retry action that meets the
/// 48dp target via the themed FilledButton.
class RsErrorView extends StatelessWidget {
  const RsErrorView({super.key, required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(Rs.s4),
          child: RsCard(
            semanticLabel: 'Failed to load. $message',
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.cloud_off_outlined, color: Rs.danger, size: 30),
              const SizedBox(height: Rs.s2),
              Text(message, textAlign: TextAlign.center, style: const TextStyle(color: Rs.textSecondary)),
              const SizedBox(height: Rs.s4),
              FilledButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'),
              ),
            ]),
          ),
        ),
      );
}

/// Honest state for capabilities that are not yet available; never a dead button.
class RsUnavailable extends StatelessWidget {
  const RsUnavailable({super.key, required this.icon, required this.title, required this.subtitle});
  final IconData icon;
  final String title, subtitle;
  @override
  Widget build(BuildContext context) => Semantics(
        label: '$title, not yet available. $subtitle',
        excludeSemantics: true,
        child: Opacity(
          opacity: 0.6,
          child: RsCard(child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, color: Rs.lime, size: 30),
            const SizedBox(height: Rs.s2),
            Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
            Text(subtitle, textAlign: TextAlign.center, style: const TextStyle(color: Rs.textSecondary, fontSize: 12)),
          ])),
        ),
      );
}
