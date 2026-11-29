import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:repsense_mobile/core/api/repsense_api.dart';
import 'package:repsense_mobile/core/auth/auth.dart';
import 'package:repsense_mobile/design/theme.dart';
import 'package:repsense_mobile/features/profile/profile_screen.dart';
import 'package:repsense_mobile/features/progress/achievements_screen.dart';
import 'package:repsense_mobile/features/progress/progress_screen.dart';
import 'package:repsense_mobile/features/progress/progress_service.dart';
import 'package:repsense_mobile/features/settings/settings_screen.dart';
import 'package:repsense_mobile/features/settings/settings_service.dart';
import 'package:repsense_mobile/features/social/challenges_screen.dart';
import 'package:repsense_mobile/features/social/social_screen.dart';
import 'package:repsense_mobile/features/social/social_service.dart';

// Same seam as screens_test.dart: real RepSenseApi + real signed-in
// AuthClient over an in-memory HttpClient, so tests exercise the real
// getJson/postJson/putJson envelope + ApiError path and can assert on wire
// payloads and headers (e.g. the quoted If-Match version).

class _Wire {
  _Wire(this.method, this.uri, this.bodyText, this.headers);
  final String method;
  final Uri uri;
  final String bodyText;
  final Map<String, String> headers;

  Map<String, dynamic> get body =>
      bodyText.isEmpty ? {} : Map<String, dynamic>.from(jsonDecode(bodyText) as Map);
}

class _Reply {
  const _Reply(this.status, this.body);
  final int status;
  final Map<String, dynamic> body;
}

class _FakeHeaders extends Fake implements HttpHeaders {
  final _values = <String, List<String>>{};

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _values[name.toLowerCase()] = [if (value is List) ...value.map((v) => '$v') else '$value'];
  }

  @override
  String? value(String name) => _values[name.toLowerCase()]?.first;

  Map<String, String> flatten() =>
      {for (final e in _values.entries) e.key: e.value.join(',')};
}

class _FakeRequest extends Fake implements HttpClientRequest {
  _FakeRequest(this.method, this.uri, this.headers, this._respond);

  @override
  final String method;

  @override
  final Uri uri;

  @override
  final HttpHeaders headers;

  final _buffer = StringBuffer();
  final _Reply Function(_FakeRequest) _respond;

  @override
  void write(Object? obj) => _buffer.write(obj);

  @override
  Future<HttpClientResponse> close() async {
    final reply = _respond(this);
    return _FakeResponse(reply.status, utf8.encode(jsonEncode(reply.body)));
  }
}

class _FakeResponse extends Fake implements HttpClientResponse {
  _FakeResponse(this.statusCode, List<int> bytes) : _stream = Stream.value(bytes);

  @override
  final int statusCode;

  final Stream<List<int>> _stream;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) =>
      _stream.listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);
}

class _FakeHttpClient extends Fake implements HttpClient {
  _FakeHttpClient(this._onSend);

  final _Reply Function(_Wire wire) _onSend;
  final sent = <_Wire>[];

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    final headers = _FakeHeaders();
    return _FakeRequest(method, url, headers, (req) {
      final wire = _Wire(method, url, req._buffer.toString(), headers.flatten());
      sent.add(wire);
      return _onSend(wire);
    });
  }

  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);

  @override
  void close({bool force = false}) {}
}

Map<String, dynamic> _tokenBody() => {
      'access_token': 'access-1',
      'refresh_token': 'refresh-1',
      'expires_in': 3600,
      'token_type': 'bearer',
      'user': {'id': 'u-1', 'email': 'dev@local.test'},
    };

Map<String, dynamic> _envelope(Object? data) =>
    {'data': data, 'version': 0, 'request_id': 'req-test'};

const _friendId = 'aaaaaaaa-1111-2222-3333-444444444444';
const _requesterId = 'bbbbbbbb-1111-2222-3333-444444444444';
const _outgoingId = 'cccccccc-1111-2222-3333-444444444444';

Map<String, dynamic> _friendsView() => {
      'friends': [
        {'id': 'fs-1', 'friend_id': _friendId, 'since': '2026-02-01T00:00:00Z'},
      ],
      'incoming': [
        {'id': 'fs-2', 'from': _requesterId, 'requested_at': '2026-03-01T09:00:00Z'},
      ],
      'outgoing': [
        {'id': 'fs-3', 'to': _outgoingId, 'requested_at': '2026-03-01T10:00:00Z'},
      ],
      'blocked': const [],
    };

List<Map<String, dynamic>> _challenges({required bool joined}) => [
      {
        'id': 'c-1',
        'owner_id': 'u-owner',
        'title': 'March sessions',
        'goal_type': 'sessions',
        'goal_target': 8,
        'join_policy': 'friends',
        'status': 'active',
        'starts_at': '2026-03-01T00:00:00Z',
        'ends_at': '2026-03-31T00:00:00Z',
        'version': 1,
        'my_status': joined ? 'joined' : null,
      },
    ];

Map<String, dynamic> _categories({bool hydration = false}) => {
      'workout_reminders': true,
      'recovery_reminders': true,
      'hydration_reminders': hydration,
      'weekly_report': true,
      'prs': true,
      'achievements': true,
      'challenge_updates': true,
      'friend_activity': true,
      'security': true,
    };

Map<String, dynamic> _prefs({int version = 2, bool hydration = false}) => {
      'categories': _categories(hydration: hydration),
      'quiet_hours': {'start': '22:00', 'end': '07:00'},
      'timezone': 'Europe/Berlin',
      'push_enabled': true,
      'version': version,
    };

final _streak = {'weeks': const [], 'streakWeeks': 0};
final _progress = {'weekly_volume': const [], 'records': const []};

final _achievements = {
  'earned': [
    {'code': 'first-workout', 'earned_at': '2026-03-01T11:00:00Z'},
  ],
  'available': [
    {'code': 'ten-workouts', 'name': 'Ten workouts', 'description': 'Complete ten workouts', 'category': 'milestone'},
    {'code': 'first-workout', 'name': 'First workout', 'description': 'Complete a workout', 'category': 'milestone'},
  ],
};

void main() {
  late _FakeHttpClient http;
  late AuthClient auth;
  late RepSenseApi api;

  // Mutable fake state.
  var joined = false;
  var conflictOnce = false;

  setUp(() async {
    joined = false;
    conflictOnce = false;
    http = _FakeHttpClient((wire) {
      if (wire.uri.path == '/auth/v1/token') return _Reply(200, _tokenBody());
      if (wire.uri.host == 'fake.api.test') {
        return switch ('${wire.method} ${wire.uri.path}') {
          'GET /v1/friends' => _Reply(200, _envelope(_friendsView())),
          'POST /v1/friends/requests' =>
            const _Reply(201, {'data': {'id': 'fs-new'}, 'version': 1, 'request_id': 'r'}),
          'POST /v1/friendships/fs-2/accept' =>
            _Reply(200, _envelope({'id': 'fs-2', 'status': 'accepted'})),
          'POST /v1/friendships/fs-2/decline' =>
            _Reply(200, _envelope({'id': 'fs-2', 'status': 'declined'})),
          'POST /v1/me/visibility' =>
            _Reply(200, _envelope({'visibility': wire.body['visibility']})),
          'GET /v1/challenges' =>
            _Reply(200, _envelope(_challenges(joined: joined))),
          'POST /v1/challenges/c-1/join' => () {
              joined = true;
              return _Reply(200, _envelope({'challenge_id': 'c-1', 'status': 'joined'}));
            }(),
          'POST /v1/challenges/c-1/leave' => () {
              joined = false;
              return _Reply(200, _envelope({'challenge_id': 'c-1', 'status': 'left'}));
            }(),
          'GET /v1/challenges/c-1/progress' => _Reply(200, _envelope({
                'challenge_id': 'c-1',
                'progress': [
                  {'member_id': _friendId, 'value': 5},
                  {'member_id': _requesterId, 'value': 3},
                ],
              })),
          'GET /v1/streak' => _Reply(200, _envelope(_streak)),
          'GET /v1/progress' => _Reply(200, _envelope(_progress)),
          'GET /v1/achievements' => _Reply(200, _envelope(_achievements)),
          'GET /v1/notifications/preferences' =>
            _Reply(200, _envelope(_prefs())),
          'PUT /v1/notifications/preferences' => conflictOnce
              ? () {
                  conflictOnce = false;
                  return const _Reply(409, {
                    'code': 'conflict',
                    'message': 'Stale version',
                    'current': {
                      'categories': {
                        'workout_reminders': false,
                        'recovery_reminders': true,
                        'hydration_reminders': false,
                        'weekly_report': true,
                        'prs': true,
                        'achievements': true,
                        'challenge_updates': true,
                        'friend_activity': true,
                        'security': true,
                      },
                      'quiet_hours': null,
                      'timezone': 'UTC',
                      'push_enabled': true,
                      'version': 5,
                    },
                  });
                }()
              : _Reply(200, _envelope({
                  ...wire.body,
                  'version': 3,
                })),
          _ => const _Reply(404, {'code': 'not_found', 'message': 'nope'}),
        };
      }
      return const _Reply(400, {'error_code': 'unexpected', 'msg': 'nope'});
    });
    auth = AuthClient(
      baseUrl: 'http://fake.auth.test/auth/v1',
      store: MemorySessionStore(),
      clientFactory: () => http,
    );
    await auth.signIn('dev@local.test', 'hunter22');
    api = RepSenseApi(
      baseUrl: 'http://fake.api.test',
      auth: auth,
      clientFactory: () => http,
    );
  });

  Widget shell(Widget child) => MaterialApp(
        theme: buildTheme(),
        home: Scaffold(body: child),
      );

  List<_Wire> wires(String methodAndPath) => http.sent
      .where((w) => '${w.method} ${w.uri.path}' == methodAndPath)
      .toList();

  /// Scrolls the feature ListView until [finder] mounts, then centers it.
  /// Gesture-free via [ScrollablePosition.jumpTo]: a TextField sitting under
  /// the drag start point claims the vertical scroll gesture in tests, which
  /// makes drag-based scrollUntilVisible stall mid-list. The first matching
  /// Scrollable is the vertical ListView (tree order).
  Future<void> reveal(WidgetTester tester, Finder finder) async {
    if (finder.evaluate().isEmpty) {
      final st =
          tester.state<ScrollableState>(find.byType(Scrollable).first);
      for (var i = 0; i < 60 && finder.evaluate().isEmpty; i++) {
        final next = st.position.pixels + 200;
        if (next > st.position.maxScrollExtent) break;
        st.position.jumpTo(next);
        await tester.pump();
      }
      for (var i = 0; i < 60 && finder.evaluate().isEmpty; i++) {
        final next = st.position.pixels - 200;
        if (next < 0) break;
        st.position.jumpTo(next);
        await tester.pump();
      }
    }
    if (finder.evaluate().isNotEmpty) {
      await tester.ensureVisible(finder.first);
    }
    await tester.pump();
  }

  group('SocialScreen', () {
    testWidgets('friends render; accept posts to the accept endpoint',
        (tester) async {
      await tester.pumpWidget(shell(SocialScreen(service: SocialService(api))));
      await tester.pumpAndSettle();

      expect(find.text('Friends'), findsWidgets);
      await reveal(tester, find.text('Accept'));
      expect(find.text('Requests'), findsOneWidget);

      await tester.tap(find.text('Accept'));
      await tester.pumpAndSettle();

      final post = wires('POST /v1/friendships/fs-2/accept');
      expect(post, hasLength(1));
      expect(post.single.headers['idempotency-key'], isNotNull);
      // The list refetches so it always shows server truth.
      expect(wires('GET /v1/friends').length, greaterThanOrEqualTo(2));

      await reveal(tester, find.text('Pending — awaiting response'));
      expect(find.text('Pending — awaiting response'), findsOneWidget);
    });

    testWidgets('decline posts to the decline endpoint', (tester) async {
      await tester.pumpWidget(shell(SocialScreen(service: SocialService(api))));
      await tester.pumpAndSettle();

      await reveal(tester, find.text('Decline'));
      await tester.tap(find.text('Decline'));
      await tester.pumpAndSettle();
      expect(wires('POST /v1/friendships/fs-2/decline'), hasLength(1));
    });

    testWidgets('visibility segment posts {visibility: friends}',
        (tester) async {
      await tester.pumpWidget(shell(SocialScreen(service: SocialService(api))));
      await tester.pumpAndSettle();

      await tester.tap(find.descendant(
        of: find.byType(SegmentedButton<String>),
        matching: find.text('Friends'),
      ));
      await tester.pumpAndSettle();

      final post = wires('POST /v1/me/visibility').single;
      expect(post.body, {'visibility': 'friends'});
    });

    testWidgets('add friend validates uuid then posts the request',
        (tester) async {
      await tester.pumpWidget(shell(SocialScreen(service: SocialService(api))));
      await tester.pumpAndSettle();

      // Disabled search field is honest, not wired to a fake endpoint.
      expect(find.textContaining('Search isn’t available yet'),
          findsOneWidget);

      // The friend-id field is the second TextField (first is disabled search).
      final field = find.byType(TextField).at(1);
      await tester.enterText(field, 'not-a-uuid');
      await tester.tap(find.text('Send request'));
      await tester.pump();
      expect(find.textContaining('Enter a valid user id'), findsOneWidget);
      expect(wires('POST /v1/friends/requests'), isEmpty);

      const valid = 'dddddddd-1111-2222-3333-444444444444';
      await tester.enterText(field, valid);
      await tester.tap(find.text('Send request'));
      await tester.pumpAndSettle();

      final post = wires('POST /v1/friends/requests').single;
      expect(post.body['friend_id'], valid);
      expect(post.body['id'], isA<String>());
    });
  });

  group('ChallengesScreen', () {
    testWidgets('join posts then shows joined state; leaderboard renders',
        (tester) async {
      await tester.pumpWidget(
          shell(ChallengesScreen(service: SocialService(api))));
      await tester.pumpAndSettle();

      expect(find.text('March sessions'), findsOneWidget);
      expect(find.text('Goal: 8 sessions • friends access'), findsOneWidget);

      await tester.tap(find.text('Join'));
      await tester.pumpAndSettle();
      expect(wires('POST /v1/challenges/c-1/join'), hasLength(1));
      // Refetched server truth: my_status is now joined -> Leave button.
      expect(find.text('Leave'), findsOneWidget);

      await tester.tap(find.text('Leaderboard'));
      await tester.pumpAndSettle();
      expect(wires('GET /v1/challenges/c-1/progress'), hasLength(1));
      expect(find.text('#1'), findsOneWidget);
      expect(find.text('#2'), findsOneWidget);
      expect(find.text('5 / 8'), findsOneWidget);
      expect(find.text('3 / 8'), findsOneWidget);
    });
  });

  group('AchievementsScreen', () {
    testWidgets('grid renders earned first, then locked', (tester) async {
      await tester.pumpWidget(
          shell(AchievementsScreen(service: ProgressService(api))));
      await tester.pumpAndSettle();

      expect(find.text('1 of 2 earned'), findsOneWidget);
      expect(find.text('First workout'), findsOneWidget);
      expect(find.text('Ten workouts'), findsOneWidget);

      // Earned tile precedes the locked one in the grid.
      final earned = tester.getTopLeft(find.text('First workout'));
      final locked = tester.getTopLeft(find.text('Ten workouts'));
      expect(earned.dy, lessThanOrEqualTo(locked.dy));
      if (earned.dy == locked.dy) {
        expect(earned.dx, lessThan(locked.dx));
      }
    });
  });

  group('SettingsScreen', () {
    testWidgets('loads prefs; save PUTs body with quoted If-Match header',
        (tester) async {
      await tester.pumpWidget(shell(
          SettingsScreen(service: NotificationPrefsService(api))));
      await tester.pumpAndSettle();

      expect(wires('GET /v1/notifications/preferences'), hasLength(1));
      // All nine category switches render; hydration is off in the fixture.
      for (final (_, label) in kNotificationCategories) {
        await reveal(tester, find.text(label));
        expect(find.text(label), findsWidgets);
      }
      await reveal(tester, find.text('22:00'));
      expect(find.text('07:00'), findsOneWidget);

      // Flip hydration on, then save.
      await reveal(tester, find.text('Hydration reminders'));
      await tester.tap(find.text('Hydration reminders'));
      await tester.pumpAndSettle();
      await reveal(tester, find.text('Save preferences'));
      await tester.tap(find.text('Save preferences'));
      await tester.pumpAndSettle();

      final put = wires('PUT /v1/notifications/preferences').single;
      expect(put.headers['if-match'], '"2"');
      expect(put.body['push_enabled'], true);
      expect(put.body['timezone'], 'Europe/Berlin');
      expect(put.body['quiet_hours'], {'start': '22:00', 'end': '07:00'});
      expect(
          (put.body['categories'] as Map)['hydration_reminders'], isTrue);
      expect(put.body['categories'], hasLength(9));
    });

    testWidgets('409 surfaces conflict; reload latest then save succeeds',
        (tester) async {
      conflictOnce = true;
      await tester.pumpWidget(shell(
          SettingsScreen(service: NotificationPrefsService(api))));
      await tester.pumpAndSettle();

      await reveal(tester, find.text('Save preferences'));
      await tester.tap(find.text('Save preferences'));
      await tester.pumpAndSettle();

      // Pinned banner — visible without scrolling back to the top.
      expect(find.text('Changed elsewhere'), findsOneWidget);
      expect(wires('PUT /v1/notifications/preferences'), hasLength(1));

      // Adopt the server's current (version 5), then re-save.
      await tester.tap(find.text('Reload latest'));
      await tester.pump();
      await reveal(tester, find.text('Save preferences'));
      await tester.tap(find.text('Save preferences'));
      await tester.pumpAndSettle();

      final puts = wires('PUT /v1/notifications/preferences');
      expect(puts, hasLength(2));
      expect(puts[1].headers['if-match'], '"5"');
      expect(find.text('Changed elsewhere'), findsNothing);
      expect(find.text('Preferences saved.'), findsOneWidget);
    });
  });

  group('wiring', () {
    testWidgets('Progress Social card pushes SocialScreen', (tester) async {
      await tester.pumpWidget(shell(ProgressScreen(
        service: ProgressService(api),
        social: SocialService(api),
      )));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Social'));
      await tester.pumpAndSettle();
      expect(find.byType(SocialScreen), findsOneWidget);
      expect(find.text('Add a friend'), findsOneWidget);
    });

    testWidgets('Profile Settings button pushes SettingsScreen',
        (tester) async {
      await tester.pumpWidget(shell(ProfileScreen(
          auth: auth, prefs: NotificationPrefsService(api))));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(wires('GET /v1/notifications/preferences'), hasLength(1));
    });
  });
}
