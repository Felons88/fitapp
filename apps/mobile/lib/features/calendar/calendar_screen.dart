/// F18 — workout calendar.
///
/// A hand-rolled month grid (no calendar dependency): scheduled entries show
/// as status-colored dots and actually-trained workouts as lime bars, so a
/// planned day is never presented as a trained one. Tapping a day opens a
/// detail sheet with the day's entries — status chips plus skip / reschedule
/// / complete / delete actions for `planned` entries — and a small form that
/// schedules a new session on that day.
///
/// Concurrency is honest: edits and deletes send `If-Match` with the version
/// last read; a 409/409-stale surfaces the server message and the screen
/// reloads server truth instead of guessing. When no [AuthClient] is wired
/// ([CalendarService.canMutate] is false) every mutation renders disabled
/// with the reason — reads and scheduling still work.
///
/// Pushed as a full-screen route from the Progress tab and deep-linkable via
/// `/calendar`.
library;

import 'package:flutter/material.dart';

import '../../core/api/repsense_api.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import 'calendar_service.dart';

const _months = [
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
];

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

String _dateKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

String _monthKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}';

Color _statusColor(String status) => switch (status) {
      'planned' => Rs.lime,
      'completed' => Rs.lime,
      'rescheduled' => Colors.amber,
      _ => Rs.textSecondary, // skipped and anything unexpected
    };

class CalendarScreen extends StatefulWidget {
  const CalendarScreen({super.key, this.service});

  /// Null only when no [RepSenseApi] was wired; renders "not connected".
  final CalendarService? service;

  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen> {
  late DateTime _visible =
      DateTime(DateTime.now().year, DateTime.now().month);
  CalendarMonth? _data;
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
      final data = await service.fetchMonth(_monthKey(_visible));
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

  void _shiftMonth(int delta) {
    setState(() => _visible = DateTime(_visible.year, _visible.month + delta));
    _load();
  }

  Future<void> _openDay(
    DateTime day,
    List<ScheduledEntry> entries,
    List<CalendarWorkout> workouts,
  ) async {
    final service = widget.service;
    if (service == null) return;
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _DaySheet(
        day: day,
        entries: entries,
        workouts: workouts,
        service: service,
      ),
    );
    if (changed == true) await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Rs.bg,
        title: const Text('Workout calendar'),
      ),
      body: _body(),
    );
  }

  Widget _body() {
    final service = widget.service;
    if (service == null) {
      return const SafeArea(
        child: Center(
          child: RsUnavailable(
            icon: Icons.cloud_off_outlined,
            title: 'Calendar not connected',
            subtitle: 'No API client is configured for this session.',
          ),
        ),
      );
    }
    final data = _data;
    if (_loading && data == null) {
      return const SafeArea(child: RsLoading(label: 'Loading calendar'));
    }
    if (_error != null && data == null) {
      return SafeArea(child: RsErrorView(message: _error!, onRetry: _load));
    }
    if (data == null) return const SizedBox.shrink();

    return SafeArea(
      child: Column(children: [
        _MonthHeader(
          month: _visible,
          busy: _loading,
          onPrev: () => _shiftMonth(-1),
          onNext: () => _shiftMonth(1),
        ),
        const _WeekdayRow(),
        Expanded(
          child: RefreshIndicator(
            color: Rs.lime,
            onRefresh: _load,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(Rs.s3),
              children: [
                _MonthGrid(
                  month: _visible,
                  data: data,
                  onTapDay: _openDay,
                ),
                const SizedBox(height: Rs.s3),
                if (data.scheduled.isEmpty && data.workouts.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(Rs.s4),
                    child: Text(
                      'Nothing scheduled or trained this month — tap a day to plan a session.',
                      textAlign: TextAlign.center,
                      style:
                          TextStyle(color: Rs.textSecondary, fontSize: 12),
                    ),
                  )
                else
                  const _Legend(),
              ],
            ),
          ),
        ),
      ]),
    );
  }
}

class _MonthHeader extends StatelessWidget {
  const _MonthHeader({
    required this.month,
    required this.busy,
    required this.onPrev,
    required this.onNext,
  });

  final DateTime month;
  final bool busy;
  final VoidCallback onPrev;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Rs.s2),
      child: Row(children: [
        IconButton(
          icon: const Icon(Icons.chevron_left),
          tooltip: 'Previous month',
          onPressed: onPrev,
        ),
        Expanded(
          child: Semantics(
            label: 'Showing ${_months[month.month - 1]} ${month.year}',
            child: Text(
              '${_months[month.month - 1]} ${month.year}',
              textAlign: TextAlign.center,
              style:
                  const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
          ),
        ),
        if (busy)
          const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2, color: Rs.lime),
          )
        else
          const SizedBox(width: 18),
        IconButton(
          icon: const Icon(Icons.chevron_right),
          tooltip: 'Next month',
          onPressed: onNext,
        ),
      ]),
    );
  }
}

class _WeekdayRow extends StatelessWidget {
  const _WeekdayRow();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Rs.s3),
      child: Row(children: [
        for (final d in _weekdays)
          Expanded(
            child: Text(d,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: Rs.textSecondary,
                    fontSize: 11,
                    fontWeight: FontWeight.w700)),
          ),
      ]),
    );
  }
}

/// Weeks-Monday month grid: in-month days only carry numbers (padding cells
/// are blank), so each numbered cell is unique and tappable.
class _MonthGrid extends StatelessWidget {
  const _MonthGrid({
    required this.month,
    required this.data,
    required this.onTapDay,
  });

  final DateTime month;
  final CalendarMonth data;
  final void Function(
          DateTime, List<ScheduledEntry>, List<CalendarWorkout>)
      onTapDay;

  @override
  Widget build(BuildContext context) {
    final first = DateTime(month.year, month.month);
    final lead = (first.weekday - 1) % 7; // Monday-first offset
    final days = DateTime(month.year, month.month + 1, 0).day;
    final cells = ((lead + days + 6) ~/ 7) * 7;
    final todayKey = _dateKey(DateTime.now());

    return Column(children: [
      for (var row = 0; row < cells ~/ 7; row++)
        Row(children: [
          for (var col = 0; col < 7; col++)
            Expanded(
              child: _cell(row * 7 + col, lead, days, todayKey),
            ),
        ]),
    ]);
  }

  Widget _cell(int i, int lead, int days, String todayKey) {
    final dayNum = i - lead + 1;
    if (dayNum < 1 || dayNum > days) return const SizedBox(height: 52);
    final date = DateTime(month.year, month.month, dayNum);
    final key = _dateKey(date);
    final entries = data.scheduledOn(key);
    final workouts = data.workoutsOn(key);
    final isToday = key == todayKey;

    return Padding(
      padding: const EdgeInsets.all(2),
      child: Semantics(
        label:
            '$key, ${entries.length} scheduled, ${workouts.length} workouts',
        button: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(Rs.rSm),
          onTap: () => onTapDay(date, entries, workouts),
          child: Container(
            height: 52,
            decoration: BoxDecoration(
              color: isToday ? Rs.surfaceLow : Colors.transparent,
              borderRadius: BorderRadius.circular(Rs.rSm),
              border: Border.all(
                  color: isToday ? Rs.lime : Rs.outline,
                  width: isToday ? 1.5 : 0.5),
            ),
            // The cell's own Semantics label above carries the full date and
            // marker counts; the day number/markers would only garble it.
            child: ExcludeSemantics(
              child: Column(children: [
              const SizedBox(height: 4),
              Text('$dayNum',
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: isToday ? FontWeight.w800 : FontWeight.w500,
                      color: isToday ? Rs.lime : Rs.text)),
              const Spacer(),
              // Markers: dot per scheduled entry (status-colored), short lime
              // bar per real workout — distinct shapes, never conflated.
              SizedBox(
                height: 10,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (final e in entries.take(3))
                      Container(
                        width: 6,
                        height: 6,
                        margin:
                            const EdgeInsets.symmetric(horizontal: 1.5),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: e.status == 'planned'
                              ? Colors.transparent
                              : _statusColor(e.status),
                          border:
                              Border.all(color: _statusColor(e.status)),
                        ),
                      ),
                    for (final _ in workouts.take(3))
                      Container(
                        width: 10,
                        height: 4,
                        margin:
                            const EdgeInsets.symmetric(horizontal: 1.5),
                        decoration: BoxDecoration(
                          color: Rs.lime,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 4),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend();

  @override
  Widget build(BuildContext context) {
    return const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
      _LegendDot(color: Rs.lime, hollow: true, label: 'planned'),
      SizedBox(width: Rs.s3),
      _LegendDot(color: Rs.lime, label: 'completed'),
      SizedBox(width: Rs.s3),
      _LegendDot(color: Rs.textSecondary, label: 'skipped'),
      SizedBox(width: Rs.s3),
      _LegendBar(label: 'trained'),
    ]);
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot(
      {required this.color, required this.label, this.hollow = false});
  final Color color;
  final String label;
  final bool hollow;

  @override
  Widget build(BuildContext context) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: hollow ? Colors.transparent : color,
          border: Border.all(color: color),
        ),
      ),
      const SizedBox(width: Rs.s1),
      Text(label,
          style: const TextStyle(color: Rs.textSecondary, fontSize: 11)),
    ]);
  }
}

class _LegendBar extends StatelessWidget {
  const _LegendBar({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(
        width: 12,
        height: 5,
        decoration: BoxDecoration(
          color: Rs.lime,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
      const SizedBox(width: Rs.s1),
      Text(label,
          style: const TextStyle(color: Rs.textSecondary, fontSize: 11)),
    ]);
  }
}

/// Day detail: the day's scheduled entries with honest actions plus the real
/// workouts trained that day, and a small form to schedule a new session.
/// Pops `true` after any successful mutation so the grid reloads.
class _DaySheet extends StatefulWidget {
  const _DaySheet({
    required this.day,
    required this.entries,
    required this.workouts,
    required this.service,
  });

  final DateTime day;
  final List<ScheduledEntry> entries;
  final List<CalendarWorkout> workouts;
  final CalendarService service;

  @override
  State<_DaySheet> createState() => _DaySheetState();
}

class _DaySheetState extends State<_DaySheet> {
  final _titleCtrl = TextEditingController();
  String? _formError;
  bool _busy = false;

  @override
  void dispose() {
    _titleCtrl.dispose();
    super.dispose();
  }

  String get _dayKey => _dateKey(widget.day);

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// Runs a mutation, then pops `true` so the grid refetches server truth.
  /// A 404/409 (stale If-Match or already-final status) still pops — the
  /// sheet's snapshot is no longer authoritative either way.
  Future<void> _mutate(Future<String> Function() op) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final message = await op();
      _toast(message);
      if (mounted) Navigator.of(context).pop(true);
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _toast(e.status == 409 || e.status == 404
          ? '${e.message} Reload the day to see the latest.'
          : e.message);
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _toast(e.toString());
    }
  }

  Future<void> _schedule() async {
    final title = _titleCtrl.text.trim();
    if (title.isEmpty) {
      setState(() => _formError = 'Give the session a title.');
      return;
    }
    if (title.length > 120) {
      setState(() => _formError = 'Keep the title under 120 characters.');
      return;
    }
    await _mutate(() async {
      await widget.service.schedule(localDate: _dayKey, title: title);
      return 'Session scheduled.';
    });
  }

  Future<void> _skip(ScheduledEntry e) => _mutate(() async {
        await widget.service
            .patchEntry(e, status: ScheduledTransitions.skipped);
        return 'Marked skipped.';
      });

  Future<void> _reschedule(ScheduledEntry e) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: widget.day,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: 'Reschedule to',
    );
    if (picked == null || !mounted) return;
    await _mutate(() async {
      await widget.service.patchEntry(e,
          status: ScheduledTransitions.rescheduled, localDate: _dateKey(picked));
      return 'Rescheduled to ${_dateKey(picked)}.';
    });
  }

  Future<void> _complete(ScheduledEntry e) async {
    // Completing a scheduled entry requires a real workout to link
    // (server-side rule); the sheet only offers it when the day has one.
    final workout = widget.workouts.firstOrNull;
    if (workout == null) return;
    await _mutate(() async {
      await widget.service.patchEntry(e,
          status: ScheduledTransitions.completed,
          workoutSessionId: workout.id);
      return 'Marked completed against “${workout.title}”.';
    });
  }

  Future<void> _delete(ScheduledEntry e) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete scheduled session?'),
        content: Text(
            'Remove “${e.title}” planned for ${e.localDate}? This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _mutate(() async {
      await widget.service.deleteEntry(e);
      return 'Scheduled session deleted.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final canMutate = widget.service.canMutate;
    return Padding(
      padding: EdgeInsets.only(
        left: Rs.s4,
        right: Rs.s4,
        top: Rs.s4,
        bottom: MediaQuery.of(context).viewInsets.bottom + Rs.s4,
      ),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(
            '${_weekdays[(widget.day.weekday - 1) % 7]}, '
            '${_months[widget.day.month - 1]} ${widget.day.day}, ${widget.day.year}',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: Rs.s4),
          if (widget.entries.isEmpty && widget.workouts.isEmpty)
            const Padding(
              padding: EdgeInsets.only(bottom: Rs.s3),
              child: Text('Nothing scheduled or trained this day.',
                  style: TextStyle(color: Rs.textSecondary)),
            ),
          for (final e in widget.entries)
            _EntryTile(
              entry: e,
              busy: _busy,
              canMutate: canMutate,
              canComplete: widget.workouts.isNotEmpty,
              onSkip: () => _skip(e),
              onReschedule: () => _reschedule(e),
              onComplete: () => _complete(e),
              onDelete: () => _delete(e),
            ),
          for (final w in widget.workouts) _WorkoutTile(workout: w),
          const SizedBox(height: Rs.s3),
          const Align(
            alignment: Alignment.centerLeft,
            child: Text('Schedule a session',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
          ),
          const SizedBox(height: Rs.s2),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: TextField(
                controller: _titleCtrl,
                maxLength: 120,
                decoration: InputDecoration(
                  labelText: 'Title',
                  hintText: 'e.g. Upper body',
                  counterText: '',
                  filled: true,
                  fillColor: Rs.surfaceLow,
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(Rs.rLg)),
                ),
                onSubmitted: (_) => _schedule(),
              ),
            ),
            const SizedBox(width: Rs.s3),
            FilledButton(
              onPressed: _busy ? null : _schedule,
              child: const Text('Schedule'),
            ),
          ]),
          if (_formError != null)
            Padding(
              padding: const EdgeInsets.only(top: Rs.s2),
              child: Text(_formError!,
                  style: const TextStyle(color: Rs.danger, fontSize: 12)),
            ),
          if (!canMutate)
            const Padding(
              padding: EdgeInsets.only(top: Rs.s2),
              child: Text(
                'Skip, reschedule, complete and delete need a signed-in connection.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Rs.textSecondary, fontSize: 11),
              ),
            ),
        ]),
      ),
    );
  }
}

class _EntryTile extends StatelessWidget {
  const _EntryTile({
    required this.entry,
    required this.busy,
    required this.canMutate,
    required this.canComplete,
    required this.onSkip,
    required this.onReschedule,
    required this.onComplete,
    required this.onDelete,
  });

  final ScheduledEntry entry;
  final bool busy;
  final bool canMutate;

  /// True only when the day has a real workout to link `completed` to.
  final bool canComplete;
  final VoidCallback onSkip;
  final VoidCallback onReschedule;
  final VoidCallback onComplete;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final actionsEnabled = canMutate && !busy && entry.isPlanned;
    return RsCard(
      padding: const EdgeInsets.all(Rs.s3),
      semanticLabel: 'Scheduled ${entry.title}, status ${entry.status}',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text(entry.title,
                style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
          _StatusChip(status: entry.status),
        ]),
        if (entry.isPlanned) ...[
          const SizedBox(height: Rs.s2),
          Wrap(spacing: Rs.s2, runSpacing: Rs.s1, children: [
            _ActionButton(
              label: 'Skip',
              icon: Icons.skip_next_outlined,
              tooltip: canMutate
                  ? 'Mark this session skipped'
                  : 'Skip requires a signed-in connection',
              onPressed: actionsEnabled ? onSkip : null,
            ),
            _ActionButton(
              label: 'Reschedule',
              icon: Icons.event_outlined,
              tooltip: canMutate
                  ? 'Move this session to another day'
                  : 'Reschedule requires a signed-in connection',
              onPressed: actionsEnabled ? onReschedule : null,
            ),
            _ActionButton(
              label: 'Complete',
              icon: Icons.check_circle_outline,
              tooltip: !canMutate
                  ? 'Complete requires a signed-in connection'
                  : canComplete
                      ? 'Link this session to the day’s workout'
                      : 'Complete needs a logged workout on this day',
              onPressed:
                  actionsEnabled && canComplete ? onComplete : null,
            ),
            _ActionButton(
              label: 'Delete',
              icon: Icons.delete_outline,
              danger: true,
              tooltip: canMutate
                  ? 'Delete this scheduled session'
                  : 'Delete requires a signed-in connection',
              onPressed: actionsEnabled ? onDelete : null,
            ),
          ]),
        ] else if (entry.status == 'completed' &&
            entry.workoutSessionId != null)
          const Padding(
            padding: EdgeInsets.only(top: Rs.s1),
            child: Text('Linked to a logged workout.',
                style: TextStyle(color: Rs.textSecondary, fontSize: 11)),
          ),
      ]),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status});
  final String status;

  @override
  Widget build(BuildContext context) {
    final color = _statusColor(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Rs.s2, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(Rs.rSm),
        border: Border.all(color: color),
      ),
      child: Text(status,
          style: TextStyle(
              color: color, fontSize: 11, fontWeight: FontWeight.w700)),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.label,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.danger = false,
  });

  final String label;
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final color = danger ? Rs.danger : Rs.lime;
    return Tooltip(
      message: tooltip,
      child: TextButton.icon(
        onPressed: onPressed,
        icon: Icon(icon, size: 18, color: onPressed == null ? null : color),
        label: Text(label),
        style: TextButton.styleFrom(
          foregroundColor: color,
          minimumSize: const Size(Rs.minTarget, 36),
          padding: const EdgeInsets.symmetric(horizontal: Rs.s2),
          textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}

class _WorkoutTile extends StatelessWidget {
  const _WorkoutTile({required this.workout});
  final CalendarWorkout workout;

  @override
  Widget build(BuildContext context) {
    final started = workout.startedAt?.toLocal();
    final time = started == null
        ? ''
        : ' at ${started.hour.toString().padLeft(2, '0')}:${started.minute.toString().padLeft(2, '0')}';
    return RsCard(
      padding: const EdgeInsets.all(Rs.s3),
      semanticLabel: 'Workout ${workout.title}, status ${workout.status}',
      child: Row(children: [
        const Icon(Icons.fitness_center, color: Rs.lime, size: 20),
        const SizedBox(width: Rs.s2),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(workout.title,
                style: const TextStyle(fontWeight: FontWeight.w700)),
            Text('Trained$time • ${workout.status}',
                style: const TextStyle(
                    color: Rs.textSecondary, fontSize: 12)),
          ]),
        ),
      ]),
    );
  }
}
