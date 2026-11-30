/// Progress tab — streak grid (`/v1/streak`), personal records and weekly
/// volume (`/v1/progress`), achievements (`/v1/achievements`).
///
/// Nav note: the design caps the shell at five tabs (design/01-system.md), so
/// Nutrition and Workout history are pushed as full-screen routes from the
/// cards at the top of this tab instead of becoming tab #6/#7.
library;

import 'package:flutter/material.dart';

import '../../core/api/repsense_api.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import '../analytics/analytics_screen.dart';
import '../analytics/analytics_service.dart';
import '../anatomy/anatomy_screen.dart';
import '../anatomy/anatomy_service.dart';
import '../assessments/assessments_screen.dart';
import '../assessments/assessments_service.dart';
import '../calendar/calendar_screen.dart';
import '../calendar/calendar_service.dart';
import '../equipment/equipment_screen.dart';
import '../equipment/equipment_service.dart';
import '../history/history_screen.dart';
import '../history/history_service.dart';
import '../journal/journal_screen.dart';
import '../journal/journal_service.dart';
import '../library/catalog_service.dart';
import '../meals/meals_screen.dart';
import '../meals/meals_service.dart';
import '../measurements/measurements_screen.dart';
import '../measurements/measurements_service.dart';
import '../memory/memory_screen.dart';
import '../memory/memory_service.dart';
import '../nutrition/nutrition_screen.dart';
import '../nutrition/nutrition_service.dart';
import '../photos/photos_screen.dart';
import '../photos/photos_service.dart';
import '../plans/plans_screen.dart';
import '../plans/plans_service.dart';
import '../programs/programs_screen.dart';
import '../programs/programs_service.dart';
import '../records/records_screen.dart';
import '../records/records_service.dart';
import '../recovery/recovery_screen.dart';
import '../recovery/recovery_service.dart';
import '../reports/reports_screen.dart';
import '../reports/reports_service.dart';
import '../scan/scan_screen.dart';
import '../scan/scan_service.dart';
import '../social/social_screen.dart';
import '../social/social_service.dart';
import '../videos/videos_screen.dart';
import '../videos/videos_service.dart';
import '../voice/voice_screen.dart';
import '../voice/voice_service.dart';
import '../wearables/wearables_screen.dart';
import '../routines/routines_screen.dart';
import '../routines/routines_service.dart';
import '../wearables/wearables_service.dart';
import 'achievements_screen.dart';
import 'progress_service.dart';
import 'streak_screen.dart';

/// Bundle of everything the screen loads in one go.
class _ProgressBundle {
  const _ProgressBundle({
    required this.streak,
    required this.progress,
    required this.achievements,
    required this.exerciseNames,
  });
  final StreakData streak;
  final ProgressData progress;
  final AchievementsData achievements;
  final Map<String, String> exerciseNames;
}

class ProgressScreen extends StatefulWidget {
  const ProgressScreen({
    super.key,
    this.service,
    this.catalog,
    this.history,
    this.nutrition,
    this.social,
    this.photos,
    this.calendar,
    this.analytics,
    this.journal,
    this.memory,
    this.reports,
    this.anatomy,
    this.equipment,
    this.videos,
    this.voice,
    this.scan,
    this.meals,
    this.programs,
    this.plans,
    this.records,
    this.assessments,
    this.recovery,
    this.measurements,
    this.wearables,
    this.routines,
  });

  /// Null only when no [RepSenseApi] was wired; renders "not connected".
  final ProgressService? service;
  final CatalogService? catalog;
  final HistoryService? history;
  final NutritionService? nutrition;

  /// Feeds the pushed Social route; null in bare test shells.
  final SocialService? social;

  /// Feeds the pushed Progress photos route (F25); null in bare test shells.
  final PhotosService? photos;

  /// Feeds the pushed Workout calendar route (F18); null in bare test shells.
  final CalendarService? calendar;

  /// Feeds the pushed Strength & volume route (F23/F24); null in bare test
  /// shells.
  final AnalyticsService? analytics;

  /// Feeds the pushed Journal route (F45); null in bare test shells.
  final JournalService? journal;

  /// Feeds the pushed Coach memory route (F10); null in bare test shells.
  final MemoryService? memory;

  /// Feeds the pushed Weekly report route (F29); null in bare test shells.
  final ReportsService? reports;

  /// Feeds the pushed Muscle map route (F14); null in bare test shells.
  final AnatomyService? anatomy;

  /// Feeds the pushed Equipment scan route (F15); null in bare test shells.
  final EquipmentService? equipment;

  /// Feeds the pushed Video review route (F28); null in bare test shells.
  final VideoReviewService? videos;
  final VoiceService? voice;

  /// Feeds the pushed Food scan route (F31/F32); null in bare test shells.
  final ScanService? scan;

  /// Feeds the pushed Meal plan route (F34/F35); null in bare test shells.
  final MealsService? meals;

  /// Feeds the pushed Programs route (F19); null in bare test shells.
  final ProgramsService? programs;

  /// Feeds the pushed Plans route (F16 substitutions); null in bare test
  /// shells.
  final PlansService? plans;

  /// Feeds the pushed Records route (F22); null in bare test shells.
  final RecordsService? records;

  /// Feeds the pushed Assessments route (F30); null in bare test shells.
  final AssessmentsService? assessments;

  /// Feeds the pushed Recovery route (F37/F38); null in bare test shells.
  final RecoveryService? recovery;

  /// Feeds the pushed Measurements route (F27); null in bare test shells.
  final MeasurementsService? measurements;

  /// F39 wearables — the API honestly reports the sandbox adapter
  /// (OAuth creds pending, B10); the screen renders that status verbatim.
  final WearablesService? wearables;

  /// F12 routine editor — null in bare test shells.
  final RoutinesService? routines;

  @override
  State<ProgressScreen> createState() => _ProgressScreenState();
}

class _ProgressScreenState extends State<ProgressScreen> {
  _ProgressBundle? _data;
  String? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final service = widget.service;
    if (service == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        service.fetchStreak(),
        service.fetchProgress(),
        service.fetchAchievements(),
      ]);
      var names = const <String, String>{};
      final catalog = widget.catalog;
      if (catalog != null) {
        try {
          names = {for (final e in await catalog.fetchExercises()) e.id: e.name};
        } catch (_) {
          // Exercise names are cosmetic for records — fall back to ids.
        }
      }
      if (!mounted) return;
      setState(() {
        _data = _ProgressBundle(
          streak: results[0] as StreakData,
          progress: results[1] as ProgressData,
          achievements: results[2] as AchievementsData,
          exerciseNames: names,
        );
        _loading = false;
      });
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  void _openNutrition() {
    final service = widget.nutrition;
    if (service == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => NutritionScreen(service: service)));
  }

  void _openHistory() {
    final service = widget.history;
    if (service == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) =>
            HistoryScreen(service: service, catalog: widget.catalog)));
  }

  // Social and the full-screen achievements grid ride the same pushed-route
  // pattern as Nutrition/History — the five-tab cap leaves no room for them.
  void _openSocial() {
    final service = widget.social;
    if (service == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => SocialScreen(service: service)));
  }

  void _openAchievements() {
    final service = widget.service;
    if (service == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => AchievementsScreen(service: service)));
  }

  void _openPhotos() {
    final service = widget.photos;
    if (service == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => PhotosScreen(service: service)));
  }

  void _openCalendar() {
    final service = widget.calendar;
    if (service == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => CalendarScreen(service: service)));
  }

  void _openAnalytics() {
    final service = widget.analytics;
    if (service == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) =>
            AnalyticsScreen(service: service, catalog: widget.catalog)));
  }

  void _openJournal() {
    final service = widget.journal;
    if (service == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => JournalScreen(service: service)));
  }

  void _openMemory() {
    final service = widget.memory;
    if (service == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => MemoryScreen(service: service)));
  }

  void _openReports() {
    final service = widget.reports;
    if (service == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => ReportsScreen(service: service)));
  }

  void _openAnatomy() {
    final service = widget.anatomy;
    if (service == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => AnatomyScreen(service: service)));
  }

  void _openEquipment() {
    final service = widget.equipment;
    if (service == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => EquipmentScreen(service: service)));
  }

  void _openVideos() {
    final service = widget.videos;
    if (service == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => VideosScreen(service: service, catalog: widget.catalog)));
  }

  void _openVoice() {
    final service = widget.voice;
    if (service == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => VoiceCoachScreen(service: service)));
  }

  void _openScan() {
    final service = widget.scan;
    if (service == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) =>
            ScanScreen(service: service, nutrition: widget.nutrition)));
  }

  void _openMeals() {
    final service = widget.meals;
    if (service == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => MealsScreen(service: service)));
  }

  // F19/F16/F22/F42 ride the same pushed-route pattern: the five-tab cap
  // leaves no room for them either.
  void _openPrograms() {
    final service = widget.programs;
    if (service == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => ProgramsScreen(service: service)));
  }

  void _openPlans() {
    final service = widget.plans;
    if (service == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) =>
            PlansScreen(service: service, catalog: widget.catalog)));
  }

  void _openRecords() {
    final service = widget.records;
    if (service == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) =>
            RecordsScreen(service: service, catalog: widget.catalog)));
  }

  void _openStreak() {
    final service = widget.service;
    if (service == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => StreakScreen(service: service)));
  }

  // F30/F27/F37/F38/F39 ride the same pushed-route pattern. The wearables
  // screen now has real endpoints (sandbox adapter) — status shown verbatim
  // renders honest sandbox status unconditionally.
  void _openAssessments() {
    final service = widget.assessments;
    if (service == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => AssessmentsScreen(service: service)));
  }

  void _openMeasurements() {
    final service = widget.measurements;
    if (service == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => MeasurementsScreen(service: service)));
  }

  void _openRecovery() {
    final service = widget.recovery;
    if (service == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => RecoveryScreen(service: service)));
  }

  void _openWearables() {
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => WearablesScreen(service: widget.wearables)));
  }

  void _openRoutines() {
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => RoutinesScreen(
            service: widget.routines, catalog: widget.catalog)));
  }

  @override
  Widget build(BuildContext context) {
    if (widget.service == null) {
      return const SafeArea(
        child: Center(
          child: RsUnavailable(
            icon: Icons.cloud_off_outlined,
            title: 'Progress not connected',
            subtitle: 'No API client is configured for this session.',
          ),
        ),
      );
    }
    if (_loading && _data == null) {
      return const SafeArea(child: RsLoading(label: 'Loading progress'));
    }
    if (_error != null && _data == null) {
      return SafeArea(child: RsErrorView(message: _error!, onRetry: _load));
    }
    final data = _data;
    if (data == null) return const SizedBox.shrink();

    return SafeArea(
      child: RefreshIndicator(
        color: Rs.lime,
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.all(Rs.s4), children: [
          const Text('Progress',
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
          const SizedBox(height: Rs.s4),
          Row(children: [
            if (widget.nutrition != null)
              Expanded(
                child: _NavCard(
                  icon: Icons.restaurant,
                  label: 'Nutrition',
                  onTap: _openNutrition,
                ),
              ),
            if (widget.nutrition != null && widget.history != null)
              const SizedBox(width: Rs.s3),
            if (widget.history != null)
              Expanded(
                child: _NavCard(
                  icon: Icons.history,
                  label: 'History',
                  onTap: _openHistory,
                ),
              ),
          ]),
          if (widget.scan != null || widget.meals != null)
            Row(children: [
              if (widget.scan != null)
                Expanded(
                  child: _NavCard(
                    icon: Icons.qr_code_scanner_outlined,
                    label: 'Food scan',
                    onTap: _openScan,
                  ),
                ),
              if (widget.scan != null && widget.meals != null)
                const SizedBox(width: Rs.s3),
              if (widget.meals != null)
                Expanded(
                  child: _NavCard(
                    icon: Icons.restaurant_menu_outlined,
                    label: 'Meal plan',
                    onTap: _openMeals,
                  ),
                ),
            ]),
          if (widget.programs != null || widget.plans != null)
            Row(children: [
              if (widget.programs != null)
                Expanded(
                  child: _NavCard(
                    icon: Icons.military_tech_outlined,
                    label: 'Programs',
                    onTap: _openPrograms,
                  ),
                ),
              if (widget.programs != null && widget.plans != null)
                const SizedBox(width: Rs.s3),
              if (widget.plans != null)
                Expanded(
                  child: _NavCard(
                    icon: Icons.calendar_view_week_outlined,
                    label: 'Plans',
                    onTap: _openPlans,
                  ),
                ),
            ]),
          if (widget.records != null || widget.service != null)
            Row(children: [
              if (widget.records != null)
                Expanded(
                  child: _NavCard(
                    icon: Icons.emoji_events_outlined,
                    label: 'Records',
                    onTap: _openRecords,
                  ),
                ),
              if (widget.records != null && widget.service != null)
                const SizedBox(width: Rs.s3),
              if (widget.service != null)
                Expanded(
                  child: _NavCard(
                    icon: Icons.local_fire_department_outlined,
                    label: 'Streak',
                    onTap: _openStreak,
                  ),
                ),
            ]),
          // F30 + F27: benchmark assessments and body measurements group
          // with the other body-metric cards above.
          if (widget.assessments != null || widget.measurements != null)
            Row(children: [
              if (widget.assessments != null)
                Expanded(
                  child: _NavCard(
                    icon: Icons.fact_check_outlined,
                    label: 'Assessments',
                    onTap: _openAssessments,
                  ),
                ),
              if (widget.assessments != null && widget.measurements != null)
                const SizedBox(width: Rs.s3),
              if (widget.measurements != null)
                Expanded(
                  child: _NavCard(
                    icon: Icons.straighten_outlined,
                    label: 'Measurements',
                    onTap: _openMeasurements,
                  ),
                ),
            ]),
          // F37/F38 + F39: recovery map/check-in and wearable connections.
          // The Wearables card always renders — the screen is honest
          // sandbox status and needs no service.
          if (widget.recovery != null || widget.service != null)
            Row(children: [
              if (widget.recovery != null)
                Expanded(
                  child: _NavCard(
                    icon: Icons.battery_charging_full_outlined,
                    label: 'Recovery',
                    onTap: _openRecovery,
                  ),
                ),
              if (widget.recovery != null)
                const SizedBox(width: Rs.s3),
              Expanded(
                child: _NavCard(
                  icon: Icons.watch_outlined,
                  label: 'Wearables',
                  onTap: _openWearables,
                ),
              ),
            ]),
          if (widget.social != null || widget.service != null)
            Row(children: [
              Expanded(
                child: _NavCard(
                  icon: Icons.fitness_center,
                  label: 'Routines',
                  onTap: _openRoutines,
                ),
              ),
              if (widget.social != null)
                const SizedBox(width: Rs.s3),
              if (widget.social != null)
                Expanded(
                  child: _NavCard(
                    icon: Icons.group_outlined,
                    label: 'Social',
                    onTap: _openSocial,
                  ),
                ),
              if (widget.social != null && widget.service != null)
                const SizedBox(width: Rs.s3),
              if (widget.service != null)
                Expanded(
                  child: _NavCard(
                    icon: Icons.emoji_events_outlined,
                    label: 'Achievements',
                    onTap: _openAchievements,
                  ),
                ),
            ]),
          if (widget.photos != null)
            Row(children: [
              Expanded(
                child: _NavCard(
                  icon: Icons.photo_library_outlined,
                  label: 'Progress photos',
                  onTap: _openPhotos,
                ),
              ),
            ]),
          if (widget.calendar != null || widget.analytics != null)
            Row(children: [
              if (widget.calendar != null)
                Expanded(
                  child: _NavCard(
                    icon: Icons.calendar_month_outlined,
                    label: 'Calendar',
                    onTap: _openCalendar,
                  ),
                ),
              if (widget.calendar != null && widget.analytics != null)
                const SizedBox(width: Rs.s3),
              if (widget.analytics != null)
                Expanded(
                  child: _NavCard(
                    icon: Icons.insights_outlined,
                    label: 'Analytics',
                    onTap: _openAnalytics,
                  ),
                ),
            ]),
          if (widget.journal != null || widget.memory != null)
            Row(children: [
              if (widget.journal != null)
                Expanded(
                  child: _NavCard(
                    icon: Icons.edit_note_outlined,
                    label: 'Journal',
                    onTap: _openJournal,
                  ),
                ),
              if (widget.journal != null && widget.memory != null)
                const SizedBox(width: Rs.s3),
              if (widget.memory != null)
                Expanded(
                  child: _NavCard(
                    icon: Icons.psychology_outlined,
                    label: 'Coach memory',
                    onTap: _openMemory,
                  ),
                ),
            ]),
          if (widget.reports != null)
            Row(children: [
              Expanded(
                child: _NavCard(
                  icon: Icons.summarize_outlined,
                  label: 'Weekly report',
                  onTap: _openReports,
                ),
              ),
            ]),
          if (widget.anatomy != null || widget.equipment != null)
            Row(children: [
              if (widget.anatomy != null)
                Expanded(
                  child: _NavCard(
                    icon: Icons.accessibility_new_outlined,
                    label: 'Muscle map',
                    onTap: _openAnatomy,
                  ),
                ),
              if (widget.anatomy != null && widget.equipment != null)
                const SizedBox(width: Rs.s3),
              if (widget.equipment != null)
                Expanded(
                  child: _NavCard(
                    icon: Icons.photo_camera_outlined,
                    label: 'Equipment',
                    onTap: _openEquipment,
                  ),
                ),
            ]),
          if (widget.videos != null)
            Row(children: [
              Expanded(
                child: _NavCard(
                  icon: Icons.videocam_outlined,
                  label: 'Video review',
                  onTap: _openVideos,
                ),
              ),
            ]),
          if (widget.voice != null)
            Row(children: [
              Expanded(
                child: _NavCard(
                  icon: Icons.mic_none_outlined,
                  label: 'Voice coach',
                  onTap: _openVoice,
                ),
              ),
            ]),
          if (widget.nutrition != null ||
              widget.history != null ||
              widget.social != null ||
              widget.photos != null ||
              widget.calendar != null ||
              widget.analytics != null ||
              widget.journal != null ||
              widget.memory != null ||
              widget.reports != null ||
              widget.anatomy != null ||
              widget.equipment != null ||
              widget.videos != null ||
              widget.voice != null ||
              widget.scan != null ||
              widget.meals != null ||
              widget.programs != null ||
              widget.plans != null ||
              widget.records != null ||
              widget.assessments != null ||
              widget.recovery != null ||
              widget.measurements != null ||
              widget.service != null)
            const SizedBox(height: Rs.s4),
          _StreakSection(streak: data.streak),
          const SizedBox(height: Rs.s4),
          _VolumeSection(weeklyVolume: data.progress.weeklyVolume),
          const SizedBox(height: Rs.s4),
          _RecordsSection(
              records: data.progress.records, names: data.exerciseNames),
          const SizedBox(height: Rs.s4),
          _AchievementsSection(data: data.achievements),
          const SizedBox(height: Rs.s6),
        ]),
      ),
    );
  }
}

class _NavCard extends StatelessWidget {
  const _NavCard({required this.icon, required this.label, this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => RsCard(
        semanticLabel: 'Open $label',
        onTap: onTap,
        child: Row(children: [
          Icon(icon, color: Rs.lime),
          const SizedBox(width: Rs.s2),
          Expanded(
            child: Text(label,
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          ),
          const Icon(Icons.chevron_right, color: Rs.textSecondary),
        ]),
      );
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: Rs.s2),
        child: Text(text,
            style:
                const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
      );
}

/// 12-week grid: lime = target met, hollow lime border = current week still
/// in progress, dim = excused, plain surface = missed.
class _StreakSection extends StatelessWidget {
  const _StreakSection({required this.streak});
  final StreakData streak;

  @override
  Widget build(BuildContext context) {
    final weeks = streak.weeks;
    return RsCard(
      semanticLabel:
          'Consistency streak: ${streak.streakWeeks} weeks in a row',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.local_fire_department, color: Rs.lime),
          const SizedBox(width: Rs.s2),
          Text('${streak.streakWeeks}-week streak',
              style:
                  const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        ]),
        const SizedBox(height: Rs.s3),
        if (weeks.isEmpty)
          const Text('Complete a workout to start your streak.',
              style: TextStyle(color: Rs.textSecondary))
        else
          Wrap(
            spacing: Rs.s2,
            runSpacing: Rs.s2,
            children: [
              for (final (i, w) in weeks.indexed)
                Semantics(
                  label:
                      'Week of ${w.weekStart}: ${w.completedDays} of ${w.target} days${w.excused ? ', excused' : ''}',
                  child: _WeekCell(week: w, isCurrent: i == 0),
                ),
            ],
          ),
        const SizedBox(height: Rs.s2),
        const Text('Last 12 weeks • newest first',
            style: TextStyle(color: Rs.textSecondary, fontSize: 11)),
      ]),
    );
  }
}

class _WeekCell extends StatelessWidget {
  const _WeekCell({required this.week, required this.isCurrent});
  final WeekSummary week;
  final bool isCurrent;

  @override
  Widget build(BuildContext context) {
    final Color fill;
    final Color border;
    if (week.excused) {
      fill = Rs.surface;
      border = Rs.outline;
    } else if (week.met) {
      fill = Rs.lime;
      border = Rs.lime;
    } else if (isCurrent) {
      fill = Rs.surface;
      border = Rs.lime; // in progress — not a streak breaker
    } else {
      fill = Rs.surface;
      border = Rs.outline;
    }
    return Container(
      width: 40,
      height: 40,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(Rs.rSm),
        border: Border.all(color: border),
      ),
      child: Text(
        '${week.completedDays}',
        style: TextStyle(
          color: week.met ? Rs.onLime : Rs.text,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// Weekly volume bar chart drawn by hand — no chart dependency.
class _VolumeSection extends StatelessWidget {
  const _VolumeSection({required this.weeklyVolume});
  final List<WeeklyVolume> weeklyVolume;

  @override
  Widget build(BuildContext context) {
    final bars = weeklyVolume.toList()
      ..sort((a, b) => a.weekStart.compareTo(b.weekStart));
    final total = bars.fold<double>(0, (s, w) => s + w.volumeKg);
    return RsCard(
      semanticLabel:
          'Weekly volume chart, ${bars.length} weeks, ${_fmt(total)} kg total',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const _SectionTitle('Weekly volume'),
        if (bars.isEmpty || total <= 0)
          const Text('Log sets to see weekly volume.',
              style: TextStyle(color: Rs.textSecondary))
        else
          SizedBox(
            height: 140,
            child: CustomPaint(
              painter: _VolumeBarsPainter(bars),
              child: const SizedBox.expand(),
            ),
          ),
      ]),
    );
  }

  static String _fmt(double v) =>
      v == v.roundToDouble() ? '${v.toInt()}' : v.toStringAsFixed(0);
}

class _VolumeBarsPainter extends CustomPainter {
  _VolumeBarsPainter(this.weeks);
  final List<WeeklyVolume> weeks;

  @override
  void paint(Canvas canvas, Size size) {
    final maxV = weeks.fold<double>(
        0, (m, w) => w.volumeKg > m ? w.volumeKg : m);
    if (maxV <= 0) return;
    const gap = 6.0;
    final barW =
        (size.width - gap * (weeks.length - 1)) / weeks.length;
    final barPaint = Paint()..color = Rs.lime;
    final emptyPaint = Paint()..color = Rs.surface;
    const r = Radius.circular(4);
    for (var i = 0; i < weeks.length; i++) {
      final w = weeks[i];
      final x = i * (barW + gap);
      final h = w.volumeKg <= 0 ? 4.0 : (w.volumeKg / maxV) * size.height;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(x, size.height - h, barW, h), r),
        w.volumeKg <= 0 ? emptyPaint : barPaint,
      );
    }
  }

  @override
  bool shouldRepaint(_VolumeBarsPainter old) => old.weeks != weeks;
}

class _RecordsSection extends StatelessWidget {
  const _RecordsSection({required this.records, required this.names});
  final List<PersonalRecord> records;
  final Map<String, String> names;

  @override
  Widget build(BuildContext context) {
    return RsCard(
      semanticLabel: 'Personal records',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const _SectionTitle('Records'),
        if (records.isEmpty)
          const Text(
              'No records yet — your best sets appear here after a completed workout.',
              style: TextStyle(color: Rs.textSecondary))
        else
          for (final r in records)
            Padding(
              padding: const EdgeInsets.only(bottom: Rs.s3),
              child: Row(children: [
                const Icon(Icons.emoji_events_outlined,
                    color: Rs.lime, size: 20),
                const SizedBox(width: Rs.s2),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_name(r),
                            style: const TextStyle(
                                fontWeight: FontWeight.w700)),
                        Text(
                          _date(r.achievedAt),
                          style: const TextStyle(
                              color: Rs.textSecondary, fontSize: 12),
                        ),
                      ]),
                ),
                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text('${_fmt(r.bestWeightKg)} kg',
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w800)),
                  if (r.bestE1rmKg != null)
                    Text('e1RM ${_fmt(r.bestE1rmKg!)} kg',
                        style: const TextStyle(
                            color: Rs.lime, fontSize: 12)),
                ]),
              ]),
            ),
      ]),
    );
  }

  String _name(PersonalRecord r) =>
      names[r.exerciseId] ??
      'Exercise ${r.exerciseId.length > 8 ? r.exerciseId.substring(0, 8) : r.exerciseId}';

  String _date(DateTime? dt) =>
      dt == null ? '' : fmtDateTime(dt).split(',').take(2).join(',');

  String _fmt(double v) =>
      v == v.roundToDouble() ? '${v.toInt()}' : v.toStringAsFixed(1);
}

class _AchievementsSection extends StatelessWidget {
  const _AchievementsSection({required this.data});
  final AchievementsData data;

  @override
  Widget build(BuildContext context) {
    return RsCard(
      semanticLabel:
          'Achievements: ${data.earned.length} of ${data.available.length} earned',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _SectionTitle(
            'Achievements (${data.earned.length}/${data.available.length})'),
        if (data.available.isEmpty)
          const Text('No achievements published yet.',
              style: TextStyle(color: Rs.textSecondary))
        else
          Wrap(spacing: Rs.s2, runSpacing: Rs.s2, children: [
            for (final a in data.available)
              _Badge(achievement: a, earnedAt: data.earned[a.code]),
          ]),
      ]),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.achievement, required this.earnedAt});
  final Achievement achievement;
  final DateTime? earnedAt;

  @override
  Widget build(BuildContext context) {
    final earned = earnedAt != null;
    return Semantics(
      label:
          '${achievement.name}, ${earned ? 'earned' : 'locked'}. ${achievement.description}',
      child: Opacity(
        opacity: earned ? 1 : 0.55,
        child: Container(
          constraints: const BoxConstraints(minWidth: 88, minHeight: 88),
          padding: const EdgeInsets.all(Rs.s3),
          decoration: BoxDecoration(
            color: Rs.surfaceLow,
            borderRadius: BorderRadius.circular(Rs.rMd),
            border:
                Border.all(color: earned ? Rs.lime : Rs.outline),
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(earned ? Icons.emoji_events : Icons.lock_outline,
                color: earned ? Rs.lime : Rs.textSecondary),
            const SizedBox(height: Rs.s1),
            Text(achievement.name,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11)),
          ]),
        ),
      ),
    );
  }
}
