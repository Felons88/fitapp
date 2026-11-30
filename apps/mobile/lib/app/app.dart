import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../core/api/repsense_api.dart';
import '../core/auth/auth.dart';
import '../design/theme.dart';
import '../features/analytics/analytics_screen.dart';
import '../features/analytics/analytics_service.dart';
import '../features/anatomy/anatomy_screen.dart';
import '../features/anatomy/anatomy_service.dart';
import '../features/assessments/assessments_screen.dart';
import '../features/assessments/assessments_service.dart';
import '../features/auth/auth_flow.dart';
import '../features/calendar/calendar_screen.dart';
import '../features/calendar/calendar_service.dart';
import '../features/equipment/equipment_screen.dart';
import '../features/equipment/equipment_service.dart';
import '../features/history/history_service.dart';
import '../features/home/home_screen.dart';
import '../features/journal/journal_screen.dart';
import '../features/journal/journal_service.dart';
import '../features/library/catalog_service.dart';
import '../features/library/library_screen.dart';
import '../features/meals/meals_screen.dart';
import '../features/meals/meals_service.dart';
import '../features/measurements/measurements_screen.dart';
import '../features/measurements/measurements_service.dart';
import '../features/memory/memory_screen.dart';
import '../features/memory/memory_service.dart';
import '../features/nutrition/nutrition_service.dart';
import '../features/offline/pending_workout.dart';
import '../features/offline/sync.dart';
import '../features/photos/compare_screen.dart';
import '../features/photos/photos_screen.dart';
import '../features/photos/photos_service.dart';
import '../features/plans/plans_screen.dart';
import '../features/plans/plans_service.dart';
import '../features/profile/profile_screen.dart';
import '../features/programs/programs_screen.dart';
import '../features/programs/programs_service.dart';
import '../features/progress/streak_screen.dart';
import '../features/records/records_screen.dart';
import '../features/records/records_service.dart';
import '../features/recovery/recovery_screen.dart';
import '../features/recovery/recovery_service.dart';
import '../features/reports/reports_screen.dart';
import '../features/reports/reports_service.dart';
import '../features/progress/progress_screen.dart';
import '../features/progress/progress_service.dart';
import '../features/nutrition/nutrition_screen.dart';
import '../features/history/history_screen.dart';
import '../features/progress/achievements_screen.dart';
import '../features/scan/scan_screen.dart';
import '../features/scan/scan_service.dart';
import '../features/settings/settings_screen.dart';
import '../features/settings/settings_service.dart';
import '../features/social/challenges_screen.dart';
import '../features/social/social_screen.dart';
import '../features/social/social_service.dart';
import '../features/train/presentation/train_screen.dart';
import '../features/videos/videos_screen.dart';
import '../features/videos/videos_service.dart';
import '../features/train/progression_service.dart';
import '../features/train/rest_service.dart';
import '../features/voice/voice_screen.dart';
import '../features/voice/voice_service.dart';
import '../features/wearables/wearables_screen.dart';
import '../features/wearables/wearables_service.dart';
import '../features/routines/routines_screen.dart';
import '../features/routines/routines_service.dart';

/// Canonical bottom navigation (design/01-system.md): Home, Train, Library,
/// Progress, Profile. The design's third tab is "Explore" â€” here it is the
/// exercise Library (the actual browsable catalog); Nutrition and History
/// don't get tabs of their own (five-tab cap) and are pushed as routes from
/// the Progress tab instead â€” see ProgressScreen.
const _tabs = [
  (path: '/home', label: 'Home', icon: Icons.home_outlined, selected: Icons.home),
  (path: '/train', label: 'Train', icon: Icons.fitness_center_outlined, selected: Icons.fitness_center),
  (path: '/library', label: 'Library', icon: Icons.menu_book_outlined, selected: Icons.menu_book),
  (path: '/progress', label: 'Progress', icon: Icons.bar_chart_outlined, selected: Icons.bar_chart),
  (path: '/profile', label: 'Profile', icon: Icons.person_outline, selected: Icons.person),
];

GoRouter buildRouter({
  PendingWorkoutJournal? pendingWorkouts,
  SyncEngine? syncEngine,
  AuthClient? auth,
  RepSenseApi? api,
}) {
  // Typed per-feature services over the shared API client. Null when no api is
  // wired (bare widget-test shells); each screen renders an honest
  // "not connected" state instead of fake data.
  final catalog = api == null ? null : CatalogService(api);
  final history = api == null ? null : HistoryService(api);
  final progress = api == null ? null : ProgressService(api);
  final nutrition = api == null ? null : NutritionService(api);
  final social = api == null ? null : SocialService(api);
  final notifyPrefs = api == null ? null : NotificationPrefsService(api);
  // Photos needs the AuthClient too: RepSenseApi has no DELETE convenience, so
  // the service sends its own authenticated DELETE (see PhotosService docs).
  final photos = api == null ? null : PhotosService(api, auth: auth);
  // Calendar needs it for the same reason: PATCH and DELETE ride the
  // service's own authenticated transport (see CalendarService docs).
  final calendar = api == null ? null : CalendarService(api, auth: auth);
  final analytics = api == null ? null : AnalyticsService(api);
  // Journal needs the AuthClient for the same reason as calendar: PATCH and
  // DELETE ride the service's own authenticated transport (JournalService).
  final journal = api == null ? null : JournalService(api, auth: auth);
  // Coach memory needs it for DELETE only; upserts ride putJson (MemoryService).
  final memory = api == null ? null : MemoryService(api, auth: auth);
  final reports = api == null ? null : ReportsService(api);
  // F14/F15/F28 â€” all GET/POST, so they ride RepSenseApi's authed transport
  // directly (If-Match goes through postJson's headers parameter).
  final anatomy = api == null ? null : AnatomyService(api);
  final equipment = api == null ? null : EquipmentService(api);
  final videos = api == null ? null : VideoReviewService(api);
  final voice = api == null ? null : VoiceService(api);
  final progression = api == null ? null : ProgressionService(api);
  final restCoach = api == null ? null : RestCoachService(api);
  // F31/F32 â€” barcode lookup (live Open Food Facts) + sandbox photo
  // estimate; F34/F35 â€” meal plan + day totals vs targets.
  final scan = api == null ? null : ScanService(api);
  final meals = api == null ? null : MealsService(api);
  // F19 career programs, F16 plan exercise substitutions, F22 records
  // (RecordsService delegates to ProgressService's /v1/progress records).
  final programs = api == null ? null : ProgramsService(api);
  final plans = api == null ? null : PlansService(api);
  final records = api == null ? null : RecordsService(api);
  // F30 assessments + F27 measurements need the AuthClient for DELETE/PATCH
  // (RepSenseApi has no such conveniences — same pattern as JournalService).
  // F37/F38 recovery is GET/POST only. F39 wearables: the API reports the
  // sandbox adapter status honestly (OAuth creds still pending — B10).
  final assessments = api == null ? null : AssessmentsService(api, auth: auth);
  final recovery = api == null ? null : RecoveryService(api);
  final measurements = api == null ? null : MeasurementsService(api, auth: auth);
  final wearables = api == null ? null : WearablesService(api);
  // F12 routine editor needs AuthClient for PATCH/DELETE (same as JournalService).
  final routines = api == null ? null : RoutinesService(api, auth: auth);

  return GoRouter(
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
            StatefulShellBranch(routes: [GoRoute(path: '/train', builder: (c, s) => TrainScreen(pendingWorkouts: pendingWorkouts, syncEngine: syncEngine, progression: progression, restCoach: restCoach))]),
            StatefulShellBranch(routes: [GoRoute(path: '/library', builder: (c, s) => LibraryScreen(service: catalog))]),
            StatefulShellBranch(routes: [GoRoute(path: '/progress', builder: (c, s) => ProgressScreen(service: progress, catalog: catalog, history: history, nutrition: nutrition, social: social, photos: photos, calendar: calendar, analytics: analytics, journal: journal, memory: memory, reports: reports, anatomy: anatomy, equipment: equipment, videos: videos, voice: voice, scan: scan, meals: meals, programs: programs, plans: plans, records: records, assessments: assessments, recovery: recovery, measurements: measurements, wearables: wearables, routines: routines))]),
            StatefulShellBranch(routes: [GoRoute(path: '/profile', builder: (c, s) => ProfileScreen(auth: auth, prefs: notifyPrefs))]),
          ],
        ),
        // Deep-linkable routes (repsense://<path> and https://app.repsense.ai/<path>).
        // These mirror the push routes used inside the shell so a link lands on the
        // same screen a user would reach via in-app navigation.
        GoRoute(path: '/social', builder: (c, s) => SocialScreen(service: social)),
        GoRoute(path: '/challenges', builder: (c, s) => ChallengesScreen(service: social)),
        GoRoute(path: '/achievements', builder: (c, s) => AchievementsScreen(service: progress)),
        GoRoute(path: '/settings', builder: (c, s) => SettingsScreen(service: notifyPrefs, auth: auth)),
        GoRoute(path: '/nutrition', builder: (c, s) => nutrition == null
            ? const Scaffold(body: Center(child: Text('Nutrition requires a signed-in connection')))
            : NutritionScreen(service: nutrition)),
        GoRoute(path: '/history', builder: (c, s) => HistoryScreen(service: history)),
        GoRoute(path: '/photos', builder: (c, s) => PhotosScreen(service: photos)),
        GoRoute(path: '/photos/compare', builder: (c, s) => PhotoCompareScreen(service: photos)),
        GoRoute(path: '/calendar', builder: (c, s) => CalendarScreen(service: calendar)),
        GoRoute(path: '/analytics', builder: (c, s) => AnalyticsScreen(service: analytics, catalog: catalog)),
        GoRoute(path: '/journal', builder: (c, s) => JournalScreen(service: journal)),
        GoRoute(path: '/memory', builder: (c, s) => MemoryScreen(service: memory)),
        GoRoute(path: '/reports', builder: (c, s) => ReportsScreen(service: reports)),
        GoRoute(path: '/anatomy', builder: (c, s) => AnatomyScreen(service: anatomy)),
        GoRoute(path: '/equipment', builder: (c, s) => EquipmentScreen(service: equipment)),
        GoRoute(path: '/videos', builder: (c, s) => VideosScreen(service: videos, catalog: catalog)),
        GoRoute(path: '/voice', builder: (c, s) => VoiceCoachScreen(service: voice)),
        // F31/F32 food scan gets NutritionService too so a barcode hit can be
        // confirmed into today's food log. F34/F35 meal plan is separate â€”
        // the Nutrition screen stays the per-day logger it already is.
        GoRoute(path: '/scan', builder: (c, s) => ScanScreen(service: scan, nutrition: nutrition)),
        GoRoute(path: '/meals', builder: (c, s) => MealsScreen(service: meals)),
        // F19 program catalog + detail; F16 plan list + detail (exercise
        // swaps live inside the plan detail); F22 records; F42 streak detail.
        GoRoute(path: '/programs', builder: (c, s) => ProgramsScreen(service: programs)),
        GoRoute(path: '/programs/:id', builder: (c, s) => ProgramDetailScreen(service: programs, templateId: s.pathParameters['id']!)),
        GoRoute(path: '/plans', builder: (c, s) => PlansScreen(service: plans, catalog: catalog)),
        GoRoute(path: '/plans/:id', builder: (c, s) => PlanDetailScreen(service: plans, planId: s.pathParameters['id']!, catalog: catalog)),
        GoRoute(path: '/records', builder: (c, s) => RecordsScreen(service: records, catalog: catalog)),
        GoRoute(path: '/streak', builder: (c, s) => StreakScreen(service: progress)),
        // F30 fitness assessments; F37/F38 recovery map + check-in (the F40
        // honest card lives inside); F39 wearables (sandbox adapter — status
        // + sync shown verbatim); F27 body measurements.
        GoRoute(path: '/assessments', builder: (c, s) => AssessmentsScreen(service: assessments)),
        GoRoute(path: '/recovery', builder: (c, s) => RecoveryScreen(service: recovery)),
        GoRoute(path: '/wearables', builder: (c, s) => WearablesScreen(service: wearables)),
        GoRoute(path: '/measurements', builder: (c, s) => MeasurementsScreen(service: measurements)),
        GoRoute(path: '/routines', builder: (c, s) => RoutinesScreen(service: routines, catalog: catalog)),
      ],
    );
}

/// App root. When [auth] is provided, the whole UI gates on [AuthClient.changes]:
/// signed out â†’ the auth flow (Welcome â†’ sign in/register/recovery); signed in
/// â†’ the five-tab shell. When [auth] is null the shell renders directly â€”
/// used by widget tests that don't exercise authentication.
class RepSenseApp extends StatefulWidget {
  const RepSenseApp({
    super.key,
    this.auth,
    this.pendingWorkouts,
    this.syncEngine,
    this.api,
  });

  final AuthClient? auth;
  final PendingWorkoutJournal? pendingWorkouts;
  final SyncEngine? syncEngine;

  /// Shared API client feeding the Library/Progress/Nutrition/History
  /// feature services. Optional so bare test shells still mount.
  final RepSenseApi? api;

  @override
  State<RepSenseApp> createState() => _RepSenseAppState();
}

class _RepSenseAppState extends State<RepSenseApp> {
  late final GoRouter _router = buildRouter(
    pendingWorkouts: widget.pendingWorkouts,
    syncEngine: widget.syncEngine,
    auth: widget.auth,
    api: widget.api,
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
