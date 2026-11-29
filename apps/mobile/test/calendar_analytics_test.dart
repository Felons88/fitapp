import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:repsense_mobile/core/api/repsense_api.dart';
import 'package:repsense_mobile/core/auth/auth.dart';
import 'package:repsense_mobile/design/theme.dart';
import 'package:repsense_mobile/features/analytics/analytics_screen.dart';
import 'package:repsense_mobile/features/analytics/analytics_service.dart';
import 'package:repsense_mobile/features/calendar/calendar_screen.dart';
import 'package:repsense_mobile/features/calendar/calendar_service.dart';
import 'package:repsense_mobile/features/library/catalog_service.dart';
import 'package:repsense_mobile/features/progress/progress_screen.dart';
import 'package:repsense_mobile/features/progress/progress_service.dart';

// Same seam as photos_screens_test.dart: real RepSenseApi + real signed-in
// AuthClient over an in-memory HttpClient, so tests exercise the real
// getJson/postJson envelope + ApiError path — and the CalendarService
// PATCH/DELETE transport — with assertions on wire payloads and the quoted
// If-Match header.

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

const _ex1 = '11111111-2222-3333-4444-555555555551';
const _ex2 = '11111111-2222-3333-4444-555555555552';
const _schedId = 'dddddddd-1111-2222-3333-444444444444';
const _workoutId = 'aaaaaaaa-1111-2222-3333-444444444445';

Map<String, dynamic> _entry({
  required String id,
  required String localDate,
  required String title,
  String status = 'planned',
  int version = 2,
}) =>
    {
      'id': id,
      'owner_id': 'u-1',
      'plan_id': null,
      'workout_session_id': null,
      'local_date': localDate,
      'title': title,
      'status': status,
      'reminder_minutes_before': null,
      'version': version,
    };

Map<String, dynamic> _workout({
  required String id,
  required String startedAt,
  String title = 'Push day',
  String status = 'completed',
}) =>
    {
      'id': id,
      'owner_id': 'u-1',
      'title': title,
      'status': status,
      'started_at': startedAt,
      'ended_at': null,
      'version': 1,
    };

final _exercises = [
  {
    'id': _ex1,
    'slug': 'back-squat',
    'name': 'Back Squat',
    'pattern': 'squat',
    'equipment': ['barbell'],
    'difficulty': 'intermediate',
    'instructions': '',
    'camera_tracking_status': 'validated',
    'muscles': [
      {'muscle': 'quads', 'role': 'primary'},
    ],
  },
  {
    'id': _ex2,
    'slug': 'bench-press',
    'name': 'Bench Press',
    'pattern': 'push',
    'equipment': ['barbell'],
    'difficulty': 'beginner',
    'instructions': '',
    'camera_tracking_status': 'unsupported',
    'muscles': [
      {'muscle': 'chest', 'role': 'primary'},
    ],
  },
];

final _streak = {'weeks': const [], 'streakWeeks': 0};
final _progress = {'weekly_volume': const [], 'records': const []};
final _achievements = {'earned': const [], 'available': const []};

void main() {
  late _FakeHttpClient http;
  late AuthClient auth;
  late RepSenseApi api;

  // Mutable fake state.
  var scheduled = <Map<String, dynamic>>[];
  var workouts = <Map<String, dynamic>>[];
  var progression = <String, List<Map<String, dynamic>>>{};
  var volumeWeeks = <Map<String, dynamic>>[];
  var failCalendar = false;

  String monthKey() {
    final now = DateTime.now();
    return '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}';
  }

  /// Local-noon day-5 ISO instant so `started_at.toLocal()` lands on the 5th
  /// in any test-machine timezone.
  String day5StartedAt() =>
      DateTime(DateTime.now().year, DateTime.now().month, 5, 12)
          .toUtc()
          .toIso8601String();

  setUp(() async {
    failCalendar = false;
    scheduled = [
      _entry(id: _schedId, localDate: '${monthKey()}-05', title: 'Leg day'),
    ];
    workouts = [
      _workout(id: _workoutId, startedAt: day5StartedAt()),
    ];
    progression = {
      _ex1: [
        {'date': '2026-02-16', 'e1rm': 100.0, 'bestWeightKg': 90.0, 'reps': 5},
        {'date': '2026-02-23', 'e1rm': 110.0, 'bestWeightKg': 95.0, 'reps': 5},
        {'date': '2026-03-02', 'e1rm': 120.0, 'bestWeightKg': 100.0, 'reps': 5},
      ],
      _ex2: [
        {'date': '2026-03-01', 'e1rm': 80.0, 'bestWeightKg': 70.0, 'reps': 6},
      ],
    };
    volumeWeeks = [
      {'weekStart': '2026-02-16', 'exerciseId': _ex1, 'sets': 10, 'totalReps': 50, 'volumeKg': 4500},
      {'weekStart': '2026-02-23', 'exerciseId': _ex1, 'sets': 12, 'totalReps': 60, 'volumeKg': 5400},
    ];

    http = _FakeHttpClient((wire) {
      if (wire.uri.path == '/auth/v1/token') return _Reply(200, _tokenBody());
      if (wire.uri.host == 'fake.api.test') {
        final key = '${wire.method} ${wire.uri.path}';
        if (key == 'GET /v1/calendar') {
          final month = wire.uri.queryParameters['month'] ?? '';
          return failCalendar
              ? const _Reply(500, {'code': 'internal', 'message': 'calendar unavailable'})
              : _Reply(200, _envelope({
                  'month': month,
                  'scheduled': scheduled,
                  'workouts': workouts,
                }));
        }
        if (key == 'POST /v1/calendar/schedule') {
          scheduled = [
            ...scheduled,
            _entry(
              id: wire.body['id'] as String,
              localDate: wire.body['local_date'] as String,
              title: wire.body['title'] as String,
              version: 1,
            ),
          ];
          return _Reply(201, _envelope(scheduled.last));
        }
        if (key.startsWith('PATCH /v1/calendar/')) {
          final id = key.substring('PATCH /v1/calendar/'.length);
          final i = scheduled.indexWhere((e) => e['id'] == id);
          if (i < 0) {
            return const _Reply(404, {'code': 'not_found', 'message': 'Resource not found'});
          }
          final cur = scheduled[i];
          final match = wire.headers['if-match'];
          if (match != '"${cur['version']}"') {
            return const _Reply(409, {'code': 'conflict', 'message': 'Stale version'});
          }
          final b = wire.body;
          scheduled[i] = {
            ...cur,
            'status': b['status'] ?? cur['status'],
            'local_date': b['local_date'] ?? cur['local_date'],
            'workout_session_id':
                b['workout_session_id'] ?? cur['workout_session_id'],
            'version': (cur['version'] as int) + 1,
          };
          return _Reply(200, _envelope(scheduled[i]));
        }
        if (key.startsWith('DELETE /v1/calendar/')) {
          final id = key.substring('DELETE /v1/calendar/'.length);
          final i = scheduled.indexWhere((e) => e['id'] == id);
          if (i < 0) {
            return const _Reply(404, {'code': 'not_found', 'message': 'Resource not found'});
          }
          final match = wire.headers['if-match'];
          if (match != '"${scheduled[i]['version']}"') {
            return const _Reply(409, {'code': 'conflict', 'message': 'Stale version'});
          }
          scheduled = scheduled.where((e) => e['id'] != id).toList();
          return _Reply(200, _envelope({'id': id, 'deleted': true}));
        }
        if (key == 'GET /v1/analytics/progression') {
          final ex = wire.uri.queryParameters['exercise_id'] ?? '';
          return _Reply(200, _envelope({
            'exercise_id': ex,
            'points': progression[ex] ?? const [],
            'unit': 'kg',
          }));
        }
        if (key == 'GET /v1/analytics/volume') {
          final ex = wire.uri.queryParameters['exercise_id'];
          return _Reply(200, _envelope({
            'weeks': ex == null
                ? volumeWeeks
                : volumeWeeks.where((w) => w['exerciseId'] == ex).toList(),
            'unit': 'kg',
          }));
        }
        if (key == 'GET /v1/exercises') return _Reply(200, _envelope(_exercises));
        return switch (key) {
          'GET /v1/streak' => _Reply(200, _envelope(_streak)),
          'GET /v1/progress' => _Reply(200, _envelope(_progress)),
          'GET /v1/achievements' => _Reply(200, _envelope(_achievements)),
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
        home: child,
      );

  CalendarService calendarService() =>
      CalendarService(api, auth: auth, clientFactory: () => http);

  List<_Wire> wires(String methodAndPath) => http.sent
      .where((w) => '${w.method} ${w.uri.path}' == methodAndPath)
      .toList();

  Future<void> pumpCalendar(WidgetTester tester) async {
    await tester.pumpWidget(shell(CalendarScreen(service: calendarService())));
    await tester.pumpAndSettle();
  }

  group('CalendarScreen', () {
    testWidgets('month renders scheduled + workout markers from the service',
        (tester) async {
      await pumpCalendar(tester);

      final gets = wires('GET /v1/calendar');
      expect(gets, hasLength(1));
      expect(gets.single.uri.queryParameters['month'], monthKey());

      // Day 5 carries both markers in its cell semantics; the titles appear
      // in the day sheet, not crammed into the grid.
      expect(
        find.bySemanticsLabel(
            RegExp('${monthKey()}-05, 1 scheduled, 1 workouts')),
        findsOneWidget,
      );

      await tester.tap(find.text('5'));
      await tester.pumpAndSettle();
      expect(find.text('Leg day'), findsOneWidget);
      expect(find.text('planned'), findsWidgets); // status chip
      expect(find.text('Push day'), findsOneWidget);
      expect(find.textContaining('Trained'), findsOneWidget);
    });

    testWidgets('schedule form POSTs uuid + title + local_date',
        (tester) async {
      await pumpCalendar(tester);

      await tester.tap(find.text('12'));
      await tester.pumpAndSettle();
      expect(find.text('Nothing scheduled or trained this day.'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'Tempo run');
      await tester.tap(find.text('Schedule'));
      await tester.pumpAndSettle();

      final post = wires('POST /v1/calendar/schedule').single;
      expect(post.body['id'],
          matches(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'));
      expect(post.body['local_date'], '${monthKey()}-12');
      expect(post.body['title'], 'Tempo run');
      expect(post.headers['idempotency-key'], isNotNull);

      // Server truth refetched: reopening the day shows the new entry.
      await tester.tap(find.text('12'));
      await tester.pumpAndSettle();
      expect(find.text('Tempo run'), findsOneWidget);
    });

    testWidgets('skip PATCHes status with quoted If-Match', (tester) async {
      await pumpCalendar(tester);
      await tester.tap(find.text('5'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Skip'));
      await tester.pumpAndSettle();

      final patch = wires('PATCH /v1/calendar/$_schedId').single;
      expect(patch.headers['if-match'], '"2"');
      expect(patch.headers['idempotency-key'], isNotNull);
      expect(patch.body['status'], 'skipped');

      // Reloaded entry is now skipped: reopen the day — the chip flips and
      // the planned-only action row (with its Skip button) disappears.
      await tester.tap(find.text('5'));
      await tester.pumpAndSettle();
      expect(find.text('skipped'), findsWidgets); // chip + legend
      expect(find.text('Skip'), findsNothing);
    });

    testWidgets('delete asks for confirmation, then DELETEs with If-Match',
        (tester) async {
      await pumpCalendar(tester);
      await tester.tap(find.text('5'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Delete scheduled session?'), findsOneWidget);
      // Cancel does not send anything.
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(wires('DELETE /v1/calendar/$_schedId'), isEmpty);

      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      final del = wires('DELETE /v1/calendar/$_schedId').single;
      expect(del.headers['if-match'], '"2"');
      expect(del.headers['idempotency-key'], isNotNull);
    });

    testWidgets('error state retries', (tester) async {
      failCalendar = true;
      await pumpCalendar(tester);
      expect(find.text('calendar unavailable'), findsOneWidget);

      failCalendar = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(
          find.bySemanticsLabel(
              RegExp('${monthKey()}-05, 1 scheduled, 1 workouts')),
          findsOneWidget);
    });

    testWidgets('renders an honest not-connected state', (tester) async {
      await tester.pumpWidget(shell(const CalendarScreen(service: null)));
      await tester.pumpAndSettle();
      expect(find.text('Calendar not connected'), findsOneWidget);
    });
  });

  group('AnalyticsScreen', () {
    Future<void> pumpAnalytics(WidgetTester tester) async {
      await tester.pumpWidget(shell(AnalyticsScreen(
        service: AnalyticsService(api),
        catalog: CatalogService(api),
      )));
      await tester.pumpAndSettle();
    }

    testWidgets('empty state says no sets logged yet', (tester) async {
      progression = {};
      volumeWeeks = [];
      await pumpAnalytics(tester);

      expect(find.text('No sets logged yet'), findsNWidgets(2));
      expect(find.text('Back Squat'), findsOneWidget); // auto-picked exercise
    });

    testWidgets('points render the e1RM sparkline + volume bars',
        (tester) async {
      await pumpAnalytics(tester);

      final prog = wires('GET /v1/analytics/progression').single;
      expect(prog.uri.queryParameters['exercise_id'], _ex1);
      final vol = wires('GET /v1/analytics/volume').single;
      expect(vol.uri.queryParameters['exercise_id'], _ex1);

      expect(find.text('kg (est. 1RM) • Epley method'), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp(
            'Estimated 1RM progression chart, 3 points, best 120\\.0 kg')),
        findsOneWidget,
      );
      expect(find.textContaining('Best day: 2026-03-02'), findsOneWidget);
      expect(find.textContaining('100.0 kg × 5 reps'), findsOneWidget);

      expect(
        find.bySemanticsLabel(RegExp('Weekly volume chart, 2 weeks')),
        findsOneWidget,
      );
      expect(find.textContaining('9900 kg total'), findsOneWidget);
      // Sparkline + volume bars are CustomPaint (the dropdown draws some too).
      expect(find.byType(CustomPaint), findsAtLeastNWidgets(2));
    });

    testWidgets('switching the exercise dropdown refetches progression',
        (tester) async {
      await pumpAnalytics(tester);
      expect(wires('GET /v1/analytics/progression'), hasLength(1));

      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bench Press').last);
      await tester.pumpAndSettle();

      final prog = wires('GET /v1/analytics/progression');
      expect(prog, hasLength(2));
      expect(prog.last.uri.queryParameters['exercise_id'], _ex2);
      // Volume refetches narrowed to the same exercise.
      expect(wires('GET /v1/analytics/volume').last.uri.queryParameters['exercise_id'],
          _ex2);
    });

    testWidgets('renders an honest not-connected state', (tester) async {
      await tester.pumpWidget(shell(const AnalyticsScreen(service: null)));
      await tester.pumpAndSettle();
      expect(find.text('Analytics not connected'), findsOneWidget);
    });
  });

  group('wiring', () {
    testWidgets('Progress Calendar + Analytics cards push their screens',
        (tester) async {
      await tester.pumpWidget(shell(Scaffold(
        body: ProgressScreen(
          service: ProgressService(api),
          catalog: CatalogService(api),
          calendar: calendarService(),
          analytics: AnalyticsService(api),
        ),
      )));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Calendar'));
      await tester.pumpAndSettle();
      expect(find.byType(CalendarScreen), findsOneWidget);
      expect(wires('GET /v1/calendar'), hasLength(1));

      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Analytics'));
      await tester.pumpAndSettle();
      expect(find.byType(AnalyticsScreen), findsOneWidget);
      expect(wires('GET /v1/analytics/progression'), hasLength(1));
    });
  });
}
