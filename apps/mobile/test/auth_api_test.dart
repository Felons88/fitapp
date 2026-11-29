import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:repsense_mobile/core/api/repsense_api.dart';
import 'package:repsense_mobile/core/auth/auth.dart';
import 'package:repsense_mobile/features/offline/journal.dart';
import 'package:repsense_mobile/features/offline/pending_workout.dart';
import 'package:repsense_mobile/features/offline/sync.dart';
import 'package:repsense_mobile/features/train/domain/workout_draft.dart';

// NOTE: this file intentionally contains no `testWidgets`. A real loopback
// HttpServer backs every test — flutter_test swaps HttpClient for a 400-only
// mock once the widget-test binding initializes, so widget coverage lives in
// auth_widget_test.dart with an injected fake HttpClient instead.

/// A recorded inbound HTTP request to the fake backend.
class _Req {
  _Req(this.method, this.uri, this.body, this.headers);

  final String method;
  final Uri uri;
  final Map<String, dynamic> body;
  final HttpHeaders headers;

  String? header(String name) => headers.value(name);
}

class _Reply {
  const _Reply(this.status, this.body);

  final int status;
  final Map<String, dynamic> body;
}

/// Loopback fake for BOTH GoTrue (`/auth/v1/*`) and the RepSense API
/// (`/v1/*`) — tests never touch real Supabase.
class _FakeBackend {
  HttpServer? _server;
  final requests = <_Req>[];
  Future<_Reply> Function(_Req req)? onRequest;

  Future<String> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen((req) async {
      final text = await utf8.decodeStream(req);
      var body = <String, dynamic>{};
      if (text.isNotEmpty) {
        try {
          body = Map<String, dynamic>.from(jsonDecode(text) as Map);
        } on FormatException {
          body = {};
        }
      }
      final rec = _Req(req.method, req.uri, body, req.headers);
      requests.add(rec);
      final reply = await onRequest?.call(rec) ??
          const _Reply(404, {'code': 'not_found'});
      req.response.statusCode = reply.status;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode(reply.body));
      await req.response.close();
    });
    return 'http://127.0.0.1:${_server!.port}';
  }

  List<_Req> to(String pathPrefix) =>
      requests.where((r) => r.uri.path.startsWith(pathPrefix)).toList();

  Future<void> stop() async => _server?.close(force: true);
}

Map<String, dynamic> tokenBody({
  String access = 'access-1',
  String refresh = 'refresh-1',
  int expiresIn = 3600,
}) =>
    {
      'access_token': access,
      'refresh_token': refresh,
      'expires_in': expiresIn,
      'token_type': 'bearer',
      'user': {'id': 'u-1', 'email': 'dev@local.test'},
    };

AuthSession storedSession({Duration validFor = const Duration(hours: 1)}) =>
    AuthSession(
      accessToken: 'stored-access',
      refreshToken: 'stored-refresh',
      expiresAt: DateTime.now().toUtc().add(validFor),
      user: const AuthUser(id: 'u-1', email: 'dev@local.test'),
    );

void main() {
  late _FakeBackend server;
  late String base;

  setUp(() async {
    server = _FakeBackend();
    base = await server.start();
  });

  tearDown(() async => server.stop());

  Future<AuthClient> signedInAuth(MemorySessionStore store) async {
    final auth = AuthClient(baseUrl: '$base/auth/v1', store: store);
    await auth.restore();
    return auth;
  }

  group('AuthClient', () {
    test('signIn persists the session and emits signedIn', () async {
      server.onRequest = (r) async => r.uri.path == '/auth/v1/token'
          ? _Reply(200, tokenBody())
          : const _Reply(400, {'error_code': 'unexpected'});
      final store = MemorySessionStore();
      final auth = AuthClient(baseUrl: '$base/auth/v1', store: store);
      final seen = <AuthState>[];
      final sub = auth.changes.listen(seen.add);

      final session = await auth.signIn('dev@local.test', 'hunter22');

      expect(session.accessToken, 'access-1');
      expect(auth.isSignedIn, isTrue);
      expect((await store.read())!.refreshToken, 'refresh-1');
      expect(seen.last.isSignedIn, isTrue);
      expect(seen.last.email, 'dev@local.test');

      final req = server.requests.single;
      expect(req.method, 'POST');
      expect(req.uri.path, '/auth/v1/token');
      expect(req.uri.query, 'grant_type=password');
      expect(req.body, {'email': 'dev@local.test', 'password': 'hunter22'});
      await sub.cancel();
      await auth.dispose();
    });

    test('validAccessToken refreshes an expired session before returning',
        () async {
      server.onRequest = (r) async =>
          r.uri.query == 'grant_type=refresh_token'
              ? _Reply(200, tokenBody(access: 'fresh-access', refresh: 'r-2'))
              : const _Reply(400, {'error_code': 'unexpected'});
      final store = MemorySessionStore(
          storedSession(validFor: const Duration(minutes: -5)));
      final auth = AuthClient(baseUrl: '$base/auth/v1', store: store);
      await auth.restore();

      final token = await auth.validAccessToken();

      expect(token, 'fresh-access');
      final refresh = server.requests.single;
      expect(refresh.uri.path, '/auth/v1/token');
      expect(refresh.uri.query, 'grant_type=refresh_token');
      expect(refresh.body['refresh_token'], 'stored-refresh');
      expect((await store.read())!.refreshToken, 'r-2');
      await auth.dispose();
    });

    test('a rejected refresh token drops the session and emits signedOut',
        () async {
      server.onRequest = (r) async =>
          const _Reply(400, {'error_code': 'invalid_grant', 'msg': 'expired'});
      final store = MemorySessionStore(storedSession());
      final auth = AuthClient(baseUrl: '$base/auth/v1', store: store);
      await auth.restore();
      final seen = <AuthState>[];
      final sub = auth.changes.listen(seen.add);

      await expectLater(auth.refresh(), throwsA(isA<AuthException>()));

      expect(auth.isSignedIn, isFalse);
      expect(await store.read(), isNull);
      expect(seen.last.isSignedIn, isFalse);
      await sub.cancel();
      await auth.dispose();
    });
  });

  group('RepSenseApi', () {
    test('attaches Authorization, Idempotency-Key and If-Match verbatim',
        () async {
      server.onRequest = (r) async => const _Reply(201, {'ok': true});
      final auth = await signedInAuth(MemorySessionStore(storedSession()));
      final api = RepSenseApi(baseUrl: base, auth: auth);

      final res = await api.post(
        '/v1/workouts/w1',
        {'title': 'lift'},
        {'Idempotency-Key': 'op-123', 'If-Match': '"3"'},
      );

      expect(res.status, 201);
      final req = server.requests.single;
      expect(req.uri.path, '/v1/workouts/w1');
      expect(req.header('authorization'), 'Bearer stored-access');
      expect(req.header('idempotency-key'), 'op-123');
      expect(req.header('if-match'), '"3"');
      expect(req.header('content-type'), contains('application/json'));
      expect(req.body['title'], 'lift');
      await auth.dispose();
    });

    test('401 -> refresh -> retry once -> typed ApiError', () async {
      var apiCalls = 0;
      server.onRequest = (r) async {
        if (r.uri.path == '/auth/v1/token') {
          return _Reply(200, tokenBody(access: 'refreshed-access'));
        }
        apiCalls++;
        return _Reply(401, {
          'code': apiCalls == 1 ? 'token_expired' : 'still_denied',
          'message': 'Not authorized',
        });
      };
      final auth = await signedInAuth(MemorySessionStore(storedSession()));
      final api = RepSenseApi(baseUrl: base, auth: auth);

      await expectLater(
        api.postJson('/v1/thing', {'a': 1}),
        throwsA(isA<ApiError>()
            .having((e) => e.status, 'status', 401)
            .having((e) => e.code, 'code', 'still_denied')),
      );

      expect(apiCalls, 2, reason: 'one retry after refresh, never more');
      expect(server.to('/auth/v1/token'), hasLength(1));
      // The retried request rode the refreshed token.
      final posts = server.to('/v1/thing');
      expect(posts[0].header('authorization'), 'Bearer stored-access');
      expect(posts[1].header('authorization'), 'Bearer refreshed-access');
      // postJson supplies its own idempotency key.
      expect(posts[0].header('idempotency-key'), isNotNull);
      await auth.dispose();
    });

    test('problem+json 409 exposes current + field_errors on ApiError',
        () async {
      server.onRequest = (r) async => const _Reply(409, {
            'code': 'version_conflict',
            'message': 'Stale version',
            'field_errors': {
              'title': ['required', 'too long'],
              'version': 'stale',
            },
            'current': {'id': 'w1', 'title': 'server title', 'version': 7},
          });
      final auth = await signedInAuth(MemorySessionStore(storedSession()));
      final api = RepSenseApi(baseUrl: base, auth: auth);

      // Direct feature calls: typed error carrying the server's `current`.
      await expectLater(
        api.postJson('/v1/workouts/w1', {'title': 'local'}),
        throwsA(isA<ApiError>()
            .having((e) => e.conflictCurrent?['version'], 'current.version', 7)
            .having((e) => e.fieldErrors['title'], 'title errors',
                'required, too long')
            .having((e) => e.code, 'code', 'version_conflict')),
      );

      // Transport seam (used by SyncEngine): the 409 response — including
      // `current` — returns to the engine, which marks failed_conflict.
      final res = await api.post(
          '/v1/workouts/w1', {'title': 'local'}, {'Idempotency-Key': 'k'});
      expect(res.status, 409);
      expect(res.body['current'], isA<Map>());
      expect((res.body['current'] as Map)['version'], 7);
      await auth.dispose();
    });

    test('network failure surfaces as TransportException for the engine',
        () async {
      final auth = await signedInAuth(MemorySessionStore(storedSession()));
      // Port 1 on loopback refuses connections.
      final api = RepSenseApi(baseUrl: 'http://127.0.0.1:1', auth: auth);
      await expectLater(
        api.post('/v1/x', {}, const {}),
        throwsA(isA<TransportException>()),
      );
      await auth.dispose();
    });
  });

  group('sync wiring', () {
    test('SyncEngine drains journaled sets through RepSenseApi', () async {
      server.onRequest = (r) async => const _Reply(201, {'ok': true});
      final auth = await signedInAuth(MemorySessionStore(storedSession()));
      final api = RepSenseApi(baseUrl: base, auth: auth);
      final journal = await Journal.open(InMemoryJournalStore());
      final pending = PendingWorkoutJournal(journal);
      final engine = SyncEngine(journal: journal, transport: api);

      final op = await pending.enqueueSetConfirmation(
        workoutId: 'w1',
        exerciseId: 'e1',
        setIndex: 0,
        reps: 8,
        weight: 60,
        unit: WeightUnit.kg,
      );
      final result = await engine.drain();

      expect(result.fullyDrained, isTrue);
      expect(op.status, OpStatus.acked);
      final req = server.to('/v1/workouts/w1/sets').single;
      expect(req.header('idempotency-key'), op.opId);
      expect(req.header('authorization'), 'Bearer stored-access');
      expect(req.body['reps'], 8);
      await auth.dispose();
    });
  });
}
