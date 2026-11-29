import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:repsense_mobile/core/api/repsense_api.dart';
import 'package:repsense_mobile/core/auth/auth.dart';
import 'package:repsense_mobile/design/theme.dart';
import 'package:repsense_mobile/features/settings/settings_screen.dart';
import 'package:repsense_mobile/features/settings/settings_service.dart';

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
  StreamSubscription<List<int>> listen(void Function(List<int> event)? onData,
          {Function? onError, void Function()? onDone, bool? cancelOnError}) =>
      _stream.listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);
}

class _FakeHttpClient extends Fake implements HttpClient {
  _FakeHttpClient(this._onSend);
  final _Reply Function(dynamic wire) _onSend;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    final headers = _FakeHeaders();
    return _FakeRequest(method, url, headers, (req) {
      return _onSend((method, url, req._buffer.toString(), headers.flatten()));
    });
  }
  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);
  @override
  void close({bool force = false}) {}
}

void main() {
  testWidgets('dump settings', (tester) async {
    final http = _FakeHttpClient((wire) {
      final (method, url, _, _) = wire as (String, Uri, String, Map<String, String>);
      if (url.path == '/auth/v1/token') {
        return const _Reply(200, {
          'access_token': 'a', 'refresh_token': 'r', 'expires_in': 3600,
          'token_type': 'bearer', 'user': {'id': 'u-1', 'email': 'e@x'},
        });
      }
      if (url.path == '/v1/notifications/preferences') {
        return _Reply(200, {'data': {
          'categories': {
            'workout_reminders': true, 'recovery_reminders': true,
            'hydration_reminders': false, 'weekly_report': true, 'prs': true,
            'achievements': true, 'challenge_updates': true,
            'friend_activity': true, 'security': true,
          },
          'quiet_hours': {'start': '22:00', 'end': '07:00'},
          'timezone': 'Europe/Berlin',
          'push_enabled': true,
          'version': 2,
        }, 'version': 0, 'request_id': 'r'});
      }
      return const _Reply(404, {'code': 'nf', 'message': 'nope'});
    });
    final auth = AuthClient(
        baseUrl: 'http://fake.auth.test/auth/v1',
        store: MemorySessionStore(),
        clientFactory: () => http);
    await auth.signIn('e@x', 'pw1234');
    final api = RepSenseApi(
        baseUrl: 'http://fake.api.test', auth: auth, clientFactory: () => http);

    final svc = NotificationPrefsService(api);
    final p = await svc.fetchPreferences();
    // ignore: avoid_print
    print('PREFS: quiet=${p.quietHours?.start}-${p.quietHours?.end} tz=${p.timezone} v=${p.version} push=${p.pushEnabled} cats=${p.categories.length}');

    await tester.pumpWidget(MaterialApp(
        theme: buildTheme(),
        home: Scaffold(body: SettingsScreen(service: NotificationPrefsService(api)))));
    await tester.pumpAndSettle();
    for (final (_, label) in kNotificationCategories) {
      await tester.scrollUntilVisible(find.text(label), 300,
          scrollable: find.byType(Scrollable).first);
    }
    // ignore: avoid_print
    print('LABELS DONE');
    final st = tester.state<ScrollableState>(find.byType(Scrollable).first);
    // ignore: avoid_print
    print('POS: ${st.position.pixels} / ${st.position.maxScrollExtent}');
    for (var i = 0; i < 4; i++) {
      await tester.flingFrom(const Offset(400, 600), const Offset(0, -300), 800);
      await tester.pump(const Duration(milliseconds: 50));
      // ignore: avoid_print
      print('FLING $i -> ${st.position.pixels} found22=${find.text('22:00').evaluate().length}');
    }
    for (final w in find.byType(Text).evaluate()) {
      // ignore: avoid_print
      print('TEXT: ${(w.widget as Text).data}');
    }
  });
}
