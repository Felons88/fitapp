import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:repsense_mobile/core/api/repsense_api.dart';
import 'package:repsense_mobile/core/auth/auth.dart';
import 'package:repsense_mobile/design/theme.dart';
import 'package:repsense_mobile/features/library/catalog_service.dart';
import 'package:repsense_mobile/features/plans/plans_screen.dart';
import 'package:repsense_mobile/features/plans/plans_service.dart';
import 'package:repsense_mobile/features/programs/programs_screen.dart';
import 'package:repsense_mobile/features/programs/programs_service.dart';

// Same seam as scan_meals_test.dart: real RepSenseApi + real signed-in
// AuthClient over an in-memory HttpClient, so tests exercise the real
// getJson/postJson envelope + ApiError path with assertions on wire
// payloads (Idempotency-Key, If-Match, body shape).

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

Map<String, dynamic> _envelope(Object? data, {int version = 0}) =>
    {'data': data, 'version': version, 'request_id': 'req-test'};

// ---- Fixtures (valid uuids — the routes validate uuid path params) ----

const templateId = '11111111-1111-1111-1111-111111111111';
const template2Id = '22222222-2222-2222-2222-222222222222';
const enrollmentId = 'ffffffff-ffff-ffff-ffff-ffffffffffff';
const planId = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
const dayId = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
const entryId = 'cccccccc-cccc-cccc-cccc-cccccccccccc';
const squatId = 'dddddddd-dddd-dddd-dddd-dddddddddddd';
const frontSquatId = 'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee';

Map<String, dynamic> _template(String id,
        {required String title,
        required String career,
        String? sourceLabel,
        String? sourceVersion}) =>
    {
      'id': id,
      'slug': title.toLowerCase().replaceAll(' ', '-'),
      'title': title,
      'career_area': career,
      'description': 'A $title program.',
      'source_label': sourceLabel,
      'source_version': sourceVersion,
      'weeks': 8,
      'level': 'intermediate',
      'version': 1,
    };

Map<String, dynamic> _programDetail() => {
      ..._template(templateId,
          title: 'Tactical Fitness Prep',
          career: 'military',
          sourceLabel: 'ACFT',
          sourceVersion: '3'),
      'days': [
        {
          'id': dayId,
          'week': 1,
          'day_index': 0,
          'title': 'Lower body',
          'exercises': [
            {'name': 'Back squat', 'sets': 4, 'reps': 6, 'equipment': 'barbell'},
          ],
        },
      ],
    };

Map<String, dynamic> _enrollment({String status = 'active', int version = 1}) =>
    {
      'id': enrollmentId,
      'owner_id': 'u-1',
      'template_id': templateId,
      'plan_id': planId,
      'status': status,
      'started_on': '2026-03-10',
      'version': version,
    };

Map<String, dynamic> _plan({int version = 2}) => {
      'id': planId,
      'name': 'Tactical Fitness Prep',
      'goal': 'general',
      'archived': false,
      'version': version,
      'days': [
        {
          'id': dayId,
          'position': 0,
          'name': 'W1 Lower',
          'exercises': [
            {
              'id': entryId,
              'exercise_id': squatId,
              'position': 0,
              'target_sets': 4,
              'rep_min': 5,
              'rep_max': 6,
              'rest_seconds': 120,
            },
          ],
        },
      ],
    };

Map<String, dynamic> _planEntry(String exerciseId) => {
      'id': entryId,
      'plan_day_id': dayId,
      'exercise_id': exerciseId,
      'position': 0,
      'target_sets': 4,
      'rep_min': 5,
      'rep_max': 6,
      'rest_seconds': 120,
      'version': 1,
    };

void main() {
  late _FakeHttpClient http;
  late AuthClient auth;
  late RepSenseApi api;

  // Test-controlled payload pieces.
  var enrollConflict = false;
  var substituteConflict = false;
  List<Map<String, dynamic>> substitutes = [
    {
      'id': '99999999-9999-9999-9999-999999999999',
      'exercise_id': frontSquatId,
      'name': 'Front squat',
      'reason_code': 'preference',
      'note': 'Same pattern, front-loaded.',
      'provisional': false,
    },
  ];

  setUp(() async {
    enrollConflict = false;
    substituteConflict = false;
    substitutes = [
      {
        'id': '99999999-9999-9999-9999-999999999999',
        'exercise_id': frontSquatId,
        'name': 'Front squat',
        'reason_code': 'preference',
        'note': 'Same pattern, front-loaded.',
        'provisional': false,
      },
    ];

    http = _FakeHttpClient((wire) {
      if (wire.uri.path == '/auth/v1/token') {
        return _Reply(200, _tokenBody());
      }
      if (wire.uri.host == 'fake.api.test') {
        final key = '${wire.method} ${wire.uri.path}';
        if (key.startsWith('POST /v1/programs/enrollments/')) {
          final action = wire.uri.pathSegments.last;
          return _Reply(
            200,
            _envelope(
              _enrollment(
                  status: action == 'complete' ? 'completed' : 'dropped',
                  version: 2),
              version: 2,
            ),
          );
        }
        if (key.startsWith('POST /v1/programs/') &&
            key.endsWith('/enroll')) {
          if (enrollConflict) {
            return _Reply(409, {
              'code': 'conflict',
              'message': 'Already enrolled in this program',
              'current': _enrollment(),
            });
          }
          return _Reply(201, _envelope(_enrollment(), version: 1));
        }
        if (key == 'GET /v1/programs') {
          return _Reply(200, _envelope([
            _template(templateId,
                title: 'Tactical Fitness Prep',
                career: 'military',
                sourceLabel: 'ACFT',
                sourceVersion: '3'),
            _template(template2Id,
                title: 'Base Conditioning', career: 'general_tactical'),
          ]));
        }
        if (key.startsWith('GET /v1/programs/')) {
          return _Reply(200, _envelope(_programDetail(), version: 1));
        }
        if (key == 'GET /v1/plans') {
          return _Reply(200, _envelope([_plan()]));
        }
        if (key.startsWith('GET /v1/plans/')) {
          return _Reply(200, _envelope(_plan(version: 2), version: 2));
        }
        if (key.startsWith('POST /v1/plans/') &&
            key.endsWith('/substitute')) {
          if (substituteConflict) {
            return _Reply(409, {
              'code': 'conflict',
              'message': 'Stale version',
              'current': {'id': planId, 'version': 3},
            });
          }
          return _Reply(
            200,
            _envelope(
              {
                'entry': _planEntry(frontSquatId),
                'substitution': {
                  'id': '88888888-8888-8888-8888-888888888888',
                  'plan_exercise_id': entryId,
                  'from_exercise_id': squatId,
                  'to_exercise_id': frontSquatId,
                  'reason_code': 'preference',
                  'created_at': '2026-03-10T00:00:00Z',
                },
              },
              version: 3,
            ),
          );
        }
        if (key.startsWith('GET /v1/exercises/') &&
            key.endsWith('/substitutes')) {
          return _Reply(200, _envelope(substitutes));
        }
        if (key == 'GET /v1/exercises') {
          return _Reply(200, _envelope([
            {'id': squatId, 'name': 'Back squat'},
            {'id': frontSquatId, 'name': 'Front squat'},
          ]));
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

  group('ProgramsScreen (F19)', () {
    Future<void> pumpPrograms(WidgetTester tester) async {
      await tester.pumpWidget(shell(Scaffold(
          body: ProgramsScreen(service: ProgramsService(api)))));
      await tester.pumpAndSettle();
    }

    testWidgets('lists templates with honest source labels', (tester) async {
      await pumpPrograms(tester);

      expect(wires('GET /v1/programs'), hasLength(1));
      expect(find.text('Tactical Fitness Prep'), findsOneWidget);
      expect(find.text('Military'), findsOneWidget);
      expect(find.text('Standard: ACFT v3'), findsOneWidget);
      expect(find.text('Base Conditioning'), findsOneWidget);
      // null source_label must never imply an official standard.
      expect(
          find.text('General conditioning — not an official test standard.'),
          findsOneWidget);
    });

    testWidgets('enroll sends client id + Idempotency-Key and shows banner',
        (tester) async {
      await pumpPrograms(tester);
      await tester.tap(find.text('Tactical Fitness Prep'));
      await tester.pumpAndSettle();

      expect(wires('GET /v1/programs/$templateId'), hasLength(1));
      expect(find.text('Week 1 — Lower body'), findsOneWidget);
      expect(find.text('Back squat'), findsOneWidget);
      expect(find.text('4 × 6'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Enroll in program'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Enroll'));
      await tester.pumpAndSettle();

      final post =
          wires('POST /v1/programs/$templateId/enroll').single;
      expect(post.headers['idempotency-key'], isNotNull);
      expect(post.body['id'],
          matches(RegExp(r'^[0-9a-f-]{36}$')));

      expect(find.text('Enrolled — started 2026-03-10'), findsOneWidget);
      expect(find.textContaining('your plan was created'), findsOneWidget);
    });

    testWidgets('already-enrolled 409 surfaces the server message',
        (tester) async {
      enrollConflict = true;
      await pumpPrograms(tester);
      await tester.tap(find.text('Tactical Fitness Prep'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Enroll in program'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Enroll'));
      await tester.pumpAndSettle();

      expect(
          find.text('Already enrolled in this program'), findsOneWidget);
      // The conflict `current` row is adopted, so the banner is active.
      expect(find.text('Enrolled — started 2026-03-10'), findsOneWidget);
    });

    testWidgets('complete + drop send If-Match enrollment version',
        (tester) async {
      await pumpPrograms(tester);
      await tester.tap(find.text('Tactical Fitness Prep'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Enroll in program'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Enroll'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Mark complete'));
      await tester.pumpAndSettle();
      final complete =
          wires('POST /v1/programs/enrollments/$enrollmentId/complete')
              .single;
      expect(complete.headers['if-match'], '"1"');
      expect(find.text('Enrollment completed'), findsOneWidget);
    });

    testWidgets('drop asks for confirmation before posting', (tester) async {
      await pumpPrograms(tester);
      await tester.tap(find.text('Tactical Fitness Prep'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Enroll in program'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Enroll'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Drop'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Drop program'));
      await tester.pumpAndSettle();

      final drop =
          wires('POST /v1/programs/enrollments/$enrollmentId/drop')
              .single;
      expect(drop.headers['if-match'], '"1"');
      expect(find.text('Enrollment dropped'), findsOneWidget);
    });
  });

  group('PlanDetailScreen (F16)', () {
    Future<void> pumpPlan(WidgetTester tester) async {
      await tester.pumpWidget(shell(Scaffold(
          body: PlanDetailScreen(
        service: PlansService(api),
        planId: planId,
        catalog: CatalogService(api),
      ))));
      await tester.pumpAndSettle();
    }

    testWidgets('lists day exercises resolved through the catalog',
        (tester) async {
      await pumpPlan(tester);

      expect(wires('GET /v1/plans/$planId'), hasLength(1));
      expect(find.text('W1 Lower'), findsOneWidget);
      expect(find.text('Back squat'), findsOneWidget);
      expect(find.text('4 sets • 5–6 reps • 120s rest'), findsOneWidget);
      expect(find.text('Swap'), findsOneWidget);
    });

    testWidgets('swap sends If-Match plan version and updates the entry',
        (tester) async {
      await pumpPlan(tester);

      await tester.tap(find.text('Swap'));
      await tester.pumpAndSettle();
      expect(find.text('Substitutes for Back squat'), findsOneWidget);
      expect(find.text('Front squat'), findsOneWidget);
      expect(
          find.text('Same pattern, front-loaded.'), findsOneWidget);

      await tester.tap(find.text('Front squat'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Swap'));
      await tester.pumpAndSettle();

      final post = wires(
              'POST /v1/plans/$planId/exercises/$entryId/substitute')
          .single;
      expect(post.headers['if-match'], '"2"');
      expect(post.headers['idempotency-key'], isNotNull);
      expect(post.body['to_exercise_id'], frontSquatId);
      expect(post.body['reason_code'], 'preference');

      expect(find.text('Swapped to Front squat.'), findsOneWidget);
      // The entry row now shows the replacement exercise.
      expect(find.text('Front squat'), findsOneWidget);
      expect(find.text('Back squat'), findsNothing);
    });

    testWidgets('reason chip narrows substitutes via ?reason=',
        (tester) async {
      await pumpPlan(tester);
      await tester.tap(find.text('Swap'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Equipment'));
      await tester.pumpAndSettle();

      final filtered = http.sent.where((w) =>
          w.method == 'GET' &&
          w.uri.path == '/v1/exercises/$squatId/substitutes' &&
          w.uri.queryParameters['reason'] == 'equipment');
      expect(filtered, hasLength(1));
    });

    testWidgets('409 shows Plan changed and refetches the plan',
        (tester) async {
      substituteConflict = true;
      await pumpPlan(tester);

      await tester.tap(find.text('Swap'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Front squat'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Swap'));
      await tester.pumpAndSettle();

      expect(
          find.text('Plan changed — reloading latest.'), findsOneWidget);
      // Initial load + the post-conflict refetch.
      expect(wires('GET /v1/plans/$planId'), hasLength(2));
      // The stale mutation was not retried.
      expect(
          wires('POST /v1/plans/$planId/exercises/$entryId/substitute'),
          hasLength(1));
    });

    testWidgets('no published substitutes renders the honest empty state',
        (tester) async {
      substitutes = [];
      await pumpPlan(tester);
      await tester.tap(find.text('Swap'));
      await tester.pumpAndSettle();

      expect(
          find.text('No published substitutes for this exercise.'),
          findsOneWidget);
    });
  });

  group('not connected', () {
    testWidgets('ProgramsScreen renders an honest not-connected state',
        (tester) async {
      await tester.pumpWidget(
          shell(const Scaffold(body: ProgramsScreen(service: null))));
      await tester.pumpAndSettle();
      expect(find.text('Programs not connected'), findsOneWidget);
    });

    testWidgets('PlansScreen renders an honest not-connected state',
        (tester) async {
      await tester.pumpWidget(
          shell(const Scaffold(body: PlansScreen(service: null))));
      await tester.pumpAndSettle();
      expect(find.text('Plans not connected'), findsOneWidget);
    });
  });
}
