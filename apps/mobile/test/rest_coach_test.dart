// F08 rest coach: service wire shape + TrainScreen hint widget behavior.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:repsense_mobile/core/api/repsense_api.dart';
import 'package:repsense_mobile/core/auth/auth.dart';
import 'package:repsense_mobile/design/theme.dart';
import 'package:repsense_mobile/features/train/presentation/train_screen.dart';
import 'package:repsense_mobile/features/train/rest_service.dart';

class _Wire {
  _Wire(this.method, this.uri, this.bodyText);
  final String method;
  final Uri uri;
  final String bodyText;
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
}

class _FakeRequest extends Fake implements HttpClientRequest {
  _FakeRequest(this.method, this.uri, this._respond);
  @override
  final String method;
  @override
  final Uri uri;
  @override
  final HttpHeaders headers = _FakeHeaders();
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
    return _FakeRequest(method, url, (req) {
      final wire = _Wire(method, url, req._buffer.toString());
      sent.add(wire);
      return _onSend(wire);
    });
  }
  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);
  @override
  void close({bool force = false}) {}
}

void main() {
  late _FakeHttpClient http;
  late RepSenseApi api;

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
      if (wire.uri.host == 'fake.api.test' &&
          '${wire.method} ${wire.uri.path}' == 'POST /v1/rest/suggest') {
        return const _Reply(200, {
          'data': {
            'recommendedSec': 240,
            'rationale': 'base 240s for strength compound',
            'source': 'deterministic',
          },
          'version': 0,
          'request_id': 'req-test',
        });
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

  test('RestCoachService posts contract body and parses advice', () async {
    final svc = RestCoachService(api);
    final a = await svc.suggest(goal: 'strength', rpe: 9, exerciseId: 'eeeeeeee-1111-2222-3333-444444444441');
    expect(a.recommendedSec, 240);
    expect(a.source, 'deterministic');
    final wire = http.sent.firstWhere(
        (w) => '${w.method} ${w.uri.path}' == 'POST /v1/rest/suggest');
    expect(wire.body['goal'], 'strength');
    expect(wire.body['rpe'], 9);
  });

  testWidgets('TrainScreen Coach rest hint asks, shows advice, Use retargets',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: Scaffold(body: TrainScreen(restCoach: RestCoachService(api))),
    ));
    await tester.pumpAndSettle();
    final ask = find.text('Coach rest');
    await tester.ensureVisible(ask);
    await tester.pumpAndSettle();
    await tester.tap(ask);
    await tester.pumpAndSettle();
    expect(find.textContaining('Coach rest: 240s'), findsOneWidget);
    expect(find.textContaining('strength compound'), findsOneWidget);
    final use = find.text('Use');
    await tester.ensureVisible(use);
    await tester.pumpAndSettle();
    await tester.tap(use);
    await tester.pump();
    // Timer retargeted and running — the '--:--' idle placeholder is gone.
    expect(find.text('--:--'), findsNothing);
  });

  testWidgets('no service -> no Coach rest hint', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: const Scaffold(body: TrainScreen()),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Coach rest'), findsNothing);
  });
}
