/// Social — friends and requests (`GET /v1/friends`), profile visibility
/// (`POST /v1/me/visibility`) and the door into Challenges.
///
/// Honesty notes:
/// * The API has no user-search/lookup endpoint, so "search by name" is
///   rendered disabled with the reason stated — a friend request can only be
///   sent by the friend's user id (uuid), which IS a live endpoint.
/// * Visibility is write-only server-side (no GET), so the segmented control
///   starts unselected rather than pretending a current value.
/// * There are no profile endpoints either, so people are shown by a
///   shortened user id — never an invented display name.
library;

import 'package:flutter/material.dart';

import '../../core/api/repsense_api.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import 'challenges_screen.dart';
import 'social_service.dart';

class SocialScreen extends StatefulWidget {
  const SocialScreen({super.key, this.service});

  /// Null only when no [RepSenseApi] was wired; renders "not connected".
  final SocialService? service;

  @override
  State<SocialScreen> createState() => _SocialScreenState();
}

class _SocialScreenState extends State<SocialScreen> {
  FriendsView? _friends;
  String? _error;
  bool _loading = false;

  /// Unknown until the user picks one — the visibility endpoint is write-only.
  String? _visibility;
  bool _visibilityBusy = false;

  final _friendIdCtrl = TextEditingController();
  String? _friendIdError;
  bool _sendingRequest = false;

  /// Pair ids currently mid-mutation so buttons can't double-fire.
  final _busy = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _friendIdCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final service = widget.service;
    if (service == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final friends = await service.fetchFriends();
      if (!mounted) return;
      setState(() {
        _friends = friends;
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

  /// Runs one mutation then refetches so the lists always show server truth.
  Future<void> _mutate(String key, Future<void> Function() action) async {
    setState(() => _busy.add(key));
    try {
      await action();
      if (!mounted) return;
      await _load();
    } on ApiError catch (e) {
      _toast(e.message);
    } catch (e) {
      _toast(e.toString());
    } finally {
      if (mounted) setState(() => _busy.remove(key));
    }
  }

  Future<void> _setVisibility(String v) async {
    final service = widget.service;
    if (service == null) return;
    setState(() => _visibilityBusy = true);
    try {
      final applied = await service.setVisibility(v);
      if (!mounted) return;
      setState(() => _visibility = applied);
    } on ApiError catch (e) {
      _toast(e.message);
    } catch (e) {
      _toast(e.toString());
    } finally {
      if (mounted) setState(() => _visibilityBusy = false);
    }
  }

  Future<void> _sendRequest() async {
    final service = widget.service;
    if (service == null) return;
    final id = _friendIdCtrl.text.trim();
    if (!uuidPattern.hasMatch(id)) {
      setState(() =>
          _friendIdError = 'Enter a valid user id (uuid, e.g. 123e4567-…).');
      return;
    }
    setState(() {
      _friendIdError = null;
      _sendingRequest = true;
    });
    try {
      await service.sendFriendRequest(id);
      if (!mounted) return;
      _friendIdCtrl.clear();
      _toast('Friend request sent.');
      await _load();
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() =>
          _friendIdError = e.fieldErrors['friend_id'] ?? e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _friendIdError = e.toString());
    } finally {
      if (mounted) setState(() => _sendingRequest = false);
    }
  }

  Future<void> _showActivity(FriendEntry friend) async {
    final service = widget.service;
    if (service == null) return;
    try {
      final activity = await service.fetchFriendActivity(friend.friendId);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: Rs.surfaceLow,
          title: Text('${shortUserId(friend.friendId)} activity'),
          content: SizedBox(
            width: double.maxFinite,
            child: activity.recentSessions.isEmpty
                ? const Text(
                    'No shared sessions yet — or their visibility is private.',
                    style: TextStyle(color: Rs.textSecondary))
                : ListView(shrinkWrap: true, children: [
                    Text('${activity.completedSessions} completed sessions',
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: Rs.s3),
                    for (final s in activity.recentSessions)
                      Padding(
                        padding: const EdgeInsets.only(bottom: Rs.s2),
                        child: Text('${s.title} • ${s.status}',
                            style:
                                const TextStyle(color: Rs.textSecondary)),
                      ),
                  ]),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Close')),
          ],
        ),
      );
    } on ApiError catch (e) {
      _toast(e.message);
    } catch (e) {
      _toast(e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.service == null) {
      return const SafeArea(
        child: Center(
          child: RsUnavailable(
            icon: Icons.cloud_off_outlined,
            title: 'Social not connected',
            subtitle: 'No API client is configured for this session.',
          ),
        ),
      );
    }
    if (_loading && _friends == null) {
      return const SafeArea(child: RsLoading(label: 'Loading friends'));
    }
    if (_error != null && _friends == null) {
      return SafeArea(child: RsErrorView(message: _error!, onRetry: _load));
    }
    final friends = _friends;
    if (friends == null) return const SizedBox.shrink();

    return SafeArea(
      child: RefreshIndicator(
        color: Rs.lime,
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.all(Rs.s4), children: [
          const Text('Friends',
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
          const SizedBox(height: Rs.s4),
          _VisibilityCard(
            visibility: _visibility,
            busy: _visibilityBusy,
            onSelect: _setVisibility,
          ),
          const SizedBox(height: Rs.s3),
          _AddFriendCard(
            controller: _friendIdCtrl,
            error: _friendIdError,
            sending: _sendingRequest,
            onChanged: (_) =>
                setState(() => _friendIdError = null),
            onSend: _sendRequest,
          ),
          const SizedBox(height: Rs.s3),
          _ChallengesNavCard(onTap: () {
            final service = widget.service;
            if (service == null) return;
            Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => ChallengesScreen(service: service)));
          }),
          const SizedBox(height: Rs.s4),
          if (friends.isEmpty)
            const RsUnavailable(
              icon: Icons.group_outlined,
              title: 'No friends yet',
              subtitle:
                  'Send a request by user id above — when they accept, they appear here.',
            )
          else ...[
            if (friends.incoming.isNotEmpty) ...[
              const _SectionTitle('Requests'),
              for (final r in friends.incoming)
                _IncomingTile(
                  request: r,
                  busy: _busy.contains(r.id),
                  onAccept: () => _mutate(
                      r.id,
                      () => widget.service!
                          .respondToRequest(r.id, accept: true)),
                  onDecline: () => _mutate(
                      r.id,
                      () => widget.service!
                          .respondToRequest(r.id, accept: false)),
                ),
              const SizedBox(height: Rs.s3),
            ],
            if (friends.friends.isNotEmpty) ...[
              const _SectionTitle('Friends'),
              for (final f in friends.friends)
                _FriendTile(
                  friend: f,
                  busy: _busy.contains(f.id),
                  onActivity: () => _showActivity(f),
                  onRemove: () => _mutate(
                      f.id, () => widget.service!.revokeFriendship(f.id)),
                  onBlock: () => _mutate(
                      f.id, () => widget.service!.blockFriendship(f.id)),
                ),
              const SizedBox(height: Rs.s3),
            ],
            if (friends.outgoing.isNotEmpty) ...[
              const _SectionTitle('Sent requests'),
              for (final r in friends.outgoing)
                RsCard(
                  semanticLabel:
                      'Request to ${shortUserId(r.toId)} pending',
                  child: Row(children: [
                    const Icon(Icons.schedule, color: Rs.textSecondary),
                    const SizedBox(width: Rs.s2),
                    Expanded(child: Text(shortUserId(r.toId))),
                    const Text('Pending — awaiting response',
                        style: TextStyle(
                            color: Rs.textSecondary, fontSize: 12)),
                  ]),
                ),
              const SizedBox(height: Rs.s3),
            ],
            if (friends.blocked.isNotEmpty) ...[
              const _SectionTitle('Blocked'),
              for (final b in friends.blocked)
                RsCard(
                  semanticLabel: 'Blocked ${shortUserId(b.blockedId)}',
                  child: Row(children: [
                    const Icon(Icons.block, color: Rs.danger),
                    const SizedBox(width: Rs.s2),
                    Text(shortUserId(b.blockedId)),
                  ]),
                ),
            ],
          ],
          const SizedBox(height: Rs.s6),
        ]),
      ),
    );
  }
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

/// Write-only visibility control — the API exposes no GET for this setting,
/// so no segment is pre-selected; the chosen value is the POSTed truth.
class _VisibilityCard extends StatelessWidget {
  const _VisibilityCard({
    required this.visibility,
    required this.busy,
    required this.onSelect,
  });

  final String? visibility;
  final bool busy;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return RsCard(
      semanticLabel:
          'Profile visibility, currently ${visibility ?? 'not set'}',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.visibility_outlined, color: Rs.lime),
          const SizedBox(width: Rs.s2),
          const Expanded(
            child: Text('Who can see my activity',
                style:
                    TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          ),
          if (busy)
            const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: Rs.lime)),
        ]),
        const SizedBox(height: Rs.s3),
        Semantics(
          label: 'Visibility setting',
          child: SizedBox(
            width: double.infinity,
            child: SegmentedButton<String>(
              segments: const [
                ButtonSegment(
                    value: 'private',
                    label: Text('Private'),
                    icon: Icon(Icons.lock_outline)),
                ButtonSegment(
                    value: 'friends',
                    label: Text('Friends'),
                    icon: Icon(Icons.group_outlined)),
              ],
              selected: {?visibility},
              emptySelectionAllowed: true,
              showSelectedIcon: false,
              onSelectionChanged:
                  busy ? null : (s) => onSelect(s.first),
            ),
          ),
        ),
        const SizedBox(height: Rs.s2),
        const Text(
            'Private hides activity from everyone; Friends shares it with accepted friends.',
            style: TextStyle(color: Rs.textSecondary, fontSize: 12)),
      ]),
    );
  }
}

class _AddFriendCard extends StatelessWidget {
  const _AddFriendCard({
    required this.controller,
    required this.error,
    required this.sending,
    required this.onChanged,
    required this.onSend,
  });

  final TextEditingController controller;
  final String? error;
  final bool sending;
  final ValueChanged<String> onChanged;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    return RsCard(
      semanticLabel: 'Add a friend',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Add a friend',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        const SizedBox(height: Rs.s3),
        // No user-search endpoint exists — disabled on purpose, never faked.
        Semantics(
          label: 'Search by name, not available yet',
          textField: true,
          child: TextField(
            enabled: false,
            decoration: InputDecoration(
              hintText: 'Search by name',
              prefixIcon: const Icon(Icons.search_off_outlined),
              filled: true,
              fillColor: Rs.surfaceLow,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(Rs.rLg),
                borderSide: const BorderSide(color: Rs.outline),
              ),
            ),
          ),
        ),
        const SizedBox(height: Rs.s1),
        const Text(
            'Search isn’t available yet — the API has no user lookup. Ask your friend for their user id and paste it below.',
            style: TextStyle(color: Rs.textSecondary, fontSize: 12)),
        const SizedBox(height: Rs.s3),
        Semantics(
          label: 'Friend user id',
          textField: true,
          child: TextField(
            controller: controller,
            keyboardType: TextInputType.text,
            autocorrect: false,
            decoration: InputDecoration(
              hintText: 'Friend’s user id (uuid)',
              errorText: error,
              filled: true,
              fillColor: Rs.surfaceLow,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(Rs.rLg),
                borderSide: const BorderSide(color: Rs.outline),
              ),
            ),
            onChanged: onChanged,
            onSubmitted: (_) => onSend(),
          ),
        ),
        const SizedBox(height: Rs.s3),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: sending ? null : onSend,
            icon: sending
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Rs.onLime))
                : const Icon(Icons.person_add_alt),
            label: const Text('Send request'),
          ),
        ),
      ]),
    );
  }
}

class _ChallengesNavCard extends StatelessWidget {
  const _ChallengesNavCard({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => RsCard(
        semanticLabel: 'Open challenges',
        onTap: onTap,
        child: const Row(children: [
          Icon(Icons.emoji_events_outlined, color: Rs.lime),
          SizedBox(width: Rs.s2),
          Expanded(
            child: Text('Challenges',
                style:
                    TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          ),
          Icon(Icons.chevron_right, color: Rs.textSecondary),
        ]),
      );
}

class _IncomingTile extends StatelessWidget {
  const _IncomingTile({
    required this.request,
    required this.busy,
    required this.onAccept,
    required this.onDecline,
  });

  final IncomingRequest request;
  final bool busy;
  final VoidCallback onAccept;
  final VoidCallback onDecline;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: Rs.s2),
      child: RsCard(
        semanticLabel: 'Friend request from ${shortUserId(request.fromId)}',
        child: Column(children: [
          Row(children: [
            const Icon(Icons.person_outline, color: Rs.lime),
            const SizedBox(width: Rs.s2),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(shortUserId(request.fromId),
                        style:
                            const TextStyle(fontWeight: FontWeight.w700)),
                    const Text('wants to be friends',
                        style: TextStyle(
                            color: Rs.textSecondary, fontSize: 12)),
                  ]),
            ),
          ]),
          const SizedBox(height: Rs.s3),
          Row(children: [
            Expanded(
              child: FilledButton(
                onPressed: busy ? null : onAccept,
                child: const Text('Accept'),
              ),
            ),
            const SizedBox(width: Rs.s3),
            Expanded(
              child: SizedBox(
                height: Rs.minTarget,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Rs.text,
                    side: const BorderSide(color: Rs.outline),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(Rs.rLg)),
                  ),
                  onPressed: busy ? null : onDecline,
                  child: const Text('Decline'),
                ),
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}

class _FriendTile extends StatelessWidget {
  const _FriendTile({
    required this.friend,
    required this.busy,
    required this.onActivity,
    required this.onRemove,
    required this.onBlock,
  });

  final FriendEntry friend;
  final bool busy;
  final VoidCallback onActivity;
  final VoidCallback onRemove;
  final VoidCallback onBlock;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: Rs.s2),
      child: RsCard(
        semanticLabel: 'Friend ${shortUserId(friend.friendId)}',
        child: Row(children: [
          const Icon(Icons.person, color: Rs.lime),
          const SizedBox(width: Rs.s2),
          Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(shortUserId(friend.friendId),
                      style:
                          const TextStyle(fontWeight: FontWeight.w700)),
                  if (friend.since != null)
                    Text('since ${_friendSince(friend.since!)}',
                        style: const TextStyle(
                            color: Rs.textSecondary, fontSize: 12)),
                ]),
          ),
          SizedBox(
            width: Rs.minTarget,
            height: Rs.minTarget,
            child: PopupMenuButton<String>(
              enabled: !busy,
              tooltip: 'Friend actions',
              color: Rs.surface,
              onSelected: (v) => switch (v) {
                'activity' => onActivity(),
                'remove' => onRemove(),
                'block' => onBlock(),
                _ => null,
              },
              itemBuilder: (context) => const [
                PopupMenuItem(
                    value: 'activity', child: Text('View activity')),
                PopupMenuItem(value: 'remove', child: Text('Remove')),
                PopupMenuItem(
                  value: 'block',
                  child: Text('Block',
                      style: TextStyle(color: Rs.danger)),
                ),
              ],
            ),
          ),
        ]),
      ),
    );
  }

  static String _friendSince(DateTime dt) =>
      '${dt.year}-${dt.month.toString().padLeft(2, '0')}-'
      '${dt.day.toString().padLeft(2, '0')}';
}
