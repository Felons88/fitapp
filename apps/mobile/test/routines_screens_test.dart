import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:repsense_mobile/core/api/repsense_api.dart';
import 'package:repsense_mobile/core/auth/auth.dart';
import 'package:repsense_mobile/design/theme.dart';
import 'package:repsense_mobile/features/library/catalog_service.dart';
import 'package:repsense_mobile/features/routines/routines_screen.dart';
import 'package:repsense_mobile/features/routines/routines_service.dart';

// Same seam as journal_screens_test.dart: real RepSenseApi + real signed-in
// AuthClient over an in-memory HttpClient, so tests exercise the real
// getJson/postJson envelope + ApiError path — and the RoutinesService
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

Map<String, dynamic> _envelope(Object? data, {int version = 0}) =>
    {'data': data, 'version': version, 'request_id': 'req-test'};

const _r1 = 'aaaaaaaa-1111-2222-3333-444444444441';
const _rx1 = 'bbbbbbbb-1111-2222-3333-444444444441';

const _uuidPattern =
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';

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

Map<String, dynamic> _rx({
  required String id,
  required String exerciseId,
  required int position,
  int targetSets = 4,
  int repMin = 6,
  int repMax = 10,
  int restSeconds = 120,
}) =>
    {
      'id': id,
      'exercise_id': exerciseId,
      'position': position,
      'target_sets': targetSets,
      'rep_min': repMin,
      'rep_max': repMax,
      'rest_seconds': restSeconds,
    };

Map<String, dynamic> _routine({
  required String id,
  required String name,
  bool archived = false,
  int version = 1,
  List<Map<String, dynamic>>? exercises,
}) =>
    {
      'id': id,
      'name': name,
      'archived': archived,
      'version': version,
      'exercises': exercises ?? const [],
    };

void main() {
  late _FakeHttpClient http;
  late AuthClient auth;
  late RepSenseApi api;

  var routines = <Map<String, dynamic>>[];
  var failApi = false;

  setUp(() async {
    failApi = false;
    routines = [
      _routine(
        id: _r1,
        name: 'Push day',
        version: 1,
        exercises: [
          _rx(id: _rx1, exerciseId: 'e-1', position: 0),
          _rx(
              id: 'bbbbbbbb-1111-2222-3333-444444444442',
              exerciseId: 'e-2',
              position: 1),
        ],
      ),
    ];

    http = _FakeHttpClient((wire) {
      if (wire.uri.path == '/auth/v1/token') return _Reply(200, _tokenBody());
      if (wire.uri.host == 'fake.api.test') {
        if (failApi) {
          return const _Reply(
              500, {'code': 'boom', 'message': 'API exploded'});
        }
        final key = '${wire.method} ${wire.uri.path}';
        if (key == 'GET /v1/exercises') {
          return _Reply(200, _envelope(_exercises));
        }
        if (key == 'GET /v1/routines') {
          // Server filters archived rows out of the list.
          return _Reply(
              200,
              _envelope([
                for (final r in routines)
                  if (r['archived'] != true) r,
              ]));
        }
        if (key == 'POST /v1/routines') {
          final row = _routine(
            id: wire.body['id'] as String,
            name: wire.body['name'] as String,
            exercises: [
              for (final e in (wire.body['exercises'] as List? ?? const []))
                _rx(
                  id: (e as Map)['id'] as String,
                  exerciseId: e['exercise_id'] as String,
                  position:
                      (wire.body['exercises'] as List).indexOf(e),
                  targetSets: (e['target_sets'] as num).toInt(),
                  repMin: (e['rep_min'] as num).toInt(),
                  repMax: (e['rep_max'] as num).toInt(),
                  restSeconds: (e['rest_seconds'] as num).toInt(),
                ),
            ],
          );
          routines = [row, ...routines];
          return _Reply(201, _envelope(row, version: 1));
        }
        if (key.startsWith('GET /v1/routines/')) {
          final id = key.substring('GET /v1/routines/'.length);
          final row = routines.where((r) => r['id'] == id).firstOrNull;
          if (row == null) {
            return const _Reply(
                404, {'code': 'not_found', 'message': 'Resource not found'});
          }
          return _Reply(
              200, _envelope(row, version: (row['version'] as num).toInt()));
        }
        if (key.startsWith('PATCH /v1/routines/')) {
          final id = key.substring('PATCH /v1/routines/'.length);
          final i = routines.indexWhere((r) => r['id'] == id);
          if (i < 0) {
            return const _Reply(
                404, {'code': 'not_found', 'message': 'Resource not found'});
          }
          final cur = routines[i];
          if (wire.headers['if-match'] != '"${cur['version']}"') {
            return _Reply(409, {
              'code': 'conflict',
              'message': 'Stale version',
              'current': cur,
            });
          }
          final b = wire.body;
          routines[i] = {
            ...cur,
            if (b['name'] != null) 'name': b['name'],
            if (b['archived'] != null) 'archived': b['archived'],
            if (b['exercises'] != null)
              'exercises': [
                for (final e in (b['exercises'] as List))
                  _rx(
                    id: (e as Map)['id'] as String? ??
                        'generated-${(b['exercises'] as List).indexOf(e)}',
                    exerciseId: e['exercise_id'] as String,
                    position: (b['exercises'] as List).indexOf(e),
                    targetSets: (e['target_sets'] as num).toInt(),
                    repMin: (e['rep_min'] as num).toInt(),
                    repMax: (e['rep_max'] as num).toInt(),
                    restSeconds: (e['rest_seconds'] as num).toInt(),
                  ),
              ],
            'version': (cur['version'] as int) + 1,
          };
          return _Reply(200,
              _envelope(routines[i], version: routines[i]['version'] as int));
        }
        if (key.startsWith('DELETE /v1/routines/')) {
          final id = key.substring('DELETE /v1/routines/'.length);
          final i = routines.indexWhere((r) => r['id'] == id);
          if (i < 0) {
            return const _Reply(
                404, {'code': 'not_found', 'message': 'Resource not found'});
          }
          if (wire.headers['if-match'] != '"${routines[i]['version']}"') {
            return _Reply(409, {
              'code': 'conflict',
              'message': 'Stale version',
              'current': routines[i],
            });
          }
          routines = routines.where((r) => r['id'] != id).toList();
          return _Reply(200, _envelope({'id': id, 'deleted': true}));
        }
        if (key.startsWith('POST /v1/routines/') &&
            key.endsWith('/copy')) {
          final id = key.substring(
              'POST /v1/routines/'.length, key.length - '/copy'.length);
          final src = routines.where((r) => r['id'] == id).firstOrNull;
          if (src == null) {
            return const _Reply(
                404, {'code': 'not_found', 'message': 'Resource not found'});
          }
          final copy = _routine(
            id: wire.body['id'] as String,
            name: (wire.body['name'] as String?) ?? '${src['name']} (copy)',
            exercises: [
              for (final e in (src['exercises'] as List))
                Map<String, dynamic>.from(e as Map),
            ],
          );
          routines = [copy, ...routines];
          return _Reply(201, _envelope(copy, version: 1));
        }
        return const _Reply(404, {'code': 'not_found', 'message': 'nope'});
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

  RoutinesService routinesService() =>
      RoutinesService(api, auth: auth, clientFactory: () => http);

  List<_Wire> wires(String methodAndPath) => http.sent
      .where((w) => '${w.method} ${w.uri.path}' == methodAndPath)
      .toList();

  Future<void> pumpRoutines(WidgetTester tester) async {
    await tester.pumpWidget(shell(RoutinesScreen(
      service: routinesService(),
      catalog: CatalogService(api),
    )));
    await tester.pumpAndSettle();
  }

  group('RoutinesScreen', () {
    testWidgets('list renders names, counts and catalog-resolved exercises',
        (tester) async {
      await pumpRoutines(tester);

      expect(wires('GET /v1/routines'), hasLength(1));
      expect(find.text('Routines'), findsOneWidget);
      expect(find.text('Push day'), findsOneWidget);
      expect(
          find.text('2 exercises — Back Squat, Bench Press'), findsOneWidget);
      expect(find.text('archived'), findsNothing);
    });

    testWidgets('empty list renders an honest empty state', (tester) async {
      routines = [];
      await pumpRoutines(tester);
      expect(find.text('No routines yet'), findsOneWidget);
      expect(find.text('New routine'), findsOneWidget);
    });

    testWidgets('create posts the CreateRoutine contract with uuids',
        (tester) async {
      await pumpRoutines(tester);

      await tester.tap(find.text('New routine'));
      await tester.pumpAndSettle();

      // Only the name field exists before exercises are added.
      await tester.enterText(find.byType(TextField).first, 'Leg day');

      // Exercise picker from the catalog.
      await tester.tap(find.text('Add exercise'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Back Squat'));
      await tester.pumpAndSettle();
      expect(find.text('1. Back Squat'), findsOneWidget);

      await tester.tap(find.text('Save routine'));
      await tester.pumpAndSettle();

      final post = wires('POST /v1/routines').single;
      expect(post.body['id'], matches(_uuidPattern));
      expect(post.body['name'], 'Leg day');
      expect(post.headers['idempotency-key'], isNotNull);
      expect(post.headers['authorization'], 'Bearer access-1');
      final ex = (post.body['exercises'] as List).single as Map;
      expect(ex['id'], matches(_uuidPattern));
      expect(ex['exercise_id'], 'e-1');
      expect(ex['target_sets'], 3);
      expect(ex['rep_min'], 8);
      expect(ex['rep_max'], 12);
      expect(ex['rest_seconds'], 90);

      // Server truth refetched: the new routine is in the list.
      expect(wires('GET /v1/routines'), hasLength(2));
      expect(find.text('Leg day'), findsOneWidget);
    });

    testWidgets('edit PATCHes name + exercises with quoted If-Match',
        (tester) async {
      await pumpRoutines(tester);

      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();

      // Name prefilled; existing exercises kept with their row ids.
      expect(find.widgetWithText(TextField, 'Push day'), findsOneWidget);
      expect(find.text('1. Back Squat'), findsOneWidget);
      await tester.enterText(
          find.widgetWithText(TextField, 'Push day'), 'Push day v2');
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();

      final patch = wires('PATCH /v1/routines/$_r1').single;
      expect(patch.headers['if-match'], '"1"');
      expect(patch.headers['idempotency-key'], isNotNull);
      expect(patch.headers['authorization'], 'Bearer access-1');
      expect(patch.body['name'], 'Push day v2');
      final ex = (patch.body['exercises'] as List);
      expect(ex, hasLength(2));
      expect((ex.first as Map)['id'], _rx1);
      expect((ex.first as Map)['exercise_id'], 'e-1');
      expect((ex.first as Map)['target_sets'], 4);
      expect((ex.first as Map)['rep_min'], 6);
      expect((ex.first as Map)['rep_max'], 10);
      expect((ex.first as Map)['rest_seconds'], 120);

      expect(find.text('Push day v2'), findsOneWidget);
    });

    testWidgets('409 on save shows conflict banner; reload-latest refetches',
        (tester) async {
      await pumpRoutines(tester);

      // The routine changes elsewhere after the list was read.
      routines[0] = {
        ...routines[0],
        'name': 'Push day (edited elsewhere)',
        'version': 2,
      };

      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();

      // 409 — the stale write is refused and the banner offers a
      // reload-latest path instead of clobbering.
      final patch = wires('PATCH /v1/routines/$_r1').single;
      expect(patch.headers['if-match'], '"1"');
      expect(find.text('Changed elsewhere'), findsOneWidget);
      expect(find.text('Reload latest'), findsOneWidget);

      await tester.tap(find.text('Reload latest'));
      await tester.pumpAndSettle();

      // Reload refetched the routine and adopted the server name + version.
      expect(wires('GET /v1/routines/$_r1'), hasLength(1));
      expect(
          find.widgetWithText(TextField, 'Push day (edited elsewhere)'),
          findsOneWidget);
      expect(find.text('Changed elsewhere'), findsNothing);

      // Saving now sends the fresh version and succeeds.
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      final retries = wires('PATCH /v1/routines/$_r1');
      expect(retries, hasLength(2));
      expect(retries.last.headers['if-match'], '"2"');
      expect(find.text('Push day (edited elsewhere)'), findsOneWidget);
    });

    testWidgets('archive asks for confirmation then PATCHes archived:true',
        (tester) async {
      await pumpRoutines(tester);

      await tester.tap(find.text('Archive'));
      await tester.pumpAndSettle();
      expect(find.text('Archive "Push day"?'), findsOneWidget);
      // Cancel does not send anything.
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(wires('PATCH /v1/routines/$_r1'), isEmpty);

      await tester.tap(find.text('Archive'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Archive'));
      await tester.pumpAndSettle();

      final patch = wires('PATCH /v1/routines/$_r1').single;
      expect(patch.headers['if-match'], '"1"');
      expect(patch.headers['idempotency-key'], isNotNull);
      expect(patch.body['archived'], true);

      // The server list filters archived rows — the tile is gone.
      expect(find.text('Push day'), findsNothing);
      expect(find.text('No routines yet'), findsOneWidget);
    });

    testWidgets('copy POSTs a fresh uuid; the copy lands in the list',
        (tester) async {
      await pumpRoutines(tester);

      await tester.tap(find.text('Copy'));
      await tester.pumpAndSettle();

      final post = wires('POST /v1/routines/$_r1/copy').single;
      expect(post.body['id'], matches(_uuidPattern));
      expect(post.headers['idempotency-key'], isNotNull);
      expect(post.headers['authorization'], 'Bearer access-1');

      expect(find.text('Push day (copy)'), findsOneWidget);
      expect(find.text('Push day'), findsOneWidget);
    });

    testWidgets('deleteRoutine sends DELETE with quoted If-Match',
        (tester) async {
      // No UI exposes delete yet; the service contract still gets a direct
      // wire-level check.
      final service = routinesService();
      final routine = (await service.listRoutines()).single;
      await service.deleteRoutine(routine);

      final del = wires('DELETE /v1/routines/$_r1').single;
      expect(del.headers['if-match'], '"1"');
      expect(del.headers['idempotency-key'], isNotNull);
      expect(del.headers['authorization'], 'Bearer access-1');
      expect(await service.listRoutines(), isEmpty);
    });

    testWidgets('error state retries', (tester) async {
      failApi = true;
      await pumpRoutines(tester);
      expect(find.text('API exploded'), findsOneWidget);

      failApi = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Push day'), findsOneWidget);
    });

    testWidgets('renders an honest not-connected state', (tester) async {
      await tester.pumpWidget(shell(const RoutinesScreen(service: null)));
      await tester.pumpAndSettle();
      expect(find.text('Routines not connected'), findsOneWidget);
    });
  });
}
