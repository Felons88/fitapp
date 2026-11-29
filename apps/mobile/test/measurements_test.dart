import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:repsense_mobile/core/api/repsense_api.dart';
import 'package:repsense_mobile/core/auth/auth.dart';
import 'package:repsense_mobile/design/theme.dart';
import 'package:repsense_mobile/features/measurements/measurements_screen.dart';
import 'package:repsense_mobile/features/measurements/measurements_service.dart';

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

const weightId = 'cccccccc-cccc-cccc-cccc-cccccccccccc';
const waistId = 'dddddddd-dddd-dddd-dddd-dddddddddddd';

void main() {
  late _FakeHttpClient http;
  late AuthClient auth;
  late RepSenseApi api;

  late List<Map<String, dynamic>> measurements;

  setUp(() async {
    measurements = [
      {
        'id': weightId,
        'owner_id': 'u-1',
        'measured_on': '2026-03-08',
        'kind': 'weight',
        'value': 82.5,
        'unit': 'kg',
        'notes': 'morning',
        'version': 1,
      },
      {
        'id': waistId,
        'owner_id': 'u-1',
        'measured_on': '2026-03-01',
        'kind': 'waist',
        'value': 91,
        'unit': 'cm',
        'notes': null,
        'version': 1,
      },
    ];

    http = _FakeHttpClient((wire) {
      if (wire.uri.path == '/auth/v1/token') {
        return _Reply(200, _tokenBody());
      }
      if (wire.uri.host == 'fake.api.test') {
        final key = '${wire.method} ${wire.uri.path}';
        if (key == 'GET /v1/measurements/latest') {
          // distinct-on-kind, one row each.
          return _Reply(200, _envelope(measurements));
        }
        if (key == 'GET /v1/measurements') {
          final kind = wire.uri.queryParameters['kind'];
          return _Reply(
              200,
              _envelope(kind == null
                  ? measurements
                  : measurements
                      .where((m) => m['kind'] == kind)
                      .toList()));
        }
        if (key == 'POST /v1/measurements') {
          final b = wire.body;
          final row = {
            'id': b['id'],
            'owner_id': 'u-1',
            'measured_on': b['measured_on'],
            'kind': b['kind'],
            'value': b['value'],
            'unit': 'kg',
            'notes': b['notes'],
            'version': 1,
          };
          measurements.insert(0, row);
          return _Reply(201, _envelope(row));
        }
        if (key.startsWith('PATCH /v1/measurements/')) {
          final b = wire.body;
          final row = measurements.firstWhere(
              (m) => m['id'] == weightId,
              orElse: () => measurements.first);
          return _Reply(
              200,
              _envelope({
                ...row,
                if (b.containsKey('value')) 'value': b['value'],
                'version': 2,
              }));
        }
        if (key.startsWith('DELETE /v1/measurements/')) {
          return _Reply(
              200, _envelope({'id': weightId, 'deleted': true}));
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

  MeasurementsService service() =>
      MeasurementsService(api, auth: auth, clientFactory: () => http);

  Future<void> pumpMeasurements(WidgetTester tester) async {
    await tester.pumpWidget(
        shell(Scaffold(body: MeasurementsScreen(service: service()))));
    await tester.pumpAndSettle();
  }

  group('MeasurementsScreen (F27)', () {
    testWidgets('renders latest-per-kind chips and the history list',
        (tester) async {
      await pumpMeasurements(tester);

      expect(wires('GET /v1/measurements'), hasLength(1));
      expect(wires('GET /v1/measurements/latest'), hasLength(1));
      // Latest chips + history rows both render kind labels and values.
      expect(find.text('Weight'), findsWidgets);
      expect(find.text('Waist'), findsWidgets);
      expect(find.text('82.5 kg'), findsWidgets);
      expect(find.text('91 cm'), findsWidgets);
      expect(find.text('morning'), findsOneWidget);
      expect(find.text('2026-03-08'), findsOneWidget);
    });

    testWidgets('empty list renders the honest empty state',
        (tester) async {
      measurements = [];
      await pumpMeasurements(tester);
      expect(find.text('No measurements yet — add one below.'),
          findsOneWidget);
      expect(find.text('No measurements recorded yet.'), findsOneWidget);
    });

    testWidgets('add sends the strict POST body — server derives the unit',
        (tester) async {
      await pumpMeasurements(tester);
      await tester.tap(find.text('Add measurement'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, '83');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      final posts = wires('POST /v1/measurements');
      expect(posts, hasLength(1));
      final body = posts.single.body;
      expect(body['kind'], 'weight');
      expect(body['value'], 83);
      expect(body['measured_on'],
          matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
      expect((body['id'] as String), isNotEmpty);
      // The unit is never client-supplied — the server stores it.
      expect(body.containsKey('unit'), isFalse);
      expect(posts.single.headers['idempotency-key'], isNotNull);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('kind filter narrows history per metric', (tester) async {
      await pumpMeasurements(tester);
      final before = wires('GET /v1/measurements').length;
      await tester.ensureVisible(
          find.widgetWithText(ChoiceChip, 'Waist'));
      await tester.tap(find.widgetWithText(ChoiceChip, 'Waist'));
      await tester.pumpAndSettle();

      final gets = wires('GET /v1/measurements');
      expect(gets.length, before + 1);
      expect(gets.last.uri.queryParameters['kind'], 'waist');
      expect(find.text('91 cm'), findsWidgets);
      // The weight row is filtered out of the history ('morning' note was
      // only on that row; its 'Current' summary chip legitimately remains).
      expect(find.text('morning'), findsNothing);
    });

    testWidgets('edit sends PATCH with quoted If-Match', (tester) async {
      await pumpMeasurements(tester);
      await tester.ensureVisible(
          find.byTooltip('Edit measurement').first);
      await tester.tap(find.byTooltip('Edit measurement').first);
      await tester.pumpAndSettle();

      expect(find.text('Edit measurement'), findsOneWidget);
      final valueField = find.byType(TextField).first;
      await tester.enterText(valueField, '81.8');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      final patches = wires('PATCH /v1/measurements/$weightId');
      expect(patches, hasLength(1));
      expect(patches.single.headers['if-match'], '"1"');
      expect(patches.single.body['value'], 81.8);
      expect(patches.single.headers['idempotency-key'], isNotNull);
    });

    testWidgets('delete confirms then sends DELETE', (tester) async {
      await pumpMeasurements(tester);
      await tester.ensureVisible(
          find.byTooltip('Delete measurement').first);
      await tester.tap(find.byTooltip('Delete measurement').first);
      await tester.pumpAndSettle();
      expect(find.text('Delete measurement?'), findsOneWidget);
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(wires('DELETE /v1/measurements/$weightId'), hasLength(1));
    });

    testWidgets('hides edit/delete without an AuthClient', (tester) async {
      await tester.pumpWidget(shell(Scaffold(
          body: MeasurementsScreen(service: MeasurementsService(api)))));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Edit measurement'), findsNothing);
      expect(find.byTooltip('Delete measurement'), findsNothing);
    });

    testWidgets('renders an honest not-connected state', (tester) async {
      await tester.pumpWidget(shell(
          const Scaffold(body: MeasurementsScreen(service: null))));
      await tester.pumpAndSettle();
      expect(find.text('Measurements not connected'), findsOneWidget);
    });
  });
}
