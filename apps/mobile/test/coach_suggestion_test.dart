// F17 coach suggestion card: advisory render verbatim + pain flag wire.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:repsense_mobile/core/api/repsense_api.dart';
import 'package:repsense_mobile/core/auth/auth.dart';
import 'package:repsense_mobile/design/theme.dart';
import 'package:repsense_mobile/features/train/presentation/coach_suggestion_card.dart';
import 'package:repsense_mobile/features/train/progression_service.dart';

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

const _exId = 'eeeeeeee-1111-2222-3333-444444444441';

void main() {
  late _FakeHttpClient http;
  late RepSenseApi api;

  var status = 200;
  Map<String, dynamic> rec = {};

  setUp(() async {
    status = 200;
    rec = {
      'action': 'increase',
      'weightKg': 62.5,
      'reason': 'You reached 12 reps on every top-weight set in two sessions.',
      'confidence': 'high',
      'disclaimer': 'Advisory only. No change is applied without your confirmation.',
    };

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
      if (wire.uri.host == 'fake.api.test' &&
          '${wire.method} ${wire.uri.path}' == 'POST /v1/progression/suggest') {
        return status == 200
            ? _Reply(200, {'data': rec, 'version': 0, 'request_id': 'req-test'})
            : _Reply(status, {'code': 'x', 'message': 'down'});
      }
      return const _Reply(404, {'code': 'not_found', 'message': 'nope'});
    });
    final auth = AuthClient(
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

  Future<void> pump(WidgetTester tester, {bool connected = true}) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: Scaffold(
        body: CoachSuggestionCard(
          service: connected ? ProgressionService(api) : null,
          exerciseId: _exId,
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('suggestion renders action, weight, reason, disclaimer',
      (tester) async {
    await pump(tester);
    await tester.tap(find.text('Get suggestion'));
    await tester.pumpAndSettle();
    expect(find.text('increase'), findsOneWidget);
    expect(find.text('62.5 kg'), findsOneWidget);
    expect(find.textContaining('reached 12 reps'), findsOneWidget);
    expect(find.textContaining('Advisory only'), findsOneWidget);
    expect(find.text('high confidence'), findsOneWidget);
  });

  testWidgets('pain checkbox sends pain_reported', (tester) async {
    await pump(tester);
    await tester.tap(find.byType(Checkbox));
    await tester.tap(find.text('Get suggestion'));
    await tester.pumpAndSettle();
    final wire = http.sent.firstWhere(
        (w) => '${w.method} ${w.uri.path}' == 'POST /v1/progression/suggest');
    expect(wire.body['pain_reported'], true);
    expect(wire.body['exercise_id'], _exId);
  });

  testWidgets('null service renders nothing', (tester) async {
    await pump(tester, connected: false);
    expect(find.text('Coach suggestion'), findsNothing);
    expect(http.sent.where((w) => w.uri.path.contains('progression')),
        isEmpty);
  });

  testWidgets('api error shows retry copy', (tester) async {
    status = 500;
    await pump(tester);
    await tester.tap(find.text('Get suggestion'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not get a suggestion'), findsOneWidget);
  });
}
