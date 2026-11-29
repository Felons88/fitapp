/// Challenges — open challenges list (`GET /v1/challenges`) with join/leave,
/// a per-challenge leaderboard (`GET /v1/challenges/:id/progress`, rendered
/// as rank + member + value exactly as the server orders it), and a create
/// form (`POST /v1/challenges`).
///
/// Contract note: creation posts `{id, title, goal_type, goal_target,
/// join_policy, starts_at, ends_at, invite_ids}` — "name" is `title`, "metric"
/// is `goal_type` + `goal_target`. `invite_ids` is sent empty: inviting
/// requires accepted friends and there is no member picker yet.
library;

import 'package:flutter/material.dart';

import '../../core/api/repsense_api.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import 'social_service.dart';

class ChallengesScreen extends StatefulWidget {
  const ChallengesScreen({super.key, this.service});

  /// Null only when no [RepSenseApi] was wired; renders "not connected".
  final SocialService? service;

  @override
  State<ChallengesScreen> createState() => _ChallengesScreenState();
}

class _ChallengesScreenState extends State<ChallengesScreen> {
  List<Challenge>? _challenges;
  String? _error;
  bool _loading = false;
  final _busy = <String>{};

  /// Lazily fetched leaderboards, keyed by challenge id.
  final _progress = <String, List<ChallengeProgressEntry>>{};
  final _progressLoading = <String>{};
  final _expanded = <String>{};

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
      final list = await service.fetchChallenges();
      if (!mounted) return;
      setState(() {
        _challenges = list;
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

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _mutate(String id, Future<void> Function() action) async {
    setState(() => _busy.add(id));
    try {
      await action();
      if (!mounted) return;
      // Progress may have shifted (joining starts me at 0) — drop cached rows.
      _progress.remove(id);
      await _load();
    } on ApiError catch (e) {
      _toast(e.message);
    } catch (e) {
      _toast(e.toString());
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Future<void> _toggleProgress(Challenge c) async {
    final service = widget.service;
    if (service == null) return;
    if (_expanded.contains(c.id)) {
      setState(() => _expanded.remove(c.id));
      return;
    }
    setState(() {
      _expanded.add(c.id);
      _progressLoading.add(c.id);
    });
    try {
      final rows = await service.fetchChallengeProgress(c.id);
      if (!mounted) return;
      setState(() {
        _progress[c.id] = rows;
        _progressLoading.remove(c.id);
      });
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _progressLoading.remove(c.id));
      _toast(e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _progressLoading.remove(c.id));
      _toast(e.toString());
    }
  }

  Future<void> _openCreate() async {
    final service = widget.service;
    if (service == null) return;
    final created = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Rs.surfaceLow,
      shape: const RoundedRectangleBorder(
        borderRadius:
            BorderRadius.vertical(top: Radius.circular(Rs.rLg)),
      ),
      builder: (context) => Padding(
        padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom),
        child: _CreateChallengeSheet(service: service),
      ),
    );
    if (created == true && mounted) {
      _toast('Challenge created.');
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Rs.bg,
        title: const Text('Challenges'),
      ),
      body: _body(),
      floatingActionButton: widget.service == null
          ? null
          : FloatingActionButton.extended(
              onPressed: _openCreate,
              backgroundColor: Rs.lime,
              foregroundColor: Rs.onLime,
              icon: const Icon(Icons.add),
              label: const Text('New challenge'),
            ),
    );
  }

  Widget _body() {
    if (widget.service == null) {
      return const SafeArea(
        child: Center(
          child: RsUnavailable(
            icon: Icons.cloud_off_outlined,
            title: 'Challenges not connected',
            subtitle: 'No API client is configured for this session.',
          ),
        ),
      );
    }
    if (_loading && _challenges == null) {
      return const SafeArea(
          child: RsLoading(label: 'Loading challenges'));
    }
    if (_error != null && _challenges == null) {
      return SafeArea(
          child: RsErrorView(message: _error!, onRetry: _load));
    }
    final list = _challenges ?? const [];
    if (list.isEmpty) {
      return const SafeArea(
        child: Center(
          child: RsUnavailable(
            icon: Icons.emoji_events_outlined,
            title: 'No challenges yet',
            subtitle:
                'Create one with the button below — friends can join it once invited or via the friends policy.',
          ),
        ),
      );
    }
    return SafeArea(
      child: RefreshIndicator(
        color: Rs.lime,
        onRefresh: _load,
        child: ListView.separated(
          padding: const EdgeInsets.all(Rs.s4),
          itemCount: list.length,
          separatorBuilder: (_, _) => const SizedBox(height: Rs.s3),
          itemBuilder: (context, i) => _ChallengeCard(
            challenge: list[i],
            busy: _busy.contains(list[i].id),
            expanded: _expanded.contains(list[i].id),
            progress: _progress[list[i].id],
            progressLoading: _progressLoading.contains(list[i].id),
            onJoin: () => _mutate(list[i].id,
                () => widget.service!.joinChallenge(list[i].id)),
            onLeave: () => _mutate(list[i].id,
                () => widget.service!.leaveChallenge(list[i].id)),
            onToggleProgress: () => _toggleProgress(list[i]),
          ),
        ),
      ),
    );
  }
}

class _ChallengeCard extends StatelessWidget {
  const _ChallengeCard({
    required this.challenge,
    required this.busy,
    required this.expanded,
    required this.progress,
    required this.progressLoading,
    required this.onJoin,
    required this.onLeave,
    required this.onToggleProgress,
  });

  final Challenge challenge;
  final bool busy;
  final bool expanded;
  final List<ChallengeProgressEntry>? progress;
  final bool progressLoading;
  final VoidCallback onJoin;
  final VoidCallback onLeave;
  final VoidCallback onToggleProgress;

  String get _goal =>
      '${challenge.goalTarget} ${challenge.goalType}';

  String get _window {
    String fmt(DateTime? d) => d == null
        ? '—'
        : '${d.year}-${d.month.toString().padLeft(2, '0')}-'
            '${d.day.toString().padLeft(2, '0')}';
    return '${fmt(challenge.startsAt)} → ${fmt(challenge.endsAt)}';
  }

  @override
  Widget build(BuildContext context) {
    final ended = challenge.status == 'ended';
    final joined = challenge.myStatus == 'joined';
    final invited = challenge.myStatus == 'invited';
    final canJoin = !ended && (invited || challenge.myStatus == null);
    return RsCard(
      semanticLabel:
          'Challenge ${challenge.title}, goal $_goal, ${challenge.status}',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.emoji_events_outlined, color: Rs.lime),
          const SizedBox(width: Rs.s2),
          Expanded(
            child: Text(challenge.title,
                style: const TextStyle(
                    fontSize: 17, fontWeight: FontWeight.w700)),
          ),
          _StatusChip(challenge.status),
        ]),
        const SizedBox(height: Rs.s1),
        Text('Goal: $_goal • ${challenge.joinPolicy} access',
            style: const TextStyle(color: Rs.textSecondary)),
        Text(_window,
            style: const TextStyle(
                color: Rs.textSecondary, fontSize: 12)),
        const SizedBox(height: Rs.s3),
        Row(children: [
          if (joined)
            const _StatusChip('joined')
          else if (challenge.myStatus == 'left')
            const _StatusChip('left')
          else if (canJoin)
            Expanded(
              child: FilledButton(
                onPressed: busy ? null : onJoin,
                child: const Text('Join'),
              ),
            ),
          if (joined) ...[
            Expanded(
              child: SizedBox(
                height: Rs.minTarget,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Rs.text,
                    side: const BorderSide(color: Rs.outline),
                    shape: RoundedRectangleBorder(
                        borderRadius:
                            BorderRadius.circular(Rs.rLg)),
                  ),
                  onPressed: busy ? null : onLeave,
                  child: const Text('Leave'),
                ),
              ),
            ),
          ],
          const SizedBox(width: Rs.s2),
          SizedBox(
            height: Rs.minTarget,
            child: TextButton.icon(
              onPressed: onToggleProgress,
              icon: Icon(expanded
                  ? Icons.expand_less
                  : Icons.leaderboard_outlined),
              label: Text(expanded ? 'Hide' : 'Leaderboard'),
            ),
          ),
        ]),
        if (expanded) ...[
          const SizedBox(height: Rs.s3),
          if (progressLoading)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(Rs.s3),
                child: CircularProgressIndicator(color: Rs.lime),
              ),
            )
          else if (progress == null || progress!.isEmpty)
            const Text(
                'No progress yet — logged sessions and reps appear here.',
                style: TextStyle(color: Rs.textSecondary))
          else
            Semantics(
              label: 'Leaderboard',
              child: Column(children: [
                for (final (i, e) in progress!.indexed)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Rs.s2),
                    child: Row(children: [
                      SizedBox(
                        width: 28,
                        child: Text('#${i + 1}',
                            style: const TextStyle(
                                color: Rs.lime,
                                fontWeight: FontWeight.w800)),
                      ),
                      Expanded(
                        child: Text(shortUserId(e.memberId),
                            style: const TextStyle(
                                fontWeight: FontWeight.w700)),
                      ),
                      Text(
                        '${e.value == e.value.roundToDouble() ? e.value.toInt() : e.value} / ${challenge.goalTarget}',
                        style: const TextStyle(
                            color: Rs.textSecondary),
                      ),
                    ]),
                  ),
              ]),
            ),
        ],
      ]),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(
            horizontal: Rs.s2, vertical: Rs.s1),
        decoration: BoxDecoration(
          color: Rs.surfaceLow,
          borderRadius: BorderRadius.circular(Rs.rSm),
          border: Border.all(color: Rs.outline),
        ),
        child: Text(text,
            style: const TextStyle(
                color: Rs.lime,
                fontSize: 12,
                fontWeight: FontWeight.w600)),
      );
}

/// Create form posting the strict `CreateChallenge` contract body.
class _CreateChallengeSheet extends StatefulWidget {
  const _CreateChallengeSheet({required this.service});

  final SocialService service;

  @override
  State<_CreateChallengeSheet> createState() =>
      _CreateChallengeSheetState();
}

class _CreateChallengeSheetState extends State<_CreateChallengeSheet> {
  final _titleCtrl = TextEditingController();
  final _targetCtrl = TextEditingController(text: '10');
  String _goalType = 'sessions';
  String _joinPolicy = 'friends';
  DateTime _startsAt = DateTime.now();
  DateTime _endsAt = DateTime.now().add(const Duration(days: 14));
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _titleCtrl.dispose();
    _targetCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickDate({required bool start}) async {
    final initial = start ? _startsAt : _endsAt;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked == null) return;
    setState(() {
      if (start) {
        _startsAt = picked;
        if (_endsAt.isBefore(_startsAt)) {
          _endsAt = _startsAt.add(const Duration(days: 1));
        }
      } else {
        _endsAt = picked;
      }
    });
  }

  Future<void> _save() async {
    final title = _titleCtrl.text.trim();
    final target = int.tryParse(_targetCtrl.text.trim());
    if (title.isEmpty) {
      setState(() => _error = 'Give the challenge a name.');
      return;
    }
    if (target == null || target < 1 || target > 1000000) {
      setState(() => _error = 'Target must be a whole number 1–1,000,000.');
      return;
    }
    if (!_endsAt.isAfter(_startsAt)) {
      setState(() => _error = 'End date must be after the start date.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.service.createChallenge(
        title: title,
        goalType: _goalType,
        goalTarget: target,
        joinPolicy: _joinPolicy,
        startsAt: _startsAt,
        endsAt: _endsAt,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.fieldErrors.values.isNotEmpty
            ? e.fieldErrors.values.join('\n')
            : e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.toString();
      });
    }
  }

  String _fmt(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.all(Rs.s5),
      children: [
        const Text('New challenge',
            style:
                TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
        const SizedBox(height: Rs.s4),
        Semantics(
          label: 'Challenge name',
          textField: true,
          child: TextField(
            controller: _titleCtrl,
            decoration: _deco('Name'),
          ),
        ),
        const SizedBox(height: Rs.s3),
        Row(children: [
          Expanded(
            child: Semantics(
              label: 'Metric',
              child: DropdownButtonFormField<String>(
                initialValue: _goalType,
                decoration: _deco('Metric'),
                dropdownColor: Rs.surface,
                items: const [
                  DropdownMenuItem(
                      value: 'sessions', child: Text('Sessions')),
                  DropdownMenuItem(
                      value: 'reps', child: Text('Reps')),
                ],
                onChanged: (v) =>
                    setState(() => _goalType = v ?? 'sessions'),
              ),
            ),
          ),
          const SizedBox(width: Rs.s3),
          Expanded(
            child: Semantics(
              label: 'Goal target',
              textField: true,
              child: TextField(
                controller: _targetCtrl,
                keyboardType: TextInputType.number,
                decoration: _deco('Target'),
              ),
            ),
          ),
        ]),
        const SizedBox(height: Rs.s3),
        Semantics(
          label: 'Who can join',
          child: DropdownButtonFormField<String>(
            initialValue: _joinPolicy,
            decoration: _deco('Who can join'),
            dropdownColor: Rs.surface,
            items: const [
              DropdownMenuItem(
                  value: 'friends', child: Text('Friends')),
              DropdownMenuItem(
                  value: 'invite', child: Text('Invite only')),
            ],
            onChanged: (v) =>
                setState(() => _joinPolicy = v ?? 'friends'),
          ),
        ),
        const SizedBox(height: Rs.s3),
        Row(children: [
          Expanded(
            child: _DateField(
              label: 'Starts',
              value: _fmt(_startsAt),
              onTap: () => _pickDate(start: true),
            ),
          ),
          const SizedBox(width: Rs.s3),
          Expanded(
            child: _DateField(
              label: 'Ends',
              value: _fmt(_endsAt),
              onTap: () => _pickDate(start: false),
            ),
          ),
        ]),
        if (_error != null) ...[
          const SizedBox(height: Rs.s3),
          Text(_error!, style: const TextStyle(color: Rs.danger)),
        ],
        const SizedBox(height: Rs.s4),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'Creating…' : 'Create challenge'),
          ),
        ),
        const SizedBox(height: Rs.s3),
      ],
    );
  }

  InputDecoration _deco(String label) => InputDecoration(
        labelText: label,
        filled: true,
        fillColor: Rs.surfaceLow,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Rs.rLg),
          borderSide: const BorderSide(color: Rs.outline),
        ),
      );
}

class _DateField extends StatelessWidget {
  const _DateField(
      {required this.label, required this.value, required this.onTap});

  final String label;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '$label date, $value',
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(Rs.rLg),
        onTap: onTap,
        child: Container(
          height: Rs.minTarget,
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: Rs.s3),
          decoration: BoxDecoration(
            color: Rs.surfaceLow,
            borderRadius: BorderRadius.circular(Rs.rLg),
            border: Border.all(color: Rs.outline),
          ),
          child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: const TextStyle(
                        color: Rs.textSecondary, fontSize: 11)),
                Text(value,
                    style:
                        const TextStyle(fontWeight: FontWeight.w700)),
              ]),
        ),
      ),
    );
  }
}
