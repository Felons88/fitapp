/// Typed access for the social surface: friends (`/v1/friends`,
/// `/v1/friendships/:id/*`, `/v1/me/visibility`, `/v1/friends/:id/activity`)
/// and challenges (`/v1/challenges*`).
///
/// Every method unwraps the `{data, version, request_id}` envelope into typed
/// models so widgets never touch raw JSON. Writes throw [ApiError] on non-2xx;
/// screens own retry/conflict surfacing.
///
/// Contract note: `POST /v1/challenges` takes `{id, title, goal_type,
/// goal_target, join_policy, starts_at, ends_at, invite_ids}` (strict zod
/// schema in packages/contracts/src/social.ts) — there is no `name`/`metric`
/// field; "metric" maps to `goal_type` + `goal_target`.
library;

import '../../core/api/repsense_api.dart';
import '../offline/journal.dart' show newUuid;

/// `8-4-4-4-12` hex uuid — mirrors the server-side zod `Uuid` check so an
/// invalid id can be rejected client-side instead of round-tripping a 422.
final uuidPattern = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');

/// Stable, honest display label for a user id — no profile/display-name
/// endpoint exists, so users are shown by a shortened id, never an invented
/// name.
String shortUserId(String id) =>
    'User ${id.length > 8 ? id.substring(0, 8) : id}';

/// An accepted friendship row (`{id, friend_id, since}`).
class FriendEntry {
  const FriendEntry({required this.id, required this.friendId, this.since});

  /// The friendship-pair id — the `:id` used by accept/decline/revoke/block.
  final String id;

  /// The other user's id.
  final String friendId;
  final DateTime? since;

  factory FriendEntry.fromJson(Map<String, dynamic> j) => FriendEntry(
        id: j['id'] as String? ?? '',
        friendId: j['friend_id'] as String? ?? '',
        since: DateTime.tryParse('${j['since']}'),
      );
}

/// A pending request addressed to me (`{id, from, requested_at}`).
class IncomingRequest {
  const IncomingRequest({required this.id, required this.fromId, this.requestedAt});

  final String id;
  final String fromId;
  final DateTime? requestedAt;

  factory IncomingRequest.fromJson(Map<String, dynamic> j) => IncomingRequest(
        id: j['id'] as String? ?? '',
        fromId: j['from'] as String? ?? '',
        requestedAt: DateTime.tryParse('${j['requested_at']}'),
      );
}

/// A pending request I sent (`{id, to, requested_at}`).
class OutgoingRequest {
  const OutgoingRequest({required this.id, required this.toId, this.requestedAt});

  final String id;
  final String toId;
  final DateTime? requestedAt;

  factory OutgoingRequest.fromJson(Map<String, dynamic> j) => OutgoingRequest(
        id: j['id'] as String? ?? '',
        toId: j['to'] as String? ?? '',
        requestedAt: DateTime.tryParse('${j['requested_at']}'),
      );
}

/// A pair I or the other side blocked (`{id, blocked_id}`).
class BlockedEntry {
  const BlockedEntry({required this.id, required this.blockedId});

  final String id;
  final String blockedId;

  factory BlockedEntry.fromJson(Map<String, dynamic> j) => BlockedEntry(
        id: j['id'] as String? ?? '',
        blockedId: j['blocked_id'] as String? ?? '',
      );
}

/// The four lists `GET /v1/friends` returns.
class FriendsView {
  const FriendsView({
    required this.friends,
    required this.incoming,
    required this.outgoing,
    required this.blocked,
  });

  final List<FriendEntry> friends;
  final List<IncomingRequest> incoming;
  final List<OutgoingRequest> outgoing;
  final List<BlockedEntry> blocked;

  bool get isEmpty =>
      friends.isEmpty && incoming.isEmpty && outgoing.isEmpty && blocked.isEmpty;
}

/// One recent session inside a friend-activity response.
class FriendSession {
  const FriendSession({
    required this.id,
    required this.title,
    required this.status,
    this.startedAt,
    this.endedAt,
  });

  final String id;
  final String title;
  final String status;
  final DateTime? startedAt;
  final DateTime? endedAt;

  factory FriendSession.fromJson(Map<String, dynamic> j) => FriendSession(
        id: j['id'] as String? ?? '',
        title: j['title'] as String? ?? 'Workout',
        status: j['status'] as String? ?? '',
        startedAt: DateTime.tryParse('${j['started_at']}'),
        endedAt: DateTime.tryParse('${j['ended_at']}'),
      );
}

/// `GET /v1/friends/:id/activity` — gated server-side by friendship + the
/// friend's own visibility setting.
class FriendActivity {
  const FriendActivity({
    required this.friendId,
    required this.completedSessions,
    required this.recentSessions,
  });

  final String friendId;
  final int completedSessions;
  final List<FriendSession> recentSessions;
}

/// A challenge row as `GET /v1/challenges` returns it (plus `my_status`).
class Challenge {
  const Challenge({
    required this.id,
    required this.ownerId,
    required this.title,
    required this.goalType,
    required this.goalTarget,
    required this.joinPolicy,
    required this.status,
    this.startsAt,
    this.endsAt,
    required this.version,
    this.myStatus,
  });

  final String id;
  final String ownerId;
  final String title;

  /// `sessions` | `reps`.
  final String goalType;
  final int goalTarget;

  /// `invite` | `friends`.
  final String joinPolicy;

  /// `active` | `ended`.
  final String status;
  final DateTime? startsAt;
  final DateTime? endsAt;
  final int version;

  /// `invited` | `joined` | `left`, or null when I'm not a member.
  final String? myStatus;

  bool get isJoined => myStatus == 'joined';

  factory Challenge.fromJson(Map<String, dynamic> j) => Challenge(
        id: j['id'] as String? ?? '',
        ownerId: j['owner_id'] as String? ?? '',
        title: j['title'] as String? ?? 'Challenge',
        goalType: j['goal_type'] as String? ?? 'sessions',
        goalTarget: (j['goal_target'] as num?)?.toInt() ?? 0,
        joinPolicy: j['join_policy'] as String? ?? 'friends',
        status: j['status'] as String? ?? 'active',
        startsAt: DateTime.tryParse('${j['starts_at']}'),
        endsAt: DateTime.tryParse('${j['ends_at']}'),
        version: (j['version'] as num?)?.toInt() ?? 0,
        myStatus: j['my_status'] as String?,
      );
}

/// One leaderboard row from `GET /v1/challenges/:id/progress`
/// (`{member_id, value}`) — ordered by the server.
class ChallengeProgressEntry {
  const ChallengeProgressEntry({required this.memberId, required this.value});

  final String memberId;
  final double value;
}

/// Typed access to the friends/visibility/challenges endpoints.
class SocialService {
  SocialService(this._api);

  final RepSenseApi _api;

  static List<T> _list<T>(
      Object? data, String key, T Function(Map<String, dynamic>) from) {
    final j = data is Map ? Map<String, dynamic>.from(data) : const <String, dynamic>{};
    return [
      for (final e in (j[key] as List? ?? const []))
        if (e is Map) from(Map<String, dynamic>.from(e)),
    ];
  }

  // ---------- friends ----------

  Future<FriendsView> fetchFriends() async {
    final body = await _api.getJson('/v1/friends');
    final data = body['data'];
    return FriendsView(
      friends: _list(data, 'friends', FriendEntry.fromJson),
      incoming: _list(data, 'incoming', IncomingRequest.fromJson),
      outgoing: _list(data, 'outgoing', OutgoingRequest.fromJson),
      blocked: _list(data, 'blocked', BlockedEntry.fromJson),
    );
  }

  /// Sends a friend request to [friendId] (a user uuid). The contract body is
  /// `{id, friend_id}` — `id` is a client-generated pair id.
  Future<void> sendFriendRequest(String friendId) async {
    await _api.postJson('/v1/friends/requests', {
      'id': newUuid(),
      'friend_id': friendId,
    });
  }

  /// Accept (`true`) or decline (`false`) a pending incoming request by its
  /// friendship-pair [pairId].
  Future<void> respondToRequest(String pairId, {required bool accept}) async {
    await _api.postJson(
        '/v1/friendships/$pairId/${accept ? 'accept' : 'decline'}', const {});
  }

  /// Ends an accepted friendship (`status` → `revoked`).
  Future<void> revokeFriendship(String pairId) async {
    await _api.postJson('/v1/friendships/$pairId/revoke', const {});
  }

  /// Blocks a pending or accepted pair.
  Future<void> blockFriendship(String pairId) async {
    await _api.postJson('/v1/friendships/$pairId/block', const {});
  }

  /// A friend's activity summary — only readable when they share it
  /// (`visibility = 'friends'`); the API enforces that, we don't gate it here.
  Future<FriendActivity> fetchFriendActivity(String friendId) async {
    final body = await _api.getJson('/v1/friends/$friendId/activity');
    final j = body['data'] is Map
        ? Map<String, dynamic>.from(body['data'] as Map)
        : const <String, dynamic>{};
    return FriendActivity(
      friendId: j['friend_id'] as String? ?? friendId,
      completedSessions: (j['completed_sessions'] as num?)?.toInt() ?? 0,
      recentSessions: [
        for (final s in (j['recent_sessions'] as List? ?? const []))
          if (s is Map) FriendSession.fromJson(Map<String, dynamic>.from(s)),
      ],
    );
  }

  /// Upserts my profile visibility (`private` | `friends`). There is no GET
  /// for this setting — the API is write-only here, so the screen treats the
  /// current value as unknown until the user picks one (or a POST answers).
  Future<String> setVisibility(String visibility) async {
    final body = await _api
        .postJson('/v1/me/visibility', {'visibility': visibility});
    final j = body['data'] is Map
        ? Map<String, dynamic>.from(body['data'] as Map)
        : const <String, dynamic>{};
    return j['visibility'] as String? ?? visibility;
  }

  // ---------- challenges ----------

  Future<List<Challenge>> fetchChallenges() async {
    final body = await _api.getJson('/v1/challenges');
    final data = body['data'];
    return [
      for (final e in (data as List? ?? const []))
        if (e is Map) Challenge.fromJson(Map<String, dynamic>.from(e)),
    ];
  }

  /// Creates a challenge I own (server adds me as a `joined` member).
  /// `invite_ids` stays empty — inviting is reserved for accepted friends and
  /// there is no member picker UI yet.
  Future<void> createChallenge({
    required String title,
    required String goalType,
    required int goalTarget,
    required String joinPolicy,
    required DateTime startsAt,
    required DateTime endsAt,
  }) async {
    await _api.postJson('/v1/challenges', {
      'id': newUuid(),
      'title': title,
      'goal_type': goalType,
      'goal_target': goalTarget,
      'join_policy': joinPolicy,
      'starts_at': startsAt.toUtc().toIso8601String(),
      'ends_at': endsAt.toUtc().toIso8601String(),
      'invite_ids': const <String>[],
    });
  }

  Future<void> joinChallenge(String challengeId) async {
    await _api.postJson('/v1/challenges/$challengeId/join', const {});
  }

  Future<void> leaveChallenge(String challengeId) async {
    await _api.postJson('/v1/challenges/$challengeId/leave', const {});
  }

  /// Owner-only endpoint; the screen surfaces [ApiError] (403/409) honestly.
  Future<void> endChallenge(String challengeId) async {
    await _api.postJson('/v1/challenges/$challengeId/end', const {});
  }

  /// Leaderboard rows ordered by the server (member progress RPC).
  Future<List<ChallengeProgressEntry>> fetchChallengeProgress(
      String challengeId) async {
    final body = await _api.getJson('/v1/challenges/$challengeId/progress');
    final j = body['data'] is Map
        ? Map<String, dynamic>.from(body['data'] as Map)
        : const <String, dynamic>{};
    return [
      for (final e in (j['progress'] as List? ?? const []))
        if (e is Map)
          ChallengeProgressEntry(
            memberId: e['member_id'] as String? ?? '',
            value: (e['value'] as num?)?.toDouble() ?? 0,
          ),
    ];
  }
}
