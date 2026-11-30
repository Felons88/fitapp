import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../design/tokens.dart';
import '../../design/widgets.dart';

/// Actionable home for a new member. Scores appear only when real data exists.
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.onStartWorkout});
  final VoidCallback onStartWorkout;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: ListView(
      padding: const EdgeInsets.fromLTRB(Rs.s4, Rs.s4, Rs.s4, Rs.s8),
      children: [
        Row(
          children: [
            const Expanded(child: RsLogo()),
            IconButton(
              tooltip: 'Open settings',
              onPressed: () => context.push('/settings'),
              icon: const Icon(Icons.tune_rounded),
            ),
          ],
        ),
        const SizedBox(height: Rs.s8),
        const Text(
          'YOUR TRAINING SPACE',
          style: TextStyle(
            color: Rs.lime,
            fontSize: 12,
            fontWeight: FontWeight.w800,
            letterSpacing: 2,
          ),
        ),
        const SizedBox(height: Rs.s2),
        Text(
          'Ready to train?',
          style: Theme.of(context).textTheme.headlineLarge
              ?.copyWith(fontWeight: FontWeight.w900, letterSpacing: -1.2),
        ),
        const SizedBox(height: Rs.s2),
        const Text(
          'Start a session, explore a routine, or check in with your recovery.',
          style: TextStyle(color: Rs.textSecondary, height: 1.45),
        ),
        const SizedBox(height: Rs.s6),
        _WorkoutHero(onStartWorkout: onStartWorkout),
        const SizedBox(height: Rs.s6),
        _SectionHeading(
          title: 'Build your rhythm',
          action: 'View calendar',
          onTap: () => context.push('/calendar'),
        ),
        const SizedBox(height: Rs.s3),
        RsCard(
          semanticLabel: 'Weekly consistency. Open calendar to view training days.',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.calendar_month_outlined, color: Rs.lime),
                  SizedBox(width: Rs.s2),
                  Expanded(
                    child: Text(
                      'Weekly consistency',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Rs.s3),
              const Text(
                'Open your calendar to view logged training days.',
                style: TextStyle(color: Rs.textSecondary),
              ),
              const SizedBox(height: Rs.s4),
              Row(
                children: [
                  for (var day = 0; day < 7; day++)
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(right: day == 6 ? 0 : Rs.s2),
                        child: Column(
                          children: [
                            Text(
                              const ['M', 'T', 'W', 'T', 'F', 'S', 'S'][day],
                              style: const TextStyle(
                                color: Rs.textSecondary,
                                fontSize: 12,
                              ),
                            ),
                            const SizedBox(height: Rs.s2),
                            Container(
                              height: 28,
                              width: 28,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(color: Rs.outline, width: 2),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: Rs.s6),
        _SectionHeading(
          title: 'Your toolkit',
          action: 'Explore',
          onTap: () => context.go('/library'),
        ),
        const SizedBox(height: Rs.s3),
        LayoutBuilder(
          builder: (context, constraints) {
            final singleColumn =
                constraints.maxWidth < 350 ||
                MediaQuery.textScalerOf(context).scale(1) > 1.5;
            final width = singleColumn
                ? constraints.maxWidth
                : (constraints.maxWidth - Rs.s3) / 2;
            return Wrap(
              spacing: Rs.s3,
              runSpacing: Rs.s3,
              children: [
                _ToolTile(
                  width: width,
                  icon: Icons.auto_awesome_outlined,
                  title: 'AI Coach',
                  subtitle: 'Talk through your session',
                  onTap: () => context.push('/voice'),
                ),
                _ToolTile(
                  width: width,
                  icon: Icons.restaurant_menu_rounded,
                  title: 'Nutrition',
                  subtitle: 'Meals and hydration',
                  onTap: () => context.push('/nutrition'),
                ),
                _ToolTile(
                  width: width,
                  icon: Icons.monitor_heart_outlined,
                  title: 'Recovery',
                  subtitle: 'Check in and recharge',
                  onTap: () => context.push('/recovery'),
                ),
                _ToolTile(
                  width: width,
                  icon: Icons.view_list_rounded,
                  title: 'Routines',
                  subtitle: 'Plan your next workout',
                  onTap: () => context.push('/routines'),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: Rs.s6),
        RsCard(
          semanticLabel: 'Readiness check-in',
          onTap: () => context.push('/recovery'),
          child: const Row(
            children: [
              Icon(Icons.bolt_rounded, color: Rs.lime, size: 28),
              SizedBox(width: Rs.s3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'How are you feeling?',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                    SizedBox(height: Rs.s1),
                    Text(
                      'Complete a check-in to see readiness.',
                      style: TextStyle(color: Rs.textSecondary, fontSize: 13),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.arrow_forward_ios_rounded,
                color: Rs.textSecondary,
                size: 17,
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _WorkoutHero extends StatelessWidget {
  const _WorkoutHero({required this.onStartWorkout});
  final VoidCallback onStartWorkout;
  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(Rs.rLg),
      border: Border.all(color: Rs.outline),
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF303D2C), Rs.surfaceLow, Rs.bg],
      ),
    ),
    child: Stack(
      children: [
        Positioned(
          right: -34,
          top: -28,
          child: Icon(
            Icons.fitness_center_rounded,
            size: 190,
            color: Rs.lime.withValues(alpha: .08),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(Rs.s5),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.fitness_center_rounded, color: Rs.lime, size: 20),
                  SizedBox(width: Rs.s2),
                  Text(
                    "TODAY'S WORKOUT",
                    style: TextStyle(
                      color: Rs.lime,
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.6,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Rs.s6),
              const Text(
                'Choose your workout',
                style: TextStyle(
                  fontSize: 27,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -.6,
                ),
              ),
              const SizedBox(height: Rs.s2),
              const Text(
                'Start a blank session or choose a routine to make it yours.',
                style: TextStyle(color: Rs.textSecondary, height: 1.45),
              ),
              const SizedBox(height: Rs.s5),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: onStartWorkout,
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: const Text('Start Workout'),
                ),
              ),
              const SizedBox(height: Rs.s2),
              SizedBox(
                width: double.infinity,
                child: TextButton.icon(
                  onPressed: () => context.push('/routines'),
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Choose a routine'),
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({
    required this.title,
    required this.action,
    required this.onTap,
  });
  final String title, action;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(
          title,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
      ),
      TextButton(onPressed: onTap, child: Text(action)),
    ],
  );
}

class _ToolTile extends StatelessWidget {
  const _ToolTile({
    required this.width,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });
  final double width;
  final IconData icon;
  final String title, subtitle;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    child: RsCard(
      onTap: onTap,
      semanticLabel: '$title. $subtitle',
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 114),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: Rs.lime, size: 29),
            const SizedBox(height: Rs.s3),
            Text(
              title,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: Rs.s1),
            Text(
              subtitle,
              style: const TextStyle(color: Rs.textSecondary, fontSize: 12),
            ),
          ],
        ),
      ),
    ),
  );
}
