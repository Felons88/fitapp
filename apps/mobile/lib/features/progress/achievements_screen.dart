/// Achievements — full-screen earned/locked grid pushed from the Progress
/// tab. Renders `GET /v1/achievements` data only (via
/// [ProgressService.fetchAchievements]): earned badges first, then locked —
/// no fabricated progress bars or invented unlock dates.
library;

import 'package:flutter/material.dart';

import '../../core/api/repsense_api.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import 'progress_service.dart';

class AchievementsScreen extends StatefulWidget {
  const AchievementsScreen({super.key, this.service});

  /// Null only when no [RepSenseApi] was wired; renders "not connected".
  final ProgressService? service;

  @override
  State<AchievementsScreen> createState() => _AchievementsScreenState();
}

class _AchievementsScreenState extends State<AchievementsScreen> {
  AchievementsData? _data;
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
      final data = await service.fetchAchievements();
      if (!mounted) return;
      setState(() {
        _data = data;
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Rs.bg,
        title: const Text('Achievements'),
      ),
      body: _body(),
    );
  }

  Widget _body() {
    if (widget.service == null) {
      return const SafeArea(
        child: Center(
          child: RsUnavailable(
            icon: Icons.cloud_off_outlined,
            title: 'Achievements not connected',
            subtitle: 'No API client is configured for this session.',
          ),
        ),
      );
    }
    if (_loading && _data == null) {
      return const SafeArea(
          child: RsLoading(label: 'Loading achievements'));
    }
    if (_error != null && _data == null) {
      return SafeArea(
          child: RsErrorView(message: _error!, onRetry: _load));
    }
    final data = _data;
    if (data == null) return const SizedBox.shrink();
    if (data.available.isEmpty) {
      return const SafeArea(
        child: Center(
          child: RsUnavailable(
            icon: Icons.emoji_events_outlined,
            title: 'No achievements yet',
            subtitle:
                'Nothing has been published for this account — earned badges appear here.',
          ),
        ),
      );
    }

    // Earned first, then locked — stable within each group by code.
    final earned = [...data.available]
      ..sort((a, b) => a.code.compareTo(b.code));
    final ordered = [
      ...earned.where((a) => data.earned.containsKey(a.code)),
      ...earned.where((a) => !data.earned.containsKey(a.code)),
    ];

    return SafeArea(
      child: RefreshIndicator(
        color: Rs.lime,
        onRefresh: _load,
        child: CustomScrollView(slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding:
                  const EdgeInsets.fromLTRB(Rs.s4, Rs.s4, Rs.s4, Rs.s3),
              child: Text(
                  '${data.earned.length} of ${data.available.length} earned',
                  style: const TextStyle(
                      color: Rs.textSecondary, fontSize: 13)),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.all(Rs.s4),
            sliver: SliverGrid(
              gridDelegate:
                  const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 160,
                mainAxisSpacing: Rs.s3,
                crossAxisSpacing: Rs.s3,
                childAspectRatio: 0.95,
              ),
              delegate: SliverChildBuilderDelegate(
                (context, i) => _BadgeTile(
                  achievement: ordered[i],
                  earnedAt: data.earned[ordered[i].code],
                ),
                childCount: ordered.length,
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

class _BadgeTile extends StatelessWidget {
  const _BadgeTile({required this.achievement, required this.earnedAt});

  final Achievement achievement;
  final DateTime? earnedAt;

  @override
  Widget build(BuildContext context) {
    final earned = earnedAt != null;
    return Semantics(
      label:
          '${achievement.name}, ${earned ? 'earned' : 'locked'}. ${achievement.description}',
      container: true,
      child: Opacity(
        opacity: earned ? 1 : 0.55,
        child: Container(
          padding: const EdgeInsets.all(Rs.s3),
          decoration: BoxDecoration(
            color: Rs.surfaceLow,
            borderRadius: BorderRadius.circular(Rs.rMd),
            border: Border.all(color: earned ? Rs.lime : Rs.outline),
            boxShadow: earned
                ? [
                    BoxShadow(
                        color: Rs.lime.withValues(alpha: 0.15),
                        blurRadius: 14)
                  ]
                : null,
          ),
          child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                    earned
                        ? Icons.emoji_events
                        : Icons.lock_outline,
                    color: earned ? Rs.lime : Rs.textSecondary,
                    size: 30),
                const SizedBox(height: Rs.s2),
                Text(achievement.name,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 13)),
                const SizedBox(height: Rs.s1),
                Text(
                  earned
                      ? 'Earned ${_date(earnedAt!)}'
                      : achievement.description,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: Rs.textSecondary, fontSize: 11),
                ),
              ]),
        ),
      ),
    );
  }

  static String _date(DateTime dt) =>
      '${dt.year}-${dt.month.toString().padLeft(2, '0')}-'
      '${dt.day.toString().padLeft(2, '0')}';
}
