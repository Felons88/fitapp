import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../core/auth/auth.dart';
import '../design/theme.dart';
import '../design/tokens.dart';
import '../design/widgets.dart';
import '../features/auth/auth_flow.dart';
import '../features/home/home_screen.dart';
import '../features/offline/pending_workout.dart';
import '../features/offline/sync.dart';
import '../features/profile/profile_screen.dart';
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

GoRouter buildRouter({
  PendingWorkoutJournal? pendingWorkouts,
  SyncEngine? syncEngine,
  AuthClient? auth,
}) => GoRouter(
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
            StatefulShellBranch(routes: [GoRoute(path: '/train', builder: (c, s) => TrainScreen(pendingWorkouts: pendingWorkouts, syncEngine: syncEngine))]),
            StatefulShellBranch(routes: [GoRoute(path: '/explore', builder: (c, s) => _soon('Explore', Icons.explore))]),
            StatefulShellBranch(routes: [GoRoute(path: '/progress', builder: (c, s) => _soon('Progress', Icons.bar_chart))]),
            StatefulShellBranch(routes: [GoRoute(path: '/profile', builder: (c, s) => ProfileScreen(auth: auth))]),
          ],
        ),
      ],
    );

/// App root. When [auth] is provided, the whole UI gates on [AuthClient.changes]:
/// signed out → the auth flow (Welcome → sign in/register/recovery); signed in
/// → the five-tab shell. When [auth] is null the shell renders directly —
/// used by widget tests that don't exercise authentication.
class RepSenseApp extends StatefulWidget {
  const RepSenseApp({
    super.key,
    this.auth,
    this.pendingWorkouts,
    this.syncEngine,
  });

  final AuthClient? auth;
  final PendingWorkoutJournal? pendingWorkouts;
  final SyncEngine? syncEngine;

  @override
  State<RepSenseApp> createState() => _RepSenseAppState();
}

class _RepSenseAppState extends State<RepSenseApp> {
  late final GoRouter _router = buildRouter(
    pendingWorkouts: widget.pendingWorkouts,
    syncEngine: widget.syncEngine,
    auth: widget.auth,
  );
  StreamSubscription<AuthState>? _sub;

  @override
  void initState() {
    super.initState();
    final auth = widget.auth;
    final engine = widget.syncEngine;
    if (auth != null && engine != null) {
      // Connectivity-agnostic catch-up: on every sign-in, drain whatever the
      // journal persisted while offline.
      _sub = auth.changes.listen((s) {
        if (s.isSignedIn) unawaited(engine.drain());
      });
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final auth = widget.auth;
    if (auth == null) return _shellApp();
    return StreamBuilder<AuthState>(
      stream: auth.changes,
      initialData: auth.state,
      builder: (context, snapshot) => snapshot.data?.isSignedIn == true
          ? _shellApp()
          : _authApp(auth),
    );
  }

  Widget _shellApp() => MaterialApp.router(
        title: 'RepSense AI',
        theme: buildTheme(),
        routerConfig: _router,
        debugShowCheckedModeBanner: false,
      );

  Widget _authApp(AuthClient auth) => MaterialApp(
        title: 'RepSense AI',
        theme: buildTheme(),
        home: AuthFlowScreen(auth: auth),
        debugShowCheckedModeBanner: false,
      );
}
