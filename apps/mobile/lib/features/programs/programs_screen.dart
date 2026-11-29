/// F19 — specialized career training programs.
///
/// `GET /v1/programs` powers a catalog of published templates; tapping one
/// pushes [ProgramDetailScreen] (`GET /v1/programs/:id`) with the ordered
/// week/day tree and the honest source labeling the contract requires —
/// templates carrying `source_label` are tagged as that standard; ones that
/// do not are labeled 'General conditioning', never implied to qualify the
/// user for an official test.
///
/// Enrolling (`POST /v1/programs/:id/enroll`) creates a real plan the user
/// can then open in the Plans screen. Terminal transitions (complete/drop)
/// ride `If-Match` optimistic locking; a 409 reloads honestly. There is no
/// enrollment-list endpoint, so only enrollments started in this session are
/// actionable — the copy says so.
///
/// Pushed from the Progress tab and deep-linkable via `/programs` and
/// `/programs/:id`.
library;

import 'package:flutter/material.dart';

import '../../core/api/repsense_api.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import 'programs_service.dart';

/// Renders a `career_area` enum value as a readable label.
String prettyCareerArea(String area) => switch (area) {
      ProgramCareerAreas.military => 'Military',
      ProgramCareerAreas.firefighting => 'Firefighting',
      ProgramCareerAreas.lawEnforcement => 'Law enforcement',
      ProgramCareerAreas.generalTactical => 'General tactical',
      _ => area,
    };

String _prettyLevel(String level) =>
    level.isEmpty ? level : level[0].toUpperCase() + level.substring(1);

class ProgramsScreen extends StatefulWidget {
  const ProgramsScreen({super.key, this.service});

  /// Null only when no [RepSenseApi] was wired; renders "not connected".
  final ProgramsService? service;

  @override
  State<ProgramsScreen> createState() => _ProgramsScreenState();
}

class _ProgramsScreenState extends State<ProgramsScreen> {
  List<ProgramTemplate>? _templates;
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
      final templates = await service.fetchPrograms();
      if (!mounted) return;
      setState(() {
        _templates = templates;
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

  void _open(ProgramTemplate t) {
    final service = widget.service;
    if (service == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) =>
          ProgramDetailScreen(service: service, templateId: t.id),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(backgroundColor: Rs.bg, title: const Text('Programs')),
      body: _body(),
    );
  }

  Widget _body() {
    if (widget.service == null) {
      return const SafeArea(
        child: Center(
          child: RsUnavailable(
            icon: Icons.cloud_off_outlined,
            title: 'Programs not connected',
            subtitle: 'No API client is configured for this session.',
          ),
        ),
      );
    }
    final templates = _templates;
    if (_loading && templates == null) {
      return const SafeArea(child: RsLoading(label: 'Loading programs'));
    }
    if (_error != null && templates == null) {
      return SafeArea(child: RsErrorView(message: _error!, onRetry: _load));
    }
    if (templates == null) return const SizedBox.shrink();

    return SafeArea(
      child: RefreshIndicator(
        color: Rs.lime,
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(Rs.s4),
          children: [
            const Text(
              'Curated programs for tactical careers and general conditioning.',
              style: TextStyle(color: Rs.textSecondary, fontSize: 12),
            ),
            const SizedBox(height: Rs.s3),
            if (templates.isEmpty)
              const RsCard(
                semanticLabel: 'No programs published',
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.military_tech_outlined,
                      color: Rs.lime, size: 30),
                  SizedBox(height: Rs.s2),
                  Text('No programs yet',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  SizedBox(height: Rs.s1),
                  Text(
                    'Published programs will appear here when available.',
                    textAlign: TextAlign.center,
                    style:
                        TextStyle(color: Rs.textSecondary, fontSize: 12),
                  ),
                ]),
              )
            else
              for (final t in templates)
                Padding(
                  padding: const EdgeInsets.only(bottom: Rs.s3),
                  child: _ProgramCard(template: t, onTap: () => _open(t)),
                ),
            const SizedBox(height: Rs.s6),
          ],
        ),
      ),
    );
  }
}

class _ProgramCard extends StatelessWidget {
  const _ProgramCard({required this.template, required this.onTap});

  final ProgramTemplate template;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = template;
    return RsCard(
      semanticLabel:
          'Program ${t.title}, ${t.weeks} weeks, ${_prettyLevel(t.level)}',
      onTap: onTap,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.military_tech_outlined, color: Rs.lime),
          const SizedBox(width: Rs.s2),
          Expanded(
            child: Text(t.title,
                style: const TextStyle(
                    fontSize: 16, fontWeight: FontWeight.w700)),
          ),
          const Icon(Icons.chevron_right, color: Rs.textSecondary),
        ]),
        const SizedBox(height: Rs.s2),
        Wrap(spacing: Rs.s2, runSpacing: Rs.s2, children: [
          _Tag(prettyCareerArea(t.careerArea), color: Rs.lime),
          _Tag(_prettyLevel(t.level), color: Rs.textSecondary),
          _Tag('${t.weeks} weeks', color: Rs.textSecondary),
        ]),
        if (t.description.isNotEmpty) ...[
          const SizedBox(height: Rs.s2),
          Text(t.description,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style:
                  const TextStyle(color: Rs.textSecondary, fontSize: 12)),
        ],
        const SizedBox(height: Rs.s2),
        Text(
          t.hasSource
              ? 'Standard: ${t.sourceLabel}'
                  '${t.sourceVersion != null ? ' v${t.sourceVersion}' : ''}'
              : 'General conditioning — not an official test standard.',
          style: const TextStyle(color: Rs.textSecondary, fontSize: 11),
        ),
      ]),
    );
  }
}

/// Template detail: description, honest source labeling, the ordered
/// week/day exercise tree, and the enroll flow.
///
/// Enroll confirms first (it creates a real plan), then POSTs with a fresh
/// client id — a retry under the same Idempotency-Key cannot duplicate the
/// enrollment. A 409 'Already enrolled' surfaces the server's current
/// enrollment; 409 on complete/drop reloads the enrollment state honestly.
class ProgramDetailScreen extends StatefulWidget {
  const ProgramDetailScreen({
    super.key,
    this.service,
    required this.templateId,
  });

  final ProgramsService? service;
  final String templateId;

  @override
  State<ProgramDetailScreen> createState() => _ProgramDetailScreenState();
}

class _ProgramDetailScreenState extends State<ProgramDetailScreen> {
  ProgramDetail? _detail;
  ProgramEnrollment? _enrollment;
  String? _error;
  String? _notice;
  bool _loading = false;
  bool _busy = false;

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
      final detail = await service.fetchProgram(widget.templateId);
      if (!mounted) return;
      setState(() {
        _detail = detail;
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

  Future<void> _enroll() async {
    final service = widget.service;
    final detail = _detail;
    if (service == null || detail == null || _busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Enroll in ${detail.template.title}?'),
        content: const Text(
          'Enrolling creates a workout plan you can open from Plans. '
          'You can drop out anytime.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Enroll'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      final enrollment = await service.enroll(widget.templateId);
      if (!mounted) return;
      setState(() {
        _enrollment = enrollment;
        _busy = false;
        _notice = 'Enrolled — your plan was created. Open it from Plans.';
      });
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        if (e.status == 409) {
          // 'Already enrolled in this program' — the server carries the
          // active enrollment on `current`; adopt it so transitions work.
          final cur = e.conflictCurrent;
          if (cur != null) {
            _enrollment = ProgramEnrollment.fromJson(cur);
          }
          _notice = e.message;
        } else {
          _error = e.message;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _transition(String action) async {
    final service = widget.service;
    final enrollment = _enrollment;
    if (service == null || enrollment == null || _busy) return;
    if (action == 'drop') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Drop this program?'),
          content: const Text(
            'Dropping ends the enrollment. The plan stays in Plans '
            'until you archive it.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Drop program'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      final updated = action == 'complete'
          ? await service.complete(enrollment)
          : await service.drop(enrollment);
      if (!mounted) return;
      setState(() {
        _enrollment = updated;
        _busy = false;
      });
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        if (e.status == 409) {
          final cur = e.conflictCurrent;
          if (cur != null) {
            _enrollment = ProgramEnrollment.fromJson(cur);
          }
          _notice = 'Enrollment changed — showing the latest state.';
        } else {
          _error = e.message;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar:
          AppBar(backgroundColor: Rs.bg, title: const Text('Program')),
      body: _body(),
    );
  }

  Widget _body() {
    if (widget.service == null) {
      return const SafeArea(
        child: Center(
          child: RsUnavailable(
            icon: Icons.cloud_off_outlined,
            title: 'Programs not connected',
            subtitle: 'No API client is configured for this session.',
          ),
        ),
      );
    }
    final detail = _detail;
    if (_loading && detail == null) {
      return const SafeArea(child: RsLoading(label: 'Loading program'));
    }
    if (_error != null && detail == null) {
      return SafeArea(child: RsErrorView(message: _error!, onRetry: _load));
    }
    if (detail == null) return const SizedBox.shrink();

    final t = detail.template;
    final enrollment = _enrollment;
    return SafeArea(
      child: RefreshIndicator(
        color: Rs.lime,
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(Rs.s4),
          children: [
            Text(t.title,
                style: const TextStyle(
                    fontSize: 22, fontWeight: FontWeight.w800)),
            const SizedBox(height: Rs.s2),
            Wrap(spacing: Rs.s2, runSpacing: Rs.s2, children: [
              _Tag(prettyCareerArea(t.careerArea), color: Rs.lime),
              _Tag(_prettyLevel(t.level), color: Rs.textSecondary),
              _Tag('${t.weeks} weeks', color: Rs.textSecondary),
            ]),
            const SizedBox(height: Rs.s2),
            Text(
              t.hasSource
                  ? 'Based on ${t.sourceLabel}'
                      '${t.sourceVersion != null ? ' v${t.sourceVersion}' : ''}. '
                      'No qualification is implied.'
                  : 'General tactical conditioning — not an official test '
                      'standard.',
              style:
                  const TextStyle(color: Rs.textSecondary, fontSize: 11),
            ),
            if (t.description.isNotEmpty) ...[
              const SizedBox(height: Rs.s3),
              Text(t.description,
                  style: const TextStyle(
                      color: Rs.textSecondary, fontSize: 13)),
            ],
            if (_notice != null) ...[
              const SizedBox(height: Rs.s3),
              Text(_notice!,
                  style: const TextStyle(color: Rs.lime, fontSize: 12)),
            ],
            if (_error != null) ...[
              const SizedBox(height: Rs.s3),
              Text(_error!,
                  style:
                      const TextStyle(color: Rs.danger, fontSize: 12)),
            ],
            const SizedBox(height: Rs.s3),
            if (enrollment == null)
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _busy ? null : _enroll,
                  icon: const Icon(Icons.playlist_add),
                  label:
                      Text(_busy ? 'Working…' : 'Enroll in program'),
                ),
              )
            else
              _EnrollmentBanner(
                enrollment: enrollment,
                busy: _busy,
                onComplete: () => _transition('complete'),
                onDrop: () => _transition('drop'),
              ),
            const SizedBox(height: Rs.s4),
            for (final d in detail.days) _DayCard(day: d),
            const SizedBox(height: Rs.s6),
          ],
        ),
      ),
    );
  }
}

/// The enrollment created this session (or echoed back by a 409). Actions
/// stay visible only while `active`; the row version rides `If-Match` so a
/// stale tap 409s and reconciles rather than corrupting state.
class _EnrollmentBanner extends StatelessWidget {
  const _EnrollmentBanner({
    required this.enrollment,
    required this.busy,
    required this.onComplete,
    required this.onDrop,
  });

  final ProgramEnrollment enrollment;
  final bool busy;
  final VoidCallback onComplete;
  final VoidCallback onDrop;

  @override
  Widget build(BuildContext context) {
    final e = enrollment;
    return RsCard(
      highlight: e.isActive,
      semanticLabel: 'Enrollment status: ${e.status}',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(
            e.isActive
                ? Icons.flag_outlined
                : e.status == EnrollmentStatus.completed
                    ? Icons.check_circle_outline
                    : Icons.cancel_outlined,
            color: e.isActive ? Rs.lime : Rs.textSecondary,
          ),
          const SizedBox(width: Rs.s2),
          Expanded(
            child: Text(
              e.isActive
                  ? 'Enrolled — started ${e.startedOn}'
                  : 'Enrollment ${e.status}',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ]),
        if (e.isActive) ...[
          const SizedBox(height: Rs.s3),
          Row(children: [
            Expanded(
              child: OutlinedButton(
                onPressed: busy ? null : onComplete,
                child: const Text('Mark complete'),
              ),
            ),
            const SizedBox(width: Rs.s2),
            Expanded(
              child: OutlinedButton(
                onPressed: busy ? null : onDrop,
                child: const Text('Drop'),
              ),
            ),
          ]),
        ],
      ]),
    );
  }
}

class _DayCard extends StatelessWidget {
  const _DayCard({required this.day});

  final ProgramDay day;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: Rs.s3),
      child: RsCard(
        semanticLabel:
            'Week ${day.week}, ${day.title}, ${day.exercises.length} exercises',
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Week ${day.week} — ${day.title}',
              style:
                  const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          const SizedBox(height: Rs.s2),
          if (day.exercises.isEmpty)
            const Text('No exercises listed for this day.',
                style:
                    TextStyle(color: Rs.textSecondary, fontSize: 12))
          else
            for (final e in day.exercises)
              Padding(
                padding: const EdgeInsets.only(bottom: Rs.s1),
                child: Row(children: [
                  Expanded(
                    child: Text(e.name,
                        style: const TextStyle(fontSize: 13)),
                  ),
                  Text('${e.sets} × ${e.reps}',
                      style: const TextStyle(
                          fontWeight: FontWeight.w700, fontSize: 13)),
                  if (e.equipment.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(left: Rs.s2),
                      child: Text(e.equipment,
                          style: const TextStyle(
                              color: Rs.textSecondary, fontSize: 11)),
                    ),
                ]),
              ),
        ]),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.text, {required this.color});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding:
          const EdgeInsets.symmetric(horizontal: Rs.s2, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(Rs.rSm),
        border: Border.all(color: color),
      ),
      child: Text(text,
          style: TextStyle(
              color: color, fontSize: 11, fontWeight: FontWeight.w700)),
    );
  }
}
