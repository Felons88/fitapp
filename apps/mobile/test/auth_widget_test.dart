import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:repsense_mobile/app/app.dart';
import 'package:repsense_mobile/core/auth/auth.dart';

// The widget-test binding swaps every real HttpClient for a 400-only mock,
// so the fake auth server is injected: AuthClient takes a `clientFactory`
// and tests hand it a [FakeHttpClient] that answers GoTrue calls in memory.

/// Recorded request as seen on the wire.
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

  @override
  bool followRedirects = true;

  @override
  int maxRedirects = 5;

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

/// Injectable stand-in for the local Supabase GoTrue server.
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
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);

  @override
  void close({bool force = false}) {}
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

void main() {
  late _FakeHttpClient http;
  late AuthClient auth;

  setUp(() {
    http = _FakeHttpClient((wire) {
      return switch (wire.uri.path) {
        '/auth/v1/token' => _Reply(200, tokenBody()),
        '/auth/v1/signup' => _Reply(200, tokenBody()),
        '/auth/v1/recover' => const _Reply(200, {}),
        '/auth/v1/authorize' => const _Reply(400, {
              'error_code': 'validation_failed',
              'msg': 'Unsupported provider: provider is not enabled'
            }),
        '/auth/v1/logout' => const _Reply(204, {}),
        _ => const _Reply(400, {'error_code': 'unexpected', 'msg': 'nope'}),
      };
    });
    auth = AuthClient(
      baseUrl: 'http://fake.auth.test/auth/v1',
      store: MemorySessionStore(),
      clientFactory: () => http,
    );
  });

  Future<void> pumpApp(WidgetTester tester) async {
    await tester.pumpWidget(RepSenseApp(auth: auth));
    await tester.pumpAndSettle();
  }

  testWidgets('unauthenticated app shows Welcome, not the shell', (tester) async {
    await pumpApp(tester);
    expect(find.text('Sign in'), findsOneWidget);
    expect(find.text('Create account'), findsOneWidget);
    expect(find.text('No plan yet'), findsNothing);
  });

  testWidgets('login form validation errors render inline', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('Welcome back'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pump();
    expect(find.text('Enter your email.'), findsOneWidget);
    expect(find.text('Enter your password.'), findsOneWidget);

    await tester.enterText(find.byType(TextField).at(0), 'not-an-email');
    await tester.enterText(find.byType(TextField).at(1), 'abc');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pump();
    expect(find.text('Enter a valid email address.'), findsOneWidget);
    expect(find.text('Password must be at least 6 characters.'), findsOneWidget);
    expect(http.sent, isEmpty, reason: 'client-side validation blocks the wire');
  });

  testWidgets('successful login navigates to the shell', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).at(0), 'dev@local.test');
    await tester.enterText(find.byType(TextField).at(1), 'hunter22');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();

    expect(find.text('Choose your workout'), findsOneWidget);
    for (final l in ['Home', 'Train', 'Explore', 'Progress', 'Profile']) {
      expect(find.text(l), findsWidgets);
    }
    final login = http.sent.single;
    expect(login.uri.path, '/auth/v1/token');
    expect(login.body, {'email': 'dev@local.test', 'password': 'hunter22'});
  });

  testWidgets('register submits {email, password} to /auth/v1/signup',
      (tester) async {
    await pumpApp(tester);
    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();
    expect(find.text('Create account'), findsWidgets);

    await tester.enterText(find.byType(TextField).at(0), 'James');
    await tester.enterText(find.byType(TextField).at(1), 'new@local.test');
    await tester.enterText(find.byType(TextField).at(2), 'hunter22');
    await tester.enterText(find.byType(TextField).at(3), 'hunter22');
    await tester.tap(find.widgetWithText(FilledButton, 'Create account'));
    await tester.pumpAndSettle();

    expect(find.text('Choose your workout'), findsOneWidget);
    final signup = http.sent.single;
    expect(signup.uri.path, '/auth/v1/signup');
    expect(signup.body['email'], 'new@local.test');
    expect(signup.body['data'], {'display_name': 'James'});
  });

  testWidgets('google button surfaces the verbatim provider-disabled error',
      (tester) async {
    await pumpApp(tester);
    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(
        find.widgetWithText(OutlinedButton, 'Continue with Google'));
    await tester.tap(find.widgetWithText(OutlinedButton, 'Continue with Google'), warnIfMissed: false);
    await tester.pumpAndSettle();

    final authorize = http.sent.single;
    expect(authorize.uri.path, '/auth/v1/authorize');
    expect(authorize.uri.queryParameters['provider'], 'google');
    expect(find.textContaining('provider is not enabled'), findsOneWidget);
  });

  testWidgets('recovery screen POSTs {email} to /auth/v1/recover', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();
    expect(find.text('Reset password'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'lost@local.test');
    await tester.tap(find.widgetWithText(FilledButton, 'Send reset link'));
    await tester.pumpAndSettle();

    expect(find.text('Check your inbox'), findsOneWidget);
    final recover = http.sent.single;
    expect(recover.method, 'POST');
    expect(recover.uri.path, '/auth/v1/recover');
    expect(recover.body, {'email': 'lost@local.test'});
  });

  testWidgets('sign-out from Profile returns to the auth flow', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), 'dev@local.test');
    await tester.enterText(find.byType(TextField).at(1), 'hunter22');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('Choose your workout'), findsOneWidget);

    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    expect(find.text('dev@local.test'), findsOneWidget);
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();

    expect(find.text('Create account'), findsOneWidget); // back at Welcome
    expect(http.sent.last.uri.path, '/auth/v1/logout');
    expect(http.sent.last.headers['authorization'], 'Bearer access-1');
  });
}
