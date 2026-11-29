import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:repsense_mobile/app/app.dart';
import 'package:repsense_mobile/core/api/repsense_api.dart';
import 'package:repsense_mobile/core/auth/auth.dart';
import 'package:repsense_mobile/design/theme.dart';
import 'package:repsense_mobile/features/history/history_screen.dart';
import 'package:repsense_mobile/features/history/history_service.dart';
import 'package:repsense_mobile/features/library/catalog_service.dart';
import 'package:repsense_mobile/features/library/library_screen.dart';
import 'package:repsense_mobile/features/nutrition/nutrition_screen.dart';
import 'package:repsense_mobile/features/nutrition/nutrition_service.dart';
import 'package:repsense_mobile/features/progress/progress_screen.dart';
import 'package:repsense_mobile/features/progress/progress_service.dart';

// Same seam as auth_widget_test.dart: real RepSenseApi + real signed-in
// AuthClient over an in-memory HttpClient, so tests exercise the real
// getJson/postJson envelope + ApiError path and can assert on wire payloads.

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

final _exercises = [
  {
    'id': 'e-1',
    'slug': 'back-squat',
    'name': 'Back Squat',
    'pattern': 'squat',
    'equipment': ['barbell'],
    'difficulty': 'intermediate',
    'instructions': 'Bar on back. Squat.',
    'camera_tracking_status': 'validated',
    'muscles': [
      {'muscle': 'quads', 'role': 'primary'},
      {'muscle': 'glutes', 'role': 'secondary'},
    ],
  },
  {
    'id': 'e-2',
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

final _workouts = [
  {
    'id': 'w-1',
    'owner_id': 'u-1',
    'title': 'Push day',
    'status': 'completed',
    'started_at': '2026-03-01T10:00:00Z',
    'ended_at': '2026-03-01T11:00:00Z',
    'version': 1,
  },
];

final _workoutDetail = {
  ..._workouts.first,
  'sets': [
    {
      'id': 's-1',
      'workout_id': 'w-1',
      'exercise_id': 'e-2',
      'set_index': 0,
      'reps': 5,
      'weight': 100,
      'unit': 'kg',
      'rpe': 8,
      'source': 'manual',
      'version': 1,
    },
    {
      'id': 's-2',
      'workout_id': 'w-1',
      'exercise_id': 'e-2',
      'set_index': 1,
      'reps': 3,
      'weight': null,
      'unit': 'kg',
      'rpe': null,
      'source': 'manual',
      'version': 1,
    },
  ],
};

final _streak = {
  'weeks': [
    {'weekStart': '2026-03-02', 'completedDays': 2, 'target': 3, 'met': false, 'excused': false},
    {'weekStart': '2026-02-23', 'completedDays': 3, 'target': 3, 'met': true, 'excused': false},
    {'weekStart': '2026-02-16', 'completedDays': 4, 'target': 3, 'met': true, 'excused': false},
  ],
  'streakWeeks': 2,
};

final _progress = {
  'weekly_volume': [
    {'week_start': '2026-02-23', 'sets': 12, 'volume_kg': 5400},
    {'week_start': '2026-03-02', 'sets': 6, 'volume_kg': 2700},
  ],
  'records': [
    {
      'exercise_id': 'e-2',
      'best_weight_kg': 100,
      'best_e1rm_kg': 116.7,
      'best_set_volume_kg': 500,
      'achieved_at': '2026-03-01T10:30:00Z',
    },
  ],
};

final _achievements = {
  'earned': [
    {'code': 'first-workout', 'earned_at': '2026-03-01T11:00:00Z'},
  ],
  'available': [
    {'code': 'first-workout', 'name': 'First workout', 'description': 'Complete a workout', 'category': 'milestone'},
    {'code': 'ten-workouts', 'name': 'Ten workouts', 'description': 'Complete ten workouts', 'category': 'milestone'},
  ],
};

Map<String, dynamic> _nutritionDay() => {
      'entries': [
        {
          'id': 'f-1',
          'local_date': 'x',
          'description': 'Oats',
          'kcal': 300,
          'protein_g': 10,
          'is_estimate': true,
        },
      ],
      'totals': {'kcal': 300, 'protein_g': 10},
      'target': {'kcal': 2500, 'protein_g': 160},
      'estimate': true,
    };

final _hydrationDay = {
  'total_ml': 500,
  'entries': [
    {'id': 'w-e1', 'ml': 500, 'created_at': '2026-03-03T08:00:00Z'},
  ],
};

void main() {
  late _FakeHttpClient http;
  late AuthClient auth;
  late RepSenseApi api;
  var failApi = false;
  var emptyData = false;

  setUp(() async {
    failApi = false;
    emptyData = false;
    http = _FakeHttpClient((wire) {
      if (wire.uri.path == '/auth/v1/token') return _Reply(200, _tokenBody());
      if (wire.uri.host == 'fake.api.test') {
        if (failApi) {
          return const _Reply(
              500, {'code': 'boom', 'message': 'API exploded'});
        }
        return switch ('${wire.method} ${wire.uri.path}') {
          'GET /v1/exercises' =>
            _Reply(200, _envelope(emptyData ? const [] : _exercises)),
          'GET /v1/workouts' =>
            _Reply(200, _envelope(emptyData ? const [] : _workouts)),
          'GET /v1/workouts/w-1' => _Reply(200, _envelope(_workoutDetail)),
          'GET /v1/streak' => _Reply(200, _envelope(_streak)),
          'GET /v1/progress' => _Reply(200, _envelope(_progress)),
          'GET /v1/achievements' => _Reply(200, _envelope(_achievements)),
          'GET /v1/nutrition/day' => _Reply(200, _envelope(_nutritionDay())),
          'GET /v1/hydration/day' => _Reply(200, _envelope(_hydrationDay)),
          'POST /v1/nutrition/entries' =>
            const _Reply(201, {'data': {'id': 'new'}, 'version': 1, 'request_id': 'r'}),
          'POST /v1/hydration/entries' =>
            const _Reply(201, {'data': {'id': 'new'}, 'version': 1, 'request_id': 'r'}),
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

  int countWires(String methodAndPath) => http.sent
      .where((w) => '${w.method} ${w.uri.path}' == methodAndPath)
      .length;

  group('LibraryScreen', () {
    testWidgets('loading -> catalog renders; search filters client-side',
        (tester) async {
      await tester.pumpWidget(
          shell(LibraryScreen(service: CatalogService(api))));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.pumpAndSettle();

      expect(find.text('Exercise Library'), findsOneWidget);
      expect(find.text('Back Squat'), findsOneWidget);
      expect(find.text('Bench Press'), findsOneWidget);
      expect(countWires('GET /v1/exercises'), 1);

      await tester.enterText(find.byType(TextField), 'squat');
      await tester.pump();
      expect(find.text('Back Squat'), findsOneWidget);
      expect(find.text('Bench Press'), findsNothing);
      // Purely client-side: no second catalog fetch.
      expect(countWires('GET /v1/exercises'), 1);
    });

    testWidgets('pattern chip filters; exercise card opens detail sheet',
        (tester) async {
      await tester.pumpWidget(
          shell(LibraryScreen(service: CatalogService(api))));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilterChip, 'push'));
      await tester.pump();
      expect(find.text('Bench Press'), findsOneWidget);
      expect(find.text('Back Squat'), findsNothing);
      await tester.tap(find.widgetWithText(FilterChip, 'push'));
      await tester.pump();

      await tester.tap(find.text('Back Squat'));
      await tester.pumpAndSettle();
      expect(find.text('Muscles'), findsOneWidget);
      expect(find.textContaining('quads (primary)'), findsOneWidget);
      expect(
          find.text(
              'Demonstration video not yet available — media license pending'),
          findsOneWidget);
    });

    testWidgets('error state retries successfully', (tester) async {
      failApi = true;
      await tester.pumpWidget(
          shell(LibraryScreen(service: CatalogService(api))));
      await tester.pumpAndSettle();
      expect(find.text('API exploded'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);

      failApi = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Back Squat'), findsOneWidget);
    });

    testWidgets('empty catalog renders helpful state', (tester) async {
      emptyData = true;
      await tester.pumpWidget(
          shell(LibraryScreen(service: CatalogService(api))));
      await tester.pumpAndSettle();
      expect(find.text('No exercises yet'), findsOneWidget);
    });
  });

  group('HistoryScreen', () {
    testWidgets('loading -> list renders; tap opens set detail with e1RM',
        (tester) async {
      await tester.pumpWidget(shell(HistoryScreen(
          service: HistoryService(api), catalog: CatalogService(api))));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.pumpAndSettle();

      expect(find.text('Push day'), findsOneWidget);
      expect(find.text('completed'), findsOneWidget);

      await tester.tap(find.text('Push day'));
      await tester.pumpAndSettle();
      expect(find.text('Set 1'), findsOneWidget);
      expect(find.text('5 reps × 100kg'), findsOneWidget);
      expect(find.text('e1RM ~116.7kg'), findsOneWidget);
      expect(find.text('Bench Press'), findsOneWidget); // resolved via catalog
      expect(find.textContaining('2 sets logged'), findsOneWidget);
    });

    testWidgets('error state retries successfully', (tester) async {
      failApi = true;
      await tester.pumpWidget(
          shell(HistoryScreen(service: HistoryService(api))));
      await tester.pumpAndSettle();
      expect(find.text('API exploded'), findsOneWidget);

      failApi = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Push day'), findsOneWidget);
    });

    testWidgets('empty history renders helpful state', (tester) async {
      emptyData = true;
      await tester.pumpWidget(
          shell(HistoryScreen(service: HistoryService(api))));
      await tester.pumpAndSettle();
      expect(find.text('No workouts yet'), findsOneWidget);
    });
  });

  group('ProgressScreen', () {
    testWidgets('loading -> streak, volume, records and achievements render',
        (tester) async {
      await tester.pumpWidget(shell(ProgressScreen(
        service: ProgressService(api),
        catalog: CatalogService(api),
        history: HistoryService(api),
        nutrition: NutritionService(api),
      )));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.pumpAndSettle();

      expect(find.text('2-week streak'), findsOneWidget);
      expect(find.text('Weekly volume'), findsOneWidget);
      // Records sits below the nav-card rows — scroll it into view first.
      await tester.scrollUntilVisible(find.text('Records'), 200);
      expect(find.text('Records'), findsOneWidget);
      expect(find.text('Bench Press'), findsOneWidget); // record name
      // Achievements sits below the fold — scroll the lazy list to it.
      await tester.scrollUntilVisible(find.text('Ten workouts'), 200);
      expect(find.text('Achievements (1/2)'), findsOneWidget);
      expect(find.text('Ten workouts'), findsOneWidget); // locked badge
      expect(countWires('GET /v1/streak'), 1);
      expect(countWires('GET /v1/progress'), 1);
      expect(countWires('GET /v1/achievements'), 1);
    });

    testWidgets('error state retries successfully', (tester) async {
      failApi = true;
      await tester.pumpWidget(
          shell(ProgressScreen(service: ProgressService(api))));
      await tester.pumpAndSettle();
      expect(find.text('API exploded'), findsOneWidget);

      failApi = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('2-week streak'), findsOneWidget);
    });
  });

  group('NutritionScreen', () {
    Future<void> pumpNutrition(WidgetTester tester) => tester.pumpWidget(
        shell(NutritionScreen(service: NutritionService(api))));

    testWidgets('loading -> totals and entries render with estimate badge',
        (tester) async {
      await pumpNutrition(tester);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.pumpAndSettle();

      expect(find.text('300 kcal'), findsOneWidget);
      expect(find.text(' / 2500 kcal'), findsOneWidget);
      expect(find.text('Water: 500 ml'), findsOneWidget);
      expect(find.text('Oats'), findsOneWidget);
      expect(find.text('estimate'), findsWidgets);
    });

    testWidgets('+250 ml posts a WaterEntry for today', (tester) async {
      await pumpNutrition(tester);
      await tester.pumpAndSettle();

      await tester.tap(find.text('+250 ml'));
      await tester.pumpAndSettle();

      final post = http.sent.lastWhere(
          (w) => w.method == 'POST' && w.uri.path == '/v1/hydration/entries');
      expect(post.headers['idempotency-key'], isNotNull);
      expect(post.body['ml'], 250);
      expect(post.body['local_date'], _today());
      expect(post.body['id'], isA<String>());
    });

    testWidgets('add-food sheet posts a FoodEntry then reloads',
        (tester) async {
      await pumpNutrition(tester);
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FloatingActionButton, 'Add food'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(0), 'Chicken bowl');
      await tester.enterText(find.byType(TextField).at(1), '550');
      await tester.enterText(find.byType(TextField).at(2), '45');
      await tester.tap(find.text('Save entry'));
      await tester.pumpAndSettle();

      final post = http.sent.lastWhere(
          (w) => w.method == 'POST' && w.uri.path == '/v1/nutrition/entries');
      expect(post.body['description'], 'Chicken bowl');
      expect(post.body['kcal'], 550);
      expect(post.body['protein_g'], 45);
      expect(post.body['is_estimate'], false);
      expect(post.body['local_date'], _today());
      // Reload after save.
      expect(countWires('GET /v1/nutrition/day'), greaterThanOrEqualTo(2));
    });

    testWidgets('error state retries successfully', (tester) async {
      failApi = true;
      await pumpNutrition(tester);
      await tester.pumpAndSettle();
      expect(find.text('API exploded'), findsOneWidget);

      failApi = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Oats'), findsOneWidget);
    });
  });

  group('shell wiring', () {
    testWidgets('Library tab loads the catalog through injected api',
        (tester) async {
      await tester.pumpWidget(RepSenseApp(api: api));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Library'));
      await tester.pumpAndSettle();
      expect(find.text('Exercise Library'), findsOneWidget);
      expect(find.text('Back Squat'), findsOneWidget);
    });
  });
}

String _today() {
  final d = DateTime.now();
  return '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';
}
