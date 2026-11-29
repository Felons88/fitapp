import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:repsense_mobile/core/api/repsense_api.dart';
import 'package:repsense_mobile/core/auth/auth.dart';
import 'package:repsense_mobile/design/theme.dart';
import 'package:repsense_mobile/features/journal/journal_screen.dart';
import 'package:repsense_mobile/features/journal/journal_service.dart';
import 'package:repsense_mobile/features/memory/memory_screen.dart';
import 'package:repsense_mobile/features/memory/memory_service.dart';
import 'package:repsense_mobile/features/progress/progress_screen.dart';
import 'package:repsense_mobile/features/progress/progress_service.dart';
import 'package:repsense_mobile/features/reports/reports_screen.dart';
import 'package:repsense_mobile/features/reports/reports_service.dart';

// Same seam as calendar_analytics_test.dart: real RepSenseApi + real
// signed-in AuthClient over an in-memory HttpClient, so tests exercise the
// real getJson/postJson/putJson envelope + ApiError path — and the
// MemoryService DELETE transport — with assertions on wire payloads and the
// quoted If-Match header.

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

Map<String, dynamic> _mem({
  required String key,
  required Object? value,
  required String provenance,
  double confidence = 1,
  String consentBasis = 'personalization',
  int version = 1,
}) =>
    {
      'key': key,
      'value': value,
      'provenance': provenance,
      'confidence': confidence,
      'provisional': provenance == 'ai_inferred',
      'consent_basis': consentBasis,
      'updated_at': '2026-03-02T10:00:00.000Z',
      'version': version,
    };

Map<String, dynamic> _report({
  required String id,
  required String weekStart,
  required Map<String, dynamic> metrics,
}) =>
    {
      'id': id,
      'owner_id': 'u-1',
      'week_start': weekStart,
      'metrics': metrics,
      'narrative': null,
      'source': 'deterministic',
      'generated_at': '2026-03-09T06:00:00.000Z',
      'version': 1,
    };

final _streak = {'weeks': const [], 'streakWeeks': 0};
final _progress = {'weekly_volume': const [], 'records': const []};
final _achievements = {'earned': const [], 'available': const []};

void main() {
  late _FakeHttpClient http;
  late AuthClient auth;
  late RepSenseApi api;

  var memories = <Map<String, dynamic>>[];
  var reports = <Map<String, dynamic>>[];
  var failMemory = false;
  var failReports = false;

  setUp(() async {
    failMemory = false;
    failReports = false;
    memories = [
      _mem(key: 'goal', value: 'Run a 10k under 50 minutes',
          provenance: 'user_stated', version: 2),
      _mem(key: 'prefers_morning', value: 'trains before work',
          provenance: 'ai_inferred', confidence: 0.6,
          consentBasis: 'coaching'),
      _mem(key: 'avg_weekly_volume', value: 4200,
          provenance: 'system_derived', consentBasis: 'reports',
          version: 3),
    ];
    reports = [
      _report(
        id: '99999999-1111-2222-3333-444444444401',
        weekStart: '2026-03-02',
        metrics: {
          'week_start': '2026-03-02',
          'workouts': 3,
          'sets': 12,
          'reps': 48,
          'volume_kg': 4500,
          'streak_weeks': 2,
          'pr_count': 1,
          'top_exercises': [
            {
              'exercise_id': '11111111-2222-3333-4444-555555555551',
              'name': 'Bench Press',
              'sets': 12,
              'reps': 60,
              'volume_kg': 5400,
            },
          ],
        },
      ),
    ];

    http = _FakeHttpClient((wire) {
      if (wire.uri.path == '/auth/v1/token') return _Reply(200, _tokenBody());
      if (wire.uri.host == 'fake.api.test') {
        final key = '${wire.method} ${wire.uri.path}';
        if (key == 'GET /v1/me/memory') {
          return failMemory
              ? const _Reply(500, {'code': 'internal', 'message': 'memory unavailable'})
              : _Reply(200, _envelope(
                  [...memories]..sort((a, b) =>
                      (a['key'] as String).compareTo(b['key'] as String))));
        }
        if (key.startsWith('PUT /v1/me/memory/')) {
          final k = key.substring('PUT /v1/me/memory/'.length);
          final i = memories.indexWhere((m) => m['key'] == k);
          if (i < 0) {
            final row = _mem(
                key: k,
                value: wire.body['value'],
                provenance: 'user_stated',
                consentBasis:
                    wire.body['consent_basis'] as String? ?? 'personalization');
            memories = [...memories, row];
            return _Reply(201, _envelope(row));
          }
          final cur = memories[i];
          final match = wire.headers['if-match'];
          if (match == null) {
            return _Reply(409, {
              'code': 'conflict',
              'message': 'If-Match is required to edit an existing memory',
              'current': cur,
            });
          }
          if (match != '"${cur['version']}"') {
            return _Reply(409, {
              'code': 'conflict',
              'message': 'Stale version',
              'current': cur,
            });
          }
          memories[i] = {
            ...cur,
            'value': wire.body['value'],
            'provenance': 'user_stated',
            'confidence': 1,
            'provisional': false,
            'consent_basis':
                wire.body['consent_basis'] as String? ?? cur['consent_basis'],
            'version': (cur['version'] as int) + 1,
          };
          return _Reply(200, _envelope(memories[i]));
        }
        if (key.startsWith('DELETE /v1/me/memory/')) {
          final k = key.substring('DELETE /v1/me/memory/'.length);
          final exists = memories.any((m) => m['key'] == k);
          if (!exists) {
            return const _Reply(404, {'code': 'not_found', 'message': 'Resource not found'});
          }
          memories = memories.where((m) => m['key'] != k).toList();
          return _Reply(200, _envelope({'key': k, 'deleted': true}));
        }
        if (key == 'GET /v1/reports/weekly') {
          return failReports
              ? const _Reply(500, {'code': 'internal', 'message': 'reports unavailable'})
              : _Reply(200, _envelope(reports));
        }
        if (key == 'POST /v1/reports/weekly/generate') {
          final row = _report(
            id: '99999999-1111-2222-3333-444444444402',
            weekStart: '2026-03-09',
            metrics: {
              'week_start': '2026-03-09',
              'workouts': 2,
              'sets': 8,
              'reps': 30,
              'volume_kg': 2800,
              'streak_weeks': 3,
              'pr_count': 0,
              'top_exercises': const [],
            },
          );
          reports = [row, ...reports];
          return _Reply(200, _envelope(row));
        }
        return switch (key) {
          'GET /v1/streak' => _Reply(200, _envelope(_streak)),
          'GET /v1/progress' => _Reply(200, _envelope(_progress)),
          'GET /v1/achievements' => _Reply(200, _envelope(_achievements)),
          'GET /v1/journal' => _Reply(200, _envelope({'entries': const []})),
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

  MemoryService memoryService() =>
      MemoryService(api, auth: auth, clientFactory: () => http);

  List<_Wire> wires(String methodAndPath) => http.sent
      .where((w) => '${w.method} ${w.uri.path}' == methodAndPath)
      .toList();

  Future<void> pumpMemory(WidgetTester tester) async {
    await tester.pumpWidget(shell(MemoryScreen(service: memoryService())));
    await tester.pumpAndSettle();
  }

  group('MemoryScreen', () {
    testWidgets('groups by provenance with badges + consent explainer',
        (tester) async {
      await pumpMemory(tester);

      expect(find.text('From you'), findsOneWidget);
      expect(find.text('Inferred by AI'), findsOneWidget);
      expect(find.text('goal'), findsOneWidget);
      expect(find.text('prefers_morning'), findsOneWidget);
      // Badges: ai_inferred is provisional, system_derived is 'system';
      // user_stated rows carry no badge.
      expect(find.text('provisional'), findsOneWidget);
      expect(
          find.text('Coach only sees what you consent to share'),
          findsOneWidget);
      expect(find.textContaining('consent: coaching'), findsOneWidget);

      // The third group is below the fold — scroll it into view.
      await tester.scrollUntilVisible(find.text('System derived'), 300);
      await tester.pumpAndSettle();
      expect(find.text('avg_weekly_volume'), findsOneWidget);
      expect(find.text('system'), findsOneWidget);
    });

    testWidgets('add memory PUTs key + value without If-Match',
        (tester) async {
      await pumpMemory(tester);

      await tester.tap(find.text('Add memory'));
      await tester.pumpAndSettle();

      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'training_goal');
      await tester.enterText(fields.at(1), 'Hit a 140 kg squat');
      await tester.tap(find.text('Add memory').last);
      await tester.pumpAndSettle();

      final put = wires('PUT /v1/me/memory/training_goal').single;
      expect(put.headers['if-match'], isNull);
      expect(put.headers['idempotency-key'], isNotNull);
      expect(put.body['value'], 'Hit a 140 kg squat');
      expect(put.body['consent_basis'], 'personalization');

      // Refetched list shows the new user-stated row.
      expect(find.text('training_goal'), findsOneWidget);
    });

    testWidgets('key slug is validated client-side before PUT',
        (tester) async {
      await pumpMemory(tester);
      await tester.tap(find.text('Add memory'));
      await tester.pumpAndSettle();

      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'Bad Key!');
      await tester.enterText(fields.at(1), 'anything');
      await tester.tap(find.text('Add memory').last);
      await tester.pumpAndSettle();

      expect(find.textContaining('lowercase slug'), findsOneWidget);
      expect(http.sent.where((w) => w.method == 'PUT'), isEmpty);
    });

    testWidgets('edit PUTs with quoted If-Match', (tester) async {
      memories = [
        _mem(key: 'goal', value: 'Run a 10k', provenance: 'user_stated',
            version: 2),
      ];
      await pumpMemory(tester);

      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();

      // Key is locked on edit; value prefilled.
      expect(find.widgetWithText(TextField, 'Run a 10k'), findsOneWidget);
      final valueField = find.byType(TextField).at(1);
      await tester.enterText(valueField, 'Run a 10k under 48 minutes');
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();

      final put = wires('PUT /v1/me/memory/goal').single;
      expect(put.headers['if-match'], '"2"');
      expect(put.body['value'], 'Run a 10k under 48 minutes');
      expect(find.text('Run a 10k under 48 minutes'), findsOneWidget);
    });

    testWidgets('delete asks for confirmation then DELETEs the key',
        (tester) async {
      memories = [
        _mem(key: 'goal', value: 'Run a 10k', provenance: 'user_stated',
            version: 2),
      ];
      await pumpMemory(tester);

      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Delete memory?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(wires('DELETE /v1/me/memory/goal'), isEmpty);

      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(wires('DELETE /v1/me/memory/goal'), hasLength(1));
      expect(find.textContaining('Nothing remembered yet'), findsOneWidget);
    });

    testWidgets('error state retries', (tester) async {
      failMemory = true;
      await pumpMemory(tester);
      expect(find.text('memory unavailable'), findsOneWidget);

      failMemory = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('goal'), findsOneWidget);
    });

    testWidgets('renders an honest not-connected state', (tester) async {
      await tester.pumpWidget(shell(const MemoryScreen(service: null)));
      await tester.pumpAndSettle();
      expect(find.text('Coach memory not connected'), findsOneWidget);
    });
  });

  group('ReportsScreen', () {
    Future<void> pumpReports(WidgetTester tester) async {
      await tester
          .pumpWidget(shell(ReportsScreen(service: ReportsService(api))));
      await tester.pumpAndSettle();
    }

    testWidgets('renders metric chips, top exercises and honest narrative '
        'state', (tester) async {
      await pumpReports(tester);

      expect(wires('GET /v1/reports/weekly'), hasLength(1));
      expect(find.text('Week of March 2, 2026'), findsOneWidget);
      expect(find.text('3 workouts'), findsOneWidget);
      expect(find.text('12 sets'), findsOneWidget);
      expect(find.text('48 reps'), findsOneWidget);
      expect(find.text('4500 kg volume'), findsOneWidget);
      expect(find.text('2-week streak'), findsOneWidget);
      expect(find.text('1 PR'), findsOneWidget);
      expect(find.text('Bench Press'), findsOneWidget);
      expect(find.textContaining('12 sets • 60 reps • 5400 kg'),
          findsOneWidget);
      // narrative is null — metrics-only is shown honestly.
      expect(find.text('Narrative summary not available yet'), findsOneWidget);
      expect(find.text('deterministic'), findsOneWidget);
    });

    testWidgets('generate button POSTs then refetches the list',
        (tester) async {
      await pumpReports(tester);

      await tester.tap(find.text('Generate last week'));
      await tester.pumpAndSettle();

      expect(wires('POST /v1/reports/weekly/generate'), hasLength(1));
      // Initial load + refetch after generate.
      expect(wires('GET /v1/reports/weekly'), hasLength(2));
      expect(find.text('Week of March 9, 2026'), findsOneWidget);
      expect(find.text('Week of March 2, 2026'), findsOneWidget);
    });

    testWidgets('empty state explains there are no reports', (tester) async {
      reports = [];
      await pumpReports(tester);
      expect(find.textContaining('No weekly reports yet'), findsOneWidget);
      // Generate stays reachable from the empty state.
      expect(find.text('Generate last week'), findsOneWidget);
    });

    testWidgets('renders an honest not-connected state', (tester) async {
      await tester.pumpWidget(shell(const ReportsScreen(service: null)));
      await tester.pumpAndSettle();
      expect(find.text('Reports not connected'), findsOneWidget);
    });
  });

  group('wiring', () {
    testWidgets('Progress Journal + Coach memory + Weekly report cards push '
        'their screens', (tester) async {
      await tester.pumpWidget(shell(Scaffold(
        body: ProgressScreen(
          service: ProgressService(api),
          journal: JournalService(api, auth: auth, clientFactory: () => http),
          memory: memoryService(),
          reports: ReportsService(api),
        ),
      )));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Journal'));
      await tester.pumpAndSettle();
      expect(find.byType(JournalScreen), findsOneWidget);
      expect(wires('GET /v1/journal'), hasLength(1));

      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Coach memory'));
      await tester.pumpAndSettle();
      expect(find.byType(MemoryScreen), findsOneWidget);
      expect(wires('GET /v1/me/memory'), hasLength(1));

      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Weekly report'));
      await tester.pumpAndSettle();
      expect(find.byType(ReportsScreen), findsOneWidget);
      expect(wires('GET /v1/reports/weekly'), hasLength(1));
    });
  });
}
