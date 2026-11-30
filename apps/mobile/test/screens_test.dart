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
  // F33 — mirrors the server: POST computes+stores a row; GET returns it
  // (404 `not_found` until the first save).
  Map<String, dynamic>? targetsRow;
  var targetsVersion = 0;

  setUp(() async {
    failApi = false;
    emptyData = false;
    targetsRow = null;
    targetsVersion = 0;
    http = _FakeHttpClient((wire) {
      if (wire.uri.path == '/auth/v1/token') return _Reply(200, _tokenBody());
      if (wire.uri.host == 'fake.api.test') {
        if (failApi) {
          return const _Reply(
              500, {'code': 'boom', 'message': 'API exploded'});
        }
        final key = '${wire.method} ${wire.uri.path}';
        if (key == 'GET /v1/nutrition/targets') {
          final row = targetsRow;
          if (row == null) {
            return const _Reply(404, {
              'code': 'not_found',
              'message': 'No targets computed yet',
            });
          }
          return _Reply(200, {
            'data': row,
            'version': targetsVersion,
            'request_id': 'req-test',
          });
        }
        if (key == 'POST /v1/nutrition/targets') {
          // Same referral rules as the domain engine: minors, pregnancy /
          // nursing and medical restrictions get no numbers.
          final b = wire.body;
          final age = (b['age'] as num?)?.toInt() ?? 0;
          String? reason;
          if (age < 18) {
            reason =
                'RepSense provides nutrition estimates for adults only. Please speak with a doctor or registered dietitian.';
          } else if (b['pregnantOrNursing'] == true) {
            reason =
                'Nutrition needs change during pregnancy and nursing. Please follow guidance from your healthcare provider.';
          } else if (b['medicalRestriction'] == true) {
            reason =
                'With a medical condition or dietary restriction, targets should come from your healthcare provider or a registered dietitian.';
          }
          targetsVersion++;
          if (reason != null) {
            targetsRow = {
              'status': 'refer_professional',
              'kcal': null,
              'protein_g': null,
              'fat_g': null,
              'carbs_g': null,
              'bmr': null,
              'tdee': null,
              'method': null,
            };
            return _Reply(200,
                _envelope({'status': 'refer_professional', 'reason': reason}));
          }
          targetsRow = {
            'status': 'estimate',
            'kcal': 2400,
            'protein_g': 150,
            'fat_g': 72,
            'carbs_g': 280,
            'bmr': 1650,
            'tdee': 2550,
            'method': 'mifflin-st-jeor',
          };
          return _Reply(200, _envelope({
            'status': 'estimate',
            'kcal': 2400,
            'proteinG': 150,
            'fatG': 72,
            'carbsG': 280,
            'bmr': 1650,
            'tdee': 2550,
            'method': 'mifflin-st-jeor',
            'notes': [
              'Estimate based on the Mifflin-St Jeor equation; individual needs vary.'
            ],
          }));
        }
        return switch (key) {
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

    // ensureVisible parks the button at the list's bottom edge — right where
    // the extended 'Add food' FAB sits — so nudge the list a little further
    // before tapping.
    Future<void> reveal(WidgetTester tester, Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.drag(find.byType(ListView), const Offset(0, -140));
      await tester.pumpAndSettle();
    }

    testWidgets('loading -> totals and entries render with estimate badge',
        (tester) async {
      await pumpNutrition(tester);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.pumpAndSettle();

      expect(find.text('300 kcal'), findsOneWidget);
      expect(find.text(' / 2500 kcal'), findsOneWidget);
      expect(find.text('Water: 500 ml'), findsOneWidget);
      // The protein card pushed the food log below the lazy list's fold.
      await tester.scrollUntilVisible(find.text('Oats'), 200);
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
      await tester.scrollUntilVisible(find.text('Oats'), 200);
      expect(find.text('Oats'), findsOneWidget);
    });

    // ---------- F33 targets editor ----------

    Map<String, dynamic> estimateRow() => {
          'status': 'estimate',
          'kcal': 2500,
          'protein_g': 160,
          'fat_g': 75,
          'carbs_g': 290,
          'bmr': 1700,
          'tdee': 2600,
          'method': 'mifflin-st-jeor',
        };

    testWidgets('targets card shows the server-computed macros',
        (tester) async {
      targetsRow = estimateRow();
      targetsVersion = 3;
      await pumpNutrition(tester);
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Daily targets'));
      expect(find.text('Edit targets'), findsOneWidget);
      expect(find.text('2500 kcal'), findsOneWidget);
      expect(find.text('160 g'), findsOneWidget);
      expect(find.text('290 g'), findsOneWidget);
      expect(find.text('75 g'), findsOneWidget);
      expect(find.textContaining('mifflin-st-jeor'), findsOneWidget);
      expect(countWires('GET /v1/nutrition/targets'), 1);
    });

    testWidgets('no targets yet renders an honest empty state',
        (tester) async {
      await pumpNutrition(tester);
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Set targets'));
      expect(find.textContaining('No targets computed yet'), findsOneWidget);
    });

    testWidgets(
        'edit sheet posts the NutritionInput contract with If-Match, then reloads',
        (tester) async {
      targetsRow = estimateRow();
      targetsVersion = 3;
      await pumpNutrition(tester);
      await tester.pumpAndSettle();

      await reveal(tester, find.text('Edit targets'));
      await tester.tap(find.text('Edit targets'));
      await tester.pumpAndSettle();

      // Sheet field order: age, weight kg, height cm.
      await tester.enterText(find.byType(TextField).at(0), '30');
      await tester.enterText(find.byType(TextField).at(1), '80');
      await tester.enterText(find.byType(TextField).at(2), '180');
      await tester.tap(find.text('Male'));
      await tester.pump();
      await tester.tap(find.text('Save targets'));
      await tester.pumpAndSettle();

      final post = http.sent.lastWhere(
          (w) => w.method == 'POST' && w.uri.path == '/v1/nutrition/targets');
      expect(post.body['age'], 30);
      expect(post.body['sex'], 'male');
      expect(post.body['weightKg'], 80);
      expect(post.body['heightCm'], 180);
      expect(post.body['activity'], 'moderate');
      expect(post.body['goal'], 'maintain');
      expect(post.body['pregnantOrNursing'], false);
      expect(post.body['medicalRestriction'], false);
      expect(post.headers['if-match'], '"3"');
      expect(post.headers['idempotency-key'], isNotNull);

      // Server truth refetched; card now shows the new computed numbers.
      expect(countWires('GET /v1/nutrition/targets'),
          greaterThanOrEqualTo(2));
      await tester.ensureVisible(find.text('2400 kcal'));
      expect(find.text('2400 kcal'), findsOneWidget);
    });

    testWidgets('first-time setup posts without an If-Match header',
        (tester) async {
      await pumpNutrition(tester);
      await tester.pumpAndSettle();

      await reveal(tester, find.text('Set targets'));
      await tester.tap(find.text('Set targets'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).at(0), '34');
      await tester.enterText(find.byType(TextField).at(1), '70');
      await tester.enterText(find.byType(TextField).at(2), '165');
      await tester.tap(find.text('Female'));
      await tester.pump();
      await tester.tap(find.text('Lose'));
      await tester.pump();
      await tester.tap(find.text('Save targets'));
      await tester.pumpAndSettle();

      final post = http.sent.lastWhere(
          (w) => w.method == 'POST' && w.uri.path == '/v1/nutrition/targets');
      expect(post.body['sex'], 'female');
      expect(post.body['goal'], 'lose');
      expect(post.headers['if-match'], isNull);
    });

    testWidgets('invalid input is caught locally — no request sent',
        (tester) async {
      await pumpNutrition(tester);
      await tester.pumpAndSettle();

      await reveal(tester, find.text('Set targets'));
      await tester.tap(find.text('Set targets'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Save targets'));
      await tester.pumpAndSettle();
      expect(find.textContaining('between 13 and 110'), findsOneWidget);
      expect(countWires('POST /v1/nutrition/targets'), 0);
    });

    testWidgets('referral result surfaces the server reason, not fake numbers',
        (tester) async {
      await pumpNutrition(tester);
      await tester.pumpAndSettle();

      await reveal(tester, find.text('Set targets'));
      await tester.tap(find.text('Set targets'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).at(0), '16');
      await tester.enterText(find.byType(TextField).at(1), '60');
      await tester.enterText(find.byType(TextField).at(2), '170');
      await tester.tap(find.text('Female'));
      await tester.pump();
      await tester.tap(find.text('Save targets'));
      await tester.pumpAndSettle();

      final post = http.sent.lastWhere(
          (w) => w.method == 'POST' && w.uri.path == '/v1/nutrition/targets');
      expect(post.body['age'], 16);
      // Reason surfaced via snackbar; refetched card shows referral status.
      // (The protein card also mentions 'professional guidance' — match the
      // targets card's own phrasing.)
      expect(find.textContaining('estimates for adults only'), findsOneWidget);
      await tester.ensureVisible(
          find.textContaining('registered dietitian should set these'));
    });

    // ---------- F35 protein progress ----------

    testWidgets(
        'protein card plots the day total against the targets protein_g',
        (tester) async {
      targetsRow = estimateRow(); // protein_g: 160
      targetsVersion = 3;
      await pumpNutrition(tester);
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Protein today'));
      // Day total is 10 g vs the targets row's 160 g (the same '/ 160 g'
      // also shows in the totals card's target column).
      expect(find.text(' / 160 g'), findsNWidgets(2));
      expect(find.text('150 g remaining today.'), findsOneWidget);
      final bar = tester.widget<LinearProgressIndicator>(
          find.byType(LinearProgressIndicator));
      expect(bar.value, closeTo(10 / 160, 0.001));
      // The read comes from GET /v1/nutrition/targets, not the day payload.
      expect(countWires('GET /v1/nutrition/targets'), 1);
    });

    testWidgets('reached target reports the overage honestly', (tester) async {
      targetsRow = {...estimateRow(), 'protein_g': 5};
      targetsVersion = 1;
      await pumpNutrition(tester);
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Protein today'));
      expect(find.text('Target reached — 5 g over.'), findsOneWidget);
      final bar = tester.widget<LinearProgressIndicator>(
          find.byType(LinearProgressIndicator));
      expect(bar.value, 1.0);
    });

    testWidgets(
        'no targets renders the honest empty state pointing at the editor',
        (tester) async {
      await pumpNutrition(tester);
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Protein today'));
      expect(
          find.text(
              'No targets set — compute your daily targets to track protein progress.'),
          findsOneWidget);
      expect(find.text('Set up targets'), findsOneWidget);
      // The card points at the same targets editor.
      await tester.tap(find.text('Set up targets'));
      await tester.pumpAndSettle();
      expect(find.text('Edit nutrition targets'), findsOneWidget);
    });

    testWidgets(
        'referral targets show an honest no-estimate protein state',
        (tester) async {
      targetsRow = {
        'status': 'refer_professional',
        'kcal': null,
        'protein_g': null,
        'fat_g': null,
        'carbs_g': null,
        'bmr': null,
        'tdee': null,
        'method': null,
      };
      await pumpNutrition(tester);
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Protein today'));
      expect(
          find.text(
              'No protein target — your details point to professional guidance, so no number is estimated.'),
          findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
    });

    testWidgets('failed targets read still shows grams, honestly',
        (tester) async {
      // Only the targets call fails — day + hydration stay live, so the card
      // says "unavailable" while still showing the grams eaten.
      final flaky = _FakeHttpClient((wire) {
        if (wire.uri.path == '/auth/v1/token') {
          return _Reply(200, _tokenBody());
        }
        if (wire.uri.host == 'fake.api.test') {
          return switch ('${wire.method} ${wire.uri.path}') {
            'GET /v1/nutrition/day' =>
              _Reply(200, _envelope(_nutritionDay())),
            'GET /v1/hydration/day' =>
              _Reply(200, _envelope(_hydrationDay)),
            'GET /v1/nutrition/targets' => const _Reply(
                500, {'code': 'boom', 'message': 'targets exploded'}),
            _ => const _Reply(404, {'code': 'not_found', 'message': 'nope'}),
          };
        }
        return const _Reply(400, {'error_code': 'unexpected', 'msg': 'nope'});
      });
      final flakyAuth = AuthClient(
        baseUrl: 'http://fake.auth.test/auth/v1',
        store: MemorySessionStore(),
        clientFactory: () => flaky,
      );
      await flakyAuth.signIn('dev@local.test', 'hunter22');
      final flakyApi = RepSenseApi(
        baseUrl: 'http://fake.api.test',
        auth: flakyAuth,
        clientFactory: () => flaky,
      );
      await tester.pumpWidget(
          shell(NutritionScreen(service: NutritionService(flakyApi))));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Protein today'));
      expect(find.text('10 g'), findsWidgets);
      expect(
          find.text(
              'Protein target unavailable right now — grams eaten are still shown.'),
          findsOneWidget);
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
