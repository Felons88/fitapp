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
import 'package:repsense_mobile/features/progress/progress_screen.dart';
import 'package:repsense_mobile/features/progress/progress_service.dart';
import 'package:repsense_mobile/features/progress/streak_screen.dart';
import 'package:repsense_mobile/features/records/records_screen.dart';
import 'package:repsense_mobile/features/records/records_service.dart';

// Same seam as scan_meals_test.dart: real RepSenseApi + real signed-in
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

const squatId = 'dddddddd-dddd-dddd-dddd-dddddddddddd';
const planId = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';

void main() {
  late _FakeHttpClient http;
  late AuthClient auth;
  late RepSenseApi api;

  Map<String, dynamic> progress = {
    'weekly_volume': const <Map<String, dynamic>>[],
    'records': [
      {
        'exercise_id': squatId,
        'best_weight_kg': 140,
        'best_e1rm_kg': 163.3,
        'best_set_volume_kg': 700,
        'achieved_at': '2026-03-08T10:00:00Z',
      },
    ],
  };
  Map<String, dynamic> streak = {
    'weeks': [
      {
        'weekStart': '2026-03-09',
        'completedDays': 2,
        'target': 3,
        'met': false,
        'excused': false,
      },
      {
        'weekStart': '2026-03-02',
        'completedDays': 3,
        'target': 3,
        'met': true,
        'excused': false,
      },
      {
        'weekStart': '2026-02-23',
        'completedDays': 0,
        'target': 3,
        'met': false,
        'excused': true,
      },
    ],
    'streakWeeks': 1,
  };

  setUp(() async {
    progress = {
      'weekly_volume': const <Map<String, dynamic>>[],
      'records': [
        {
          'exercise_id': squatId,
          'best_weight_kg': 140,
          'best_e1rm_kg': 163.3,
          'best_set_volume_kg': 700,
          'achieved_at': '2026-03-08T10:00:00Z',
        },
      ],
    };
    streak = {
      'weeks': [
        {
          'weekStart': '2026-03-09',
          'completedDays': 2,
          'target': 3,
          'met': false,
          'excused': false,
        },
        {
          'weekStart': '2026-03-02',
          'completedDays': 3,
          'target': 3,
          'met': true,
          'excused': false,
        },
        {
          'weekStart': '2026-02-23',
          'completedDays': 0,
          'target': 3,
          'met': false,
          'excused': true,
        },
      ],
      'streakWeeks': 1,
    };

    http = _FakeHttpClient((wire) {
      if (wire.uri.path == '/auth/v1/token') {
        return _Reply(200, _tokenBody());
      }
      if (wire.uri.host == 'fake.api.test') {
        final key = '${wire.method} ${wire.uri.path}';
        if (key.startsWith('GET /v1/streak')) {
          return _Reply(200, _envelope(streak));
        }
        if (key.startsWith('GET /v1/progress')) {
          return _Reply(200, _envelope(progress));
        }
        if (key == 'GET /v1/achievements') {
          return _Reply(
              200, _envelope({'earned': const [], 'available': const []}));
        }
        if (key == 'GET /v1/exercises') {
          return _Reply(200, _envelope([
            {'id': squatId, 'name': 'Back squat'},
          ]));
        }
        if (key == 'GET /v1/programs') {
          return _Reply(200, _envelope(const []));
        }
        if (key == 'GET /v1/plans') {
          return _Reply(200, _envelope([
            {
              'id': planId,
              'name': 'Base Plan',
              'goal': 'general',
              'archived': false,
              'version': 1,
              'days': const <Map<String, dynamic>>[],
            },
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

  group('RecordsScreen (F22)', () {
    Future<void> pumpRecords(WidgetTester tester) async {
      await tester.pumpWidget(shell(Scaffold(
          body: RecordsScreen(
              service: RecordsService(api),
              catalog: CatalogService(api)))));
      await tester.pumpAndSettle();
    }

    testWidgets('renders the records table with catalog names',
        (tester) async {
      await pumpRecords(tester);

      expect(wires('GET /v1/progress'), hasLength(1));
      expect(wires('GET /v1/exercises'), hasLength(1));
      expect(find.text('Exercise'), findsOneWidget);
      expect(find.text('e1RM'), findsOneWidget);
      expect(find.text('Back squat'), findsOneWidget);
      expect(find.text('140 kg'), findsOneWidget);
      expect(find.text('163.3 kg'), findsOneWidget);
    });

    testWidgets('empty records renders the honest empty state',
        (tester) async {
      progress = {
        'weekly_volume': const <Map<String, dynamic>>[],
        'records': const <Map<String, dynamic>>[],
      };
      await pumpRecords(tester);
      expect(find.text('No records yet'), findsOneWidget);
      expect(find.text('Back squat'), findsNothing);
    });
  });

  group('StreakScreen (F42)', () {
    Future<void> pumpStreak(WidgetTester tester) async {
      await tester.pumpWidget(shell(Scaffold(
          body: StreakScreen(service: ProgressService(api)))));
      await tester.pumpAndSettle();
    }

    testWidgets('renders the streak header and labeled weeks grid',
        (tester) async {
      await pumpStreak(tester);

      expect(wires('GET /v1/streak'), hasLength(1));
      expect(find.text('1-week streak'), findsOneWidget);
      expect(find.text('Target: 3 training days per week'), findsOneWidget);
      expect(find.text('Week of 2026-03-09'), findsOneWidget);
      expect(find.text('Week of 2026-03-02'), findsOneWidget);
      expect(find.text('2/3'), findsOneWidget);
      expect(find.text('3/3'), findsOneWidget);
      expect(find.text('in progress'), findsOneWidget);
      expect(find.text('target met'), findsOneWidget);
      expect(find.text('excused'), findsWidgets);
      // Honest rules copy — no pressure messaging.
      expect(
          find.textContaining('does not break the streak'),
          findsOneWidget);
    });

    testWidgets('empty weeks renders the honest empty state',
        (tester) async {
      streak = {'weeks': const [], 'streakWeeks': 0};
      await pumpStreak(tester);
      expect(find.text('0-week streak'), findsOneWidget);
      expect(
          find.text(
              'Complete a workout to start tracking consistency.'),
          findsOneWidget);
    });
  });

  group('Progress nav cards', () {
    Future<void> pumpProgress(WidgetTester tester) async {
      await tester.pumpWidget(shell(Scaffold(
          body: ProgressScreen(
        service: ProgressService(api),
        catalog: CatalogService(api),
        programs: ProgramsService(api),
        plans: PlansService(api),
        records: RecordsService(api),
      ))));
      await tester.pumpAndSettle();
    }

    testWidgets('Programs card pushes ProgramsScreen', (tester) async {
      await pumpProgress(tester);
      await tester.tap(find.text('Programs'));
      await tester.pumpAndSettle();
      expect(find.byType(ProgramsScreen), findsOneWidget);
      expect(wires('GET /v1/programs'), hasLength(1));
    });

    testWidgets('Plans card pushes PlansScreen', (tester) async {
      await pumpProgress(tester);
      await tester.tap(find.text('Plans'));
      await tester.pumpAndSettle();
      expect(find.byType(PlansScreen), findsOneWidget);
      expect(wires('GET /v1/plans'), hasLength(1));
      expect(find.text('Base Plan'), findsOneWidget);
    });

    testWidgets('Records card pushes RecordsScreen', (tester) async {
      await pumpProgress(tester);
      // 'Records' is also the inline section title — tap the tappable card.
      await tester.tap(find.widgetWithText(InkWell, 'Records'));
      await tester.pumpAndSettle();
      expect(find.byType(RecordsScreen), findsOneWidget);
      expect(find.text('Back squat'), findsOneWidget);
    });

    testWidgets('Streak card pushes StreakScreen', (tester) async {
      await pumpProgress(tester);
      await tester.tap(find.text('Streak'));
      await tester.pumpAndSettle();
      expect(find.byType(StreakScreen), findsOneWidget);
      expect(find.text('1-week streak'), findsOneWidget);
    });
  });

  group('not connected', () {
    testWidgets('RecordsScreen renders an honest not-connected state',
        (tester) async {
      await tester.pumpWidget(
          shell(const Scaffold(body: RecordsScreen(service: null))));
      await tester.pumpAndSettle();
      expect(find.text('Records not connected'), findsOneWidget);
    });

    testWidgets('StreakScreen renders an honest not-connected state',
        (tester) async {
      await tester.pumpWidget(
          shell(const Scaffold(body: StreakScreen(service: null))));
      await tester.pumpAndSettle();
      expect(find.text('Streak not connected'), findsOneWidget);
    });
  });
}
