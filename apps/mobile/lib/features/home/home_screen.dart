import 'package:flutter/material.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';

/// Home per design/04-home.md: a brand-new user sees honest empty states, never fabricated scores.
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.onStartWorkout});
  final VoidCallback onStartWorkout;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ListView(padding: const EdgeInsets.all(Rs.s4), children: [
        const RsLogo(),
        const SizedBox(height: Rs.s6),
        const Text('Ready to train?', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800)),
        const SizedBox(height: Rs.s4),
        RsCard(
          semanticLabel: 'Start a workout',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text("Today's Workout", style: TextStyle(color: Rs.textSecondary)),
            const SizedBox(height: Rs.s1),
            const Text('No plan yet', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
            const Text('Build a routine or start a blank session.', style: TextStyle(color: Rs.textSecondary)),
            const SizedBox(height: Rs.s4),
            FilledButton.icon(onPressed: onStartWorkout, icon: const Icon(Icons.play_arrow), label: const Text('Start Workout')),
          ]),
        ),
        const SizedBox(height: Rs.s3),
        const Row(children: [
          Expanded(child: _Empty(icon: Icons.bolt, title: 'Readiness', body: 'Complete a check-in to see readiness.')),
          SizedBox(width: Rs.s3),
          Expanded(child: _Empty(icon: Icons.calendar_month_outlined, title: 'Consistency', body: 'Log a workout to start your week.')),
        ]),
        const SizedBox(height: Rs.s3),
        const Row(children: [
          Expanded(child: RsUnavailable(icon: Icons.photo_camera_outlined, title: 'Live Coach', subtitle: 'After validation')),
          SizedBox(width: Rs.s2),
          Expanded(child: RsUnavailable(icon: Icons.restaurant, title: 'Nutrition', subtitle: 'Coming soon')),
          SizedBox(width: Rs.s2),
          Expanded(child: RsUnavailable(icon: Icons.bar_chart, title: 'Recovery', subtitle: 'Coming soon')),
        ]),
      ]),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.icon, required this.title, required this.body});
  final IconData icon;
  final String title, body;
  @override
  Widget build(BuildContext context) => RsCard(
        semanticLabel: '$title. $body',
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Icon(icon, color: Rs.lime, size: 20), const SizedBox(width: Rs.s2), Text(title, style: const TextStyle(fontWeight: FontWeight.w700))]),
          const SizedBox(height: Rs.s2),
          Text(body, style: const TextStyle(color: Rs.textSecondary, fontSize: 13)),
        ]),
      );
}
