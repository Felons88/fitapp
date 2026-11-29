// GeneratedApi (tools/gen-dart-client.mjs output): each method hits the
// spec-derived path with the right verb, unwraps the {data, version,
// request_id} envelope into typed DTOs, and sends If-Match/Idempotency-Key
// on mutations. Widget-free; the fake HttpClient seam records the wire.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:repsense_mobile/core/api/generated/generated_api.dart';
import 'package:repsense_mobile/core/api/repsense_api.dart';
import 'package:repsense_mobile/core/auth/auth.dart';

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
  Map<String, String> flatten() => {for (final e in _values.entries) e.key: e.value.join(',')};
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

Map<String, dynamic> _envelope(Object? data) =>
    {'data': data, 'version': 0, 'request_id': 'req-test'};

const _workout = {
  'id': 'w-1',
  'owner_id': 'u-1',
  'title': 'Push day',
  'status': 'active',
  'started_at': '2026-01-05T10:00:00Z',
  'ended_at': null,
  'version': 2,
};

const _set = {
  'id': 's-1',
  'workout_id': 'w-1',
  'exercise_id': 'ex-1',
  'set_index': 0,
  'reps': 8,
  'weight': 60.0,
  'unit': 'kg',
  'rpe': null,
  'source': 'manual',
  'version': 1,
};

const _exercise = {
  'id': 'ex-1',
  'slug': 'barbell-bench-press',
  'name': 'Barbell Bench Press',
  'pattern': 'push',
  'equipment': ['barbell', 'bench'],
  'difficulty': 'intermediate',
  'instructions': 'Press the bar from the chest.',
  'camera_tracking_status': 'validated',
  'muscles': [
    {'muscle': 'chest', 'role': 'primary'},
    {'muscle': 'triceps', 'role': 'secondary'},
  ],
};

void main() {
  late _FakeHttpClient http;
  late GeneratedApi gen;

  _Wire wireFor(String method, String path) => http.sent
      .firstWhere((w) => '${w.method} ${w.uri.path}' == '$method $path');

  setUp(() async {
    http = _FakeHttpClient((wire) {
      if (wire.uri.path == '/auth/v1/token') {
        return _Reply(200, {
          'access_token': 'access-1',
          'refresh_token': 'refresh-1',
          'expires_in': 3600,
          'token_type': 'bearer',
          'user': {'id': 'u-1', 'email': 'dev@local.test'},
        });
      }
      if (wire.uri.host == 'fake.api.test') {
        switch ('${wire.method} ${wire.uri.path}') {
          case 'GET /v1/workouts':
            return _Reply(200, _envelope([_workout]));
          case 'GET /v1/workouts/w-1':
            return _Reply(200, _envelope({..._workout, 'sets': [_set]}));
          case 'POST /v1/workouts/w-1/sets':
            return _Reply(201, _envelope(_set));
          case 'PATCH /v1/workouts/w-1':
            return _Reply(200, _envelope({..._workout, 'status': 'completed'}));
          case 'GET /v1/exercises':
            return _Reply(200, _envelope([_exercise]));
        }
      }
      return const _Reply(404, {'code': 'not_found', 'message': 'nope'});
    });
    final auth = AuthClient(
      baseUrl: 'http://fake.auth.test/auth/v1',
      store: MemorySessionStore(),
      clientFactory: () => http,
    );
    await auth.signIn('dev@local.test', 'hunter22');
    final api = RepSenseApi(
      baseUrl: 'http://fake.api.test',
      auth: auth,
      clientFactory: () => http,
    );
    // auth + clientFactory are the PATCH/DELETE transport seam (verbs
    // RepSenseApi cannot send); sharing the fake keeps the wire visible.
    gen = GeneratedApi(api, auth: auth, clientFactory: () => http);
  });

  test('getWorkouts sends GET /v1/workouts and parses the data list', () async {
    final workouts = await gen.getWorkouts();
    final wire = wireFor('GET', '/v1/workouts');
    expect(wire.uri.query, isEmpty);
    expect(workouts, hasLength(1));
    expect(workouts.single.id, 'w-1');
    expect(workouts.single.status, 'active');
    expect(workouts.single.version, 2);
  });

  test('getWorkout parses WorkoutDetail incl. nested sets', () async {
    final detail = await gen.getWorkout('w-1');
    expect(detail.workout.title, 'Push day');
    expect(detail.sets, hasLength(1));
    expect(detail.sets.single.reps, 8);
    expect(detail.sets.single.weight, 60.0);
    expect(detail.sets.single.unit, 'kg');
  });

  test('createWorkoutSet POSTs the body to the workout-scoped path', () async {
    final set = await gen.createWorkoutSet('w-1', {
      'id': 's-1',
      'exercise_id': 'ex-1',
      'set_index': 0,
      'reps': 8,
      'weight': 60.0,
      'unit': 'kg',
      'source': 'manual',
      'performed_at': '2026-01-05T10:01:00Z',
    });
    final wire = wireFor('POST', '/v1/workouts/w-1/sets');
    expect(wire.body['reps'], 8);
    expect(wire.body['unit'], 'kg');
    expect(wire.headers['idempotency-key'], isNotNull);
    expect(set.workoutId, 'w-1');
    expect(set.reps, 8);
  });

  test('patchWorkout sends If-Match quoted plus an Idempotency-Key', () async {
    final updated =
        await gen.patchWorkout('w-1', {'status': 'completed'}, version: 3);
    final wire = wireFor('PATCH', '/v1/workouts/w-1');
    expect(wire.headers['if-match'], '"3"');
    expect(wire.headers['idempotency-key'], isNotNull);
    expect(updated.status, 'completed');
  });

  test('getExercises encodes query params and parses Exercise DTOs', () async {
    final exercises = await gen.getExercises(q: 'bench', limit: 5);
    final wire = wireFor('GET', '/v1/exercises');
    expect(wire.uri.query, contains('q=bench'));
    expect(wire.uri.query, contains('limit=5'));
    expect(exercises.single.slug, 'barbell-bench-press');
    expect(exercises.single.muscles, hasLength(2));
    expect(exercises.single.muscles.first.muscle, 'chest');
    expect(exercises.single.muscles.first.role, 'primary');
  });
}
