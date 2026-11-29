import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:repsense_mobile/core/api/repsense_api.dart';
import 'package:repsense_mobile/core/auth/auth.dart';
import 'package:repsense_mobile/design/theme.dart';
import 'package:repsense_mobile/features/assessments/assessments_screen.dart';
import 'package:repsense_mobile/features/assessments/assessments_service.dart';
import 'package:repsense_mobile/features/measurements/measurements_screen.dart';
import 'package:repsense_mobile/features/measurements/measurements_service.dart';
import 'package:repsense_mobile/features/progress/progress_screen.dart';
import 'package:repsense_mobile/features/progress/progress_service.dart';
import 'package:repsense_mobile/features/recovery/recovery_screen.dart';
import 'package:repsense_mobile/features/recovery/recovery_service.dart';
import 'package:repsense_mobile/features/wearables/wearables_screen.dart';

// Same seam as records_streak_test.dart: real RepSenseApi + real signed-in
// AuthClient over an in-memory HttpClient.

class _Wire {
  _Wire(this.method, this.uri, this.bodyText, this.headers);
  final String method;
  final Uri uri;
  final String bodyText;
  final Map<String, String> headers;

  Map<String, dynamic> get body => bodyText.isEmpty
      ? {}
      : Map<String, dynamic>.from(jsonDecode(bodyText) as Map);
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
    _values[name.toLowerCase()] = [
      if (value is List) ...value.map((v) => '$v') else '$value'
    ];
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
  _FakeResponse(this.statusCode, List<int> bytes)
      : _stream = Stream.value(bytes);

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
      _stream.listen(onData,
          onError: onError, onDone: onDone, cancelOnError: cancelOnError);
}

class _FakeHttpClient extends Fake implements HttpClient {
  _FakeHttpClient(this._onSend);

  final _Reply Function(_Wire wire) _onSend;
  final sent = <_Wire>[];

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    final headers = _FakeHeaders();
    return _FakeRequest(method, url, headers, (req) {
      final wire =
          _Wire(method, url, req._buffer.toString(), headers.flatten());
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

const resultId = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';

void main() {
  late _FakeHttpClient http;
  late AuthClient auth;
  late RepSenseApi api;

  // F30 state the fake serves; tests mutate it before pumping.
  late List<Map<String, dynamic>> results;
  late Map<String, dynamic>? compare;
  late int compareStatus;

  final protocols = [
    {
      'code': 'pushup_max',
      'name': 'Max push-ups',
      'metric': 'reps',
      'direction': 'higher',
      'min': 0,
      'max': 300,
      'instructions':
          'Full range push-ups to technical failure, one set, rested.',
    },
    {
      'code': 'plank_hold',
      'name': 'Plank hold',
      'metric': 'seconds',
      'direction': 'higher',
      'min': 0,
      'max': 3600,
      'instructions': 'Elbow plank until form breaks.',
    },
  ];

  // F37/F38 state.
  late List<Map<String, dynamic>> muscles;
  late bool checkedIn;
  late Map<String, dynamic> readiness;

  Map<String, dynamic> resultRow(Map<String, dynamic> b) => {
        'id': b['id'],
        'protocol': b['protocol'],
        'value': b['value'],
        'metric': 'reps',
        'conditions': b['conditions'] ?? const {},
        'local_date': b['local_date'],
        'created_at': '2026-03-10T10:00:00Z',
        'version': 1,
      };

  setUp(() async {
    results = [
      {
        'id': resultId,
        'protocol': 'pushup_max',
        'value': 40,
        'metric': 'reps',
        'conditions': const {'fatigued': false},
        'local_date': '2026-03-01',
        'created_at': '2026-03-01T10:00:00Z',
        'version': 1,
      },
    ];
    compare = {
      'status': 'compared',
      'protocol': 'pushup_max',
      'latest': 42,
      'previous': 40,
      'delta': 2,
      'improved': true,
      'caveat':
          'One or both results were recorded while fatigued — comparison is weaker.',
    };
    compareStatus = 200;

    muscles = [
      {
        'muscle': 'chest',
        'status': 'fatigued',
        'score': 30,
        'basis': '8 sets 20h ago + soreness 4/5',
      },
      {
        'muscle': 'back',
        'status': 'recovering',
        'score': 70,
        'basis': '5 sets 60h ago',
      },
      {
        'muscle': 'quads',
        'status': 'recovered',
        'score': 100,
        'basis': 'no recent load',
      },
    ];
    checkedIn = false;
    readiness = {
      'status': 'scored',
      'score': 82,
      'label': 'high',
      'confidence': 0.75,
      'missing': const ['soreness'],
      'stop_guidance': false,
      'explanation':
          'Based on sleep, energy (missing: soreness). This is a simple heuristic, not medical advice.',
      'recorded_at': '2026-03-10T08:00:00Z',
    };

    http = _FakeHttpClient((wire) {
      if (wire.uri.path == '/auth/v1/token') {
        return _Reply(200, _tokenBody());
      }
      if (wire.uri.host == 'fake.api.test') {
        final key = '${wire.method} ${wire.uri.path}';
        // F30 assessments.
        if (key == 'GET /v1/assessments/protocols') {
          return _Reply(200, _envelope({'protocols': protocols}));
        }
        if (key.startsWith('GET /v1/assessments/') &&
            key.endsWith('/compare')) {
          return compareStatus == 200
              ? _Reply(200, _envelope(compare))
              : const _Reply(404,
                  {'code': 'not_found', 'message': 'No results for this protocol'});
        }
        if (key == 'GET /v1/assessments') {
          final proto = wire.uri.queryParameters['protocol'];
          return _Reply(
              200,
              _envelope({
                'results': proto == null
                    ? results
                    : results
                        .where((r) => r['protocol'] == proto)
                        .toList(),
              }));
        }
        if (key == 'POST /v1/assessments') {
          final row = resultRow(wire.body);
          results.add(row);
          return _Reply(201, _envelope(row));
        }
        if (key.startsWith('DELETE /v1/assessments/')) {
          return _Reply(200, _envelope({'id': resultId, 'deleted': true}));
        }
        // F37/F38 recovery.
        if (key == 'GET /v1/recovery/map') {
          return _Reply(
              200,
              _envelope({
                'muscles': muscles,
                'disclaimer':
                    'Estimated from training history and check-ins — not a measurement of recovery.',
              }));
        }
        if (key == 'GET /v1/recovery/workout') {
          return _Reply(
              200,
              _envelope({
                'exercises': [
                  {'id': 'e-1', 'name': 'Goblet Squat', 'difficulty': 'beginner'},
                ],
                'skippedMuscles': ['chest'],
                'notes': ['Goblet Squat secondarily targets a fatigued muscle — consider lighter load.'],
                'disclaimer': 'Estimated from training history and check-ins — not a measurement of recovery.',
              }));
        }
        if (key == 'POST /v1/recovery/checkins') {
          checkedIn = true;
          return _Reply(
              201,
              _envelope(
                  {'checkin_id': resultId, 'readiness': readiness}));
        }
        if (key.startsWith('GET /v1/recovery/checkins/')) {
          if (!checkedIn) {
            return const _Reply(404, {
              'code': 'not_found',
              'message': 'No check-in for that date',
            });
          }
          return _Reply(
              200,
              _envelope({
                'id': resultId,
                'local_date': '2026-03-10',
                'sleep_hours': 8,
                'energy': 4,
                'soreness': null,
                'pain_reported': false,
                'version': 1,
              }));
        }
        // Progress tab dependencies for nav tests.
        if (key.startsWith('GET /v1/streak')) {
          return _Reply(200,
              _envelope({'weeks': const [], 'streakWeeks': 0}));
        }
        if (key.startsWith('GET /v1/progress')) {
          return _Reply(
              200,
              _envelope({
                'weekly_volume': const <Map<String, dynamic>>[],
                'records': const <Map<String, dynamic>>[],
              }));
        }
        if (key == 'GET /v1/achievements') {
          return _Reply(200,
              _envelope({'earned': const [], 'available': const []}));
        }
        // F27 measurements (nav target in this file's nav tests).
        if (key == 'GET /v1/measurements/latest') {
          return _Reply(200, _envelope(const []));
        }
        if (key == 'GET /v1/measurements') {
          return _Reply(200, _envelope(const []));
        }
        return const _Reply(
            404, {'code': 'not_found', 'message': 'nope'});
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

  Widget shell(Widget child) => MaterialApp(theme: buildTheme(), home: child);

  List<_Wire> wires(String methodAndPath) => http.sent
      .where((w) => '${w.method} ${w.uri.path}' == methodAndPath)
      .toList();

  AssessmentsService assessmentsService() =>
      AssessmentsService(api, auth: auth, clientFactory: () => http);

  MeasurementsService measurementsService() =>
      MeasurementsService(api, auth: auth, clientFactory: () => http);

  group('AssessmentsScreen (F30)', () {
    Future<void> pumpAssessments(WidgetTester tester) async {
      await tester.pumpWidget(shell(Scaffold(
          body: AssessmentsScreen(service: assessmentsService()))));
      await tester.pumpAndSettle();
    }

    testWidgets('loads protocols, selects the first, renders results + '
        'compare with the caveat verbatim', (tester) async {
      await pumpAssessments(tester);

      expect(wires('GET /v1/assessments/protocols'), hasLength(1));
      expect(wires('GET /v1/assessments'), hasLength(1));
      expect(wires('GET /v1/assessments/pushup_max/compare'), hasLength(1));
      expect(find.text('Max push-ups'), findsWidgets);
      expect(find.text('Plank hold'), findsWidgets);
      expect(find.textContaining('technical failure'), findsOneWidget);
      // Compare card: direction-aware verdict + verbatim caveat.
      await tester.scrollUntilVisible(find.text('Latest 42 reps'), 250,
          scrollable: find.byType(Scrollable).first);
      expect(find.textContaining('+2 reps — Improved'), findsOneWidget);
      expect(
          find.textContaining('recorded while fatigued'),
          findsOneWidget);
      // History row.
      await tester.scrollUntilVisible(find.text('40 reps'), 250,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('2026-03-01'), findsOneWidget);
    });

    testWidgets('compare 404 renders the honest empty state',
        (tester) async {
      compareStatus = 404;
      await pumpAssessments(tester);
      await tester.scrollUntilVisible(
          find.text('No results for this protocol'), 250,
          scrollable: find.byType(Scrollable).first);
    });

    testWidgets('record POST sends the strict contract body with an '
        'Idempotency-Key and refreshes history', (tester) async {
      await pumpAssessments(tester);

      await tester.ensureVisible(find.byType(TextField).first);
      await tester.enterText(find.byType(TextField).first, '45');
      await tester.ensureVisible(find.text('Record result'));
      await tester.tap(find.text('Record result'));
      await tester.pumpAndSettle();

      final posts = wires('POST /v1/assessments');
      expect(posts, hasLength(1));
      final body = posts.single.body;
      expect(body['protocol'], 'pushup_max');
      expect(body['value'], 45);
      expect(body['local_date'],
          matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
      expect(body['id'], isA<String>());
      expect((body['id'] as String), isNotEmpty);
      expect(body['conditions'], {'fatigued': false});
      expect(posts.single.headers['idempotency-key'], isNotNull);
      // History refreshed and now shows the new result.
      expect(find.text('45 reps'), findsOneWidget);
      expect(find.text('Result recorded'), findsOneWidget);
    });

    testWidgets('delete confirms then sends DELETE', (tester) async {
      await pumpAssessments(tester);
      await tester.scrollUntilVisible(
          find.byTooltip('Delete result'), 250,
          scrollable: find.byType(Scrollable).first);
      await tester.tap(find.byTooltip('Delete result'));
      await tester.pumpAndSettle();
      expect(find.text('Delete result?'), findsOneWidget);
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(wires('DELETE /v1/assessments/$resultId'), hasLength(1));
    });

    testWidgets('renders an honest not-connected state', (tester) async {
      await tester.pumpWidget(shell(
          const Scaffold(body: AssessmentsScreen(service: null))));
      await tester.pumpAndSettle();
      expect(find.text('Assessments not connected'), findsOneWidget);
    });
  });

  group('RecoveryScreen (F37/F38 + F40)', () {
    Future<void> pumpRecovery(WidgetTester tester) async {
      await tester.pumpWidget(shell(Scaffold(
          body: RecoveryScreen(service: RecoveryService(api)))));
      await tester.pumpAndSettle();
    }

    testWidgets('renders muscle chips by band and the disclaimer verbatim',
        (tester) async {
      await pumpRecovery(tester);

      expect(wires('GET /v1/recovery/map'), hasLength(1));
      expect(find.text('Muscle recovery map'), findsOneWidget);
      expect(find.text('chest'), findsOneWidget);
      expect(find.text('back'), findsOneWidget);
      expect(find.text('quads'), findsOneWidget);
      expect(find.text('30'), findsOneWidget);
      expect(find.text('Recovered'), findsOneWidget);
      expect(find.text('Recovering'), findsOneWidget);
      expect(find.text('Fatigued'), findsOneWidget);
      expect(
          find.text(
              'Estimated from training history and check-ins — not a measurement of recovery.'),
          findsOneWidget);
      // F40: advisory picks rendered verbatim — never a fabricated plan.
      expect(wires('GET /v1/recovery/workout'), hasLength(1));
      await tester.scrollUntilVisible(
          find.text('Recovery workout (advisory)'), 250,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('• Goblet Squat'), findsOneWidget);
      expect(find.textContaining('lighter load'), findsOneWidget);
    });

    testWidgets('check-in POST sends the contract body and renders '
        'readiness verbatim', (tester) async {
      await pumpRecovery(tester);

      await tester.ensureVisible(find.byType(TextField).first);
      await tester.enterText(find.byType(TextField).first, '8');
      await tester.ensureVisible(find.byKey(const ValueKey('energy-4')));
      await tester.tap(find.byKey(const ValueKey('energy-4')));
      // Soreness intentionally skipped — it must not appear in the body.
      await tester.ensureVisible(find.text('Check in'));
      await tester.tap(find.text('Check in'));
      await tester.pumpAndSettle();

      final posts = wires('POST /v1/recovery/checkins');
      expect(posts, hasLength(1));
      final body = posts.single.body;
      expect(body['local_date'], matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
      expect(body['sleep_hours'], 8);
      expect(body['energy'], 4);
      expect(body.containsKey('soreness'), isFalse);
      expect(body['pain_reported'], isFalse);
      expect((body['id'] as String), isNotEmpty);
      expect(posts.single.headers['idempotency-key'], isNotNull);

      // Server-computed readiness rendered verbatim.
      expect(find.text('Readiness: high'), findsOneWidget);
      expect(find.text('82/100'), findsOneWidget);
      expect(find.text('Confidence: 75%'), findsOneWidget);
      expect(find.text('Missing: soreness'), findsOneWidget);
      expect(find.textContaining('not medical advice'), findsOneWidget);
    });

    testWidgets('renders an honest not-connected state', (tester) async {
      await tester.pumpWidget(shell(
          const Scaffold(body: RecoveryScreen(service: null))));
      await tester.pumpAndSettle();
      expect(find.text('Recovery not connected'), findsOneWidget);
    });
  });

  group('WearablesScreen (F39)', () {
    testWidgets('renders the provider list as honest sandbox cards',
        (tester) async {
      await tester.pumpWidget(
          shell(const Scaffold(body: WearablesScreen())));
      await tester.pumpAndSettle();

      expect(find.text('Health Connect'), findsOneWidget);
      expect(find.text('Apple HealthKit'), findsOneWidget);
      expect(find.text('Garmin'), findsOneWidget);
      expect(
          find.text(
              'Sandbox — connection pending provider credentials'),
          findsNWidgets(3));
      expect(find.textContaining('wearable_sync'), findsOneWidget);
      // No fake OAuth: there is no Connect button.
      expect(find.text('Connect'), findsNothing);
    });
  });

  group('Progress nav cards', () {
    Future<void> pumpProgress(WidgetTester tester) async {
      await tester.pumpWidget(shell(Scaffold(
          body: ProgressScreen(
        service: ProgressService(api),
        assessments: assessmentsService(),
        recovery: RecoveryService(api),
        measurements: measurementsService(),
      ))));
      await tester.pumpAndSettle();
    }

    testWidgets('Assessments card pushes AssessmentsScreen',
        (tester) async {
      await pumpProgress(tester);
      await tester.tap(find.widgetWithText(InkWell, 'Assessments'));
      await tester.pumpAndSettle();
      expect(find.byType(AssessmentsScreen), findsOneWidget);
      expect(wires('GET /v1/assessments/protocols'), hasLength(1));
    });

    testWidgets('Recovery card pushes RecoveryScreen', (tester) async {
      await pumpProgress(tester);
      await tester.tap(find.widgetWithText(InkWell, 'Recovery'));
      await tester.pumpAndSettle();
      expect(find.byType(RecoveryScreen), findsOneWidget);
      expect(wires('GET /v1/recovery/map'), hasLength(1));
    });

    testWidgets('Measurements card pushes MeasurementsScreen',
        (tester) async {
      await pumpProgress(tester);
      await tester.tap(find.widgetWithText(InkWell, 'Measurements'));
      await tester.pumpAndSettle();
      expect(find.byType(MeasurementsScreen), findsOneWidget);
      expect(wires('GET /v1/measurements'), hasLength(1));
    });

    testWidgets('Wearables card pushes WearablesScreen', (tester) async {
      await pumpProgress(tester);
      await tester.tap(find.widgetWithText(InkWell, 'Wearables'));
      await tester.pumpAndSettle();
      expect(find.byType(WearablesScreen), findsOneWidget);
      expect(find.text('Health Connect'), findsOneWidget);
    });
  });
}
