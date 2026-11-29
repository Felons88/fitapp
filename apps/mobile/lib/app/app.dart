import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../design/theme.dart';
import '../design/tokens.dart';
import '../design/widgets.dart';
import '../features/home/home_screen.dart';
import '../features/train/presentation/train_screen.dart';

/// Canonical bottom navigation (design/01-system.md): Home, Train, Explore, Progress, Profile.
const _tabs = [
  (path: '/home', label: 'Home', icon: Icons.home_outlined, selected: Icons.home),
  (path: '/train', label: 'Train', icon: Icons.fitness_center_outlined, selected: Icons.fitness_center),
  (path: '/explore', label: 'Explore', icon: Icons.explore_outlined, selected: Icons.explore),
  (path: '/progress', label: 'Progress', icon: Icons.bar_chart_outlined, selected: Icons.bar_chart),
  (path: '/profile', label: 'Profile', icon: Icons.person_outline, selected: Icons.person),
];

Widget _soon(String title, IconData icon) => SafeArea(
      child: Center(child: Padding(padding: const EdgeInsets.all(Rs.s6), child: RsUnavailable(icon: icon, title: title, subtitle: 'This area is not implemented yet.'))),
    );

GoRouter buildRouter() => GoRouter(
      initialLocation: '/home',
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (context, state, shell) => Scaffold(
            body: shell,
            bottomNavigationBar: NavigationBar(
              selectedIndex: shell.currentIndex,
              onDestinationSelected: (i) => shell.goBranch(i, initialLocation: i == shell.currentIndex),
              destinations: [for (final t in _tabs) NavigationDestination(icon: Icon(t.icon), selectedIcon: Icon(t.selected), label: t.label)],
            ),
          ),
          branches: [
            StatefulShellBranch(routes: [GoRoute(path: '/home', builder: (c, s) => HomeScreen(onStartWorkout: () => c.go('/train')))]),
            StatefulShellBranch(routes: [GoRoute(path: '/train', builder: (c, s) => const TrainScreen())]),
            StatefulShellBranch(routes: [GoRoute(path: '/explore', builder: (c, s) => _soon('Explore', Icons.explore))]),
            StatefulShellBranch(routes: [GoRoute(path: '/progress', builder: (c, s) => _soon('Progress', Icons.bar_chart))]),
            StatefulShellBranch(routes: [GoRoute(path: '/profile', builder: (c, s) => _soon('Profile', Icons.person))]),
          ],
        ),
      ],
    );

class RepSenseApp extends StatelessWidget {
  const RepSenseApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp.router(title: 'RepSense AI', theme: buildTheme(), routerConfig: buildRouter(), debugShowCheckedModeBanner: false);
}
