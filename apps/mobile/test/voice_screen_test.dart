// F02 voice coach screen: session minting renders the honest sandbox state
// (available=false, client_token=null) — never a fake connected session.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:repsense_mobile/core/api/repsense_api.dart';
import 'package:repsense_mobile/core/auth/auth.dart';
import 'package:repsense_mobile/design/theme.dart';
import 'package:repsense_mobile/features/voice/voice_screen.dart';
import 'package:repsense_mobile/features/voice/voice_service.dart';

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

void main() {
  late _FakeHttpClient http;
  late AuthClient auth;
  late RepSenseApi api;

  var sessionStatus = 200;
  Map<String, dynamic> sessionBody = {};

  setUp(() async {
    sessionStatus = 200;
    sessionBody = {
      'session_id': 'snd-1',
      'client_token': null,
      'expires_at': null,
      'model': null,
      'sandbox': true,
      'provider': 'sandbox',
      'available': false,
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
          '${wire.method} ${wire.uri.path}' == 'POST /v1/voice/session') {
        return _Reply(sessionStatus, sessionStatus == 200 ? _envelope(sessionBody) : sessionBody);
      }
      if (wire.uri.host == 'fake.api.test' &&
          '${wire.method} ${wire.uri.path}' == 'POST /v1/voice/validate-tool') {
        return _Reply(200, _envelope({'valid': true, 'requires_confirmation': true}));
      }
      return const _Reply(404, {'code': 'not_found', 'message': 'nope'});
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

  Future<void> pumpVoice(WidgetTester tester, {bool connected = true}) async {
    await tester.pumpWidget(
        shell(VoiceCoachScreen(service: connected ? VoiceService(api) : null)));
    await tester.pumpAndSettle();
  }

  testWidgets('not-connected state when no service', (tester) async {
    await pumpVoice(tester, connected: false);
    expect(find.text('Not connected'), findsOneWidget);
  });

  testWidgets('sandbox session renders honest unavailable card, no fake mic',
      (tester) async {
    await pumpVoice(tester);
    await tester.tap(find.text('Start session'));
    await tester.pumpAndSettle();
    expect(find.text('Voice provider unavailable'), findsOneWidget);
    expect(find.text('sandbox provider'), findsOneWidget);
    expect(find.text('Push to talk'), findsNothing);
    final wire = http.sent
        .firstWhere((w) => '${w.method} ${w.uri.path}' == 'POST /v1/voice/session');
    expect(wire.headers['idempotency-key'], isNotNull);
  });

  testWidgets('403 shows entitlement copy', (tester) async {
    sessionStatus = 403;
    sessionBody = {'code': 'entitlement_required', 'message': 'pro required'};
    await pumpVoice(tester);
    await tester.tap(find.text('Start session'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Pro or Elite'), findsOneWidget);
  });

  testWidgets('500 shows generic retry copy', (tester) async {
    sessionStatus = 500;
    sessionBody = {'code': 'internal', 'message': 'down'};
    await pumpVoice(tester);
    await tester.tap(find.text('Start session'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not start'), findsOneWidget);
  });

  testWidgets('live session shows push to talk', (tester) async {
    sessionBody = {
      'session_id': 'live-1',
      'client_token': 'tok-xyz',
      'expires_at': '2026-03-02T11:00:00.000Z',
      'model': 'gpt-realtime',
      'sandbox': false,
      'provider': 'openai',
      'available': true,
    };
    await pumpVoice(tester);
    await tester.tap(find.text('Start session'));
    await tester.pumpAndSettle();
    expect(find.text('Session live'), findsOneWidget);
    expect(find.text('Push to talk'), findsOneWidget);
  });


  testWidgets('F09 tool-call preview posts log_set and renders the verdict',
      (tester) async {
    await pumpVoice(tester);
    await tester.tap(find.text('Start session'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byType(TextField).first);
    await tester.enterText(find.byType(TextField).first,
        'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa');
    await tester.enterText(find.byType(TextField).last, '5');
    await tester.tap(find.text('Validate call'));
    await tester.pumpAndSettle();
    final wire = http.sent.firstWhere(
        (w) => '${w.method} ${w.uri.path}' == 'POST /v1/voice/validate-tool');
    final body = wire.body as Map<String, dynamic>;
    expect(body['tool'], 'log_set');
    expect(body['args']['reps'], 5);
    expect(find.textContaining('confirmation required'), findsOneWidget);
  });
}
