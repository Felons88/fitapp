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

// Same seam as calendar_analytics_test.dart: real RepSenseApi + real
// signed-in AuthClient over an in-memory HttpClient, so tests exercise the
// real getJson/postJson envelope + ApiError path — and the JournalService
// PATCH/DELETE transport — with assertions on wire payloads and the quoted
// If-Match header.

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

const _e1 = 'eeeeeeee-1111-2222-3333-444444444441';
const _e2 = 'eeeeeeee-1111-2222-3333-444444444442';

Map<String, dynamic> _entry({
  required String id,
  required String localDate,
  required String body,
  String entryKind = 'written',
  int version = 1,
}) =>
    {
      'id': id,
      'local_date': localDate,
      'body': body,
      'entry_kind': entryKind,
      'ai_summary': null,
      'ai_summary_source': null,
      'created_at': '2026-03-02T10:00:00.000Z',
      'updated_at': '2026-03-02T10:00:00.000Z',
      'version': version,
    };

void main() {
  late _FakeHttpClient http;
  late AuthClient auth;
  late RepSenseApi api;

  var entries = <Map<String, dynamic>>[];
  var failJournal = false;

  setUp(() async {
    failJournal = false;
    entries = [
      _entry(
          id: _e1,
          localDate: '2026-03-02',
          body: 'Felt strong on squats today.',
          version: 1),
    ];

    http = _FakeHttpClient((wire) {
      if (wire.uri.path == '/auth/v1/token') return _Reply(200, _tokenBody());
      if (wire.uri.host == 'fake.api.test') {
        final key = '${wire.method} ${wire.uri.path}';
        if (key == 'GET /v1/journal') {
          return failJournal
              ? const _Reply(500, {'code': 'internal', 'message': 'journal unavailable'})
              : _Reply(200, _envelope({'entries': entries}));
        }
        if (key == 'POST /v1/journal') {
          final row = _entry(
            id: wire.body['id'] as String,
            localDate: wire.body['local_date'] as String,
            body: wire.body['body'] as String,
            entryKind: wire.body['entry_kind'] as String? ?? 'written',
          );
          entries = [row, ...entries];
          return _Reply(201, _envelope(row));
        }
        if (key.startsWith('GET /v1/journal/')) {
          final id = key.substring('GET /v1/journal/'.length);
          final row = entries.where((e) => e['id'] == id).firstOrNull;
          if (row == null) {
            return const _Reply(404, {'code': 'not_found', 'message': 'Entry not found'});
          }
          return _Reply(200, _envelope(row));
        }
        if (key.startsWith('PATCH /v1/journal/')) {
          final id = key.substring('PATCH /v1/journal/'.length);
          final i = entries.indexWhere((e) => e['id'] == id);
          if (i < 0) {
            return const _Reply(404, {'code': 'not_found', 'message': 'Entry not found'});
          }
          final cur = entries[i];
          final match = wire.headers['if-match'];
          if (match != '"${cur['version']}"') {
            return _Reply(409, {
              'code': 'conflict',
              'message': 'Entry changed',
              'current': {'current': cur['version']},
            });
          }
          entries[i] = {
            ...cur,
            'body': wire.body['body'] as String,
            'version': (cur['version'] as int) + 1,
          };
          return _Reply(200, _envelope(entries[i]));
        }
        if (key.startsWith('DELETE /v1/journal/')) {
          final id = key.substring('DELETE /v1/journal/'.length);
          final i = entries.indexWhere((e) => e['id'] == id);
          if (i < 0) {
            return const _Reply(404, {'code': 'not_found', 'message': 'Entry not found'});
          }
          final match = wire.headers['if-match'];
          if (match != '"${entries[i]['version']}"') {
            return _Reply(409, {
              'code': 'conflict',
              'message': 'Entry changed',
              'current': {'current': entries[i]['version']},
            });
          }
          entries = entries.where((e) => e['id'] != id).toList();
          return _Reply(200, _envelope({'id': id, 'deleted': true}));
        }
        return const _Reply(404, {'code': 'not_found', 'message': 'nope'});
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

  JournalService journalService() =>
      JournalService(api, auth: auth, clientFactory: () => http);

  List<_Wire> wires(String methodAndPath) => http.sent
      .where((w) => '${w.method} ${w.uri.path}' == methodAndPath)
      .toList();

  Future<void> pumpJournal(WidgetTester tester) async {
    await tester.pumpWidget(shell(JournalScreen(service: journalService())));
    await tester.pumpAndSettle();
  }

  group('JournalScreen', () {
    testWidgets('list renders date, kind chip and honest AI-summary state',
        (tester) async {
      entries = [
        ...entries,
        _entry(
            id: _e2,
            localDate: '2026-02-25',
            body: 'Dictated after a long run.',
            entryKind: 'dictated',
            version: 3),
      ];
      await pumpJournal(tester);

      final gets = wires('GET /v1/journal');
      expect(gets, hasLength(1));
      expect(gets.single.uri.queryParameters['limit'], '50');

      expect(find.text('March 2, 2026'), findsOneWidget);
      expect(find.text('February 25, 2026'), findsOneWidget);
      expect(find.text('written'), findsOneWidget);
      expect(find.text('dictated'), findsOneWidget);
      expect(find.textContaining('Felt strong on squats'), findsOneWidget);
      // ai_summary is always null — never a fabricated reflection.
      expect(find.text('AI summary unavailable'), findsNWidgets(2));
    });

    testWidgets('composer POSTs uuid + local_date + body + entry_kind',
        (tester) async {
      await pumpJournal(tester);

      await tester.tap(find.text('New entry'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Dictated'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Notes from my run');
      await tester.tap(find.text('Save entry'));
      await tester.pumpAndSettle();

      final post = wires('POST /v1/journal').single;
      expect(post.body['id'],
          matches(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'));
      expect(post.body['entry_kind'], 'dictated');
      expect(post.body['body'], 'Notes from my run');
      expect(post.body['local_date'],
          matches(r'^\d{4}-\d{2}-\d{2}$'));
      expect(post.headers['idempotency-key'], isNotNull);

      // Server truth refetched: the new entry is in the list.
      expect(find.text('dictated'), findsOneWidget);
      expect(find.textContaining('Notes from my run'), findsOneWidget);
    });

    testWidgets('edit PATCHes body with quoted If-Match', (tester) async {
      await pumpJournal(tester);
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();

      // Existing body prefilled; only the text is editable (date + kind are
      // immutable server-side).
      expect(find.widgetWithText(TextField, 'Felt strong on squats today.'),
          findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Updated reflection');
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();

      final patch = wires('PATCH /v1/journal/$_e1').single;
      expect(patch.headers['if-match'], '"1"');
      expect(patch.headers['idempotency-key'], isNotNull);
      expect(patch.body['body'], 'Updated reflection');

      expect(find.textContaining('Updated reflection'), findsOneWidget);
    });

    testWidgets('409 on edit shows conflict banner; reload-latest refetches',
        (tester) async {
      await pumpJournal(tester);

      // The entry changes elsewhere after the list was read.
      entries[0] = {
        ...entries[0],
        'body': 'Edited on another device.',
        'version': 2,
      };

      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'My stale edit');
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();

      // 409 — the stale write is refused and the conflict banner offers a
      // reload-latest path instead of clobbering.
      final patch = wires('PATCH /v1/journal/$_e1').single;
      expect(patch.headers['if-match'], '"1"');
      expect(find.text('Changed elsewhere'), findsOneWidget);
      expect(find.text('Reload latest'), findsOneWidget);

      await tester.tap(find.text('Reload latest'));
      await tester.pumpAndSettle();

      // Reload refetched the entry and adopted the server body + version.
      expect(wires('GET /v1/journal/$_e1'), hasLength(1));
      expect(
          find.widgetWithText(TextField, 'Edited on another device.'),
          findsOneWidget);
      expect(find.text('Changed elsewhere'), findsNothing);

      // Saving now sends the fresh version and succeeds.
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      final retry = wires('PATCH /v1/journal/$_e1');
      expect(retry, hasLength(2));
      expect(retry.last.headers['if-match'], '"2"');
      expect(find.textContaining('Edited on another device'), findsOneWidget);
    });

    testWidgets('delete asks for confirmation, then DELETEs with If-Match',
        (tester) async {
      await pumpJournal(tester);

      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Delete journal entry?'), findsOneWidget);
      // Cancel does not send anything.
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(wires('DELETE /v1/journal/$_e1'), isEmpty);

      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      final del = wires('DELETE /v1/journal/$_e1').single;
      expect(del.headers['if-match'], '"1"');
      expect(del.headers['idempotency-key'], isNotNull);
      expect(find.textContaining('No entries yet'), findsOneWidget);
    });

    testWidgets('error state retries', (tester) async {
      failJournal = true;
      await pumpJournal(tester);
      expect(find.text('journal unavailable'), findsOneWidget);

      failJournal = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('March 2, 2026'), findsOneWidget);
    });

    testWidgets('renders an honest not-connected state', (tester) async {
      await tester.pumpWidget(shell(const JournalScreen(service: null)));
      await tester.pumpAndSettle();
      expect(find.text('Journal not connected'), findsOneWidget);
    });
  });
}
