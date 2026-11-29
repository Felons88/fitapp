import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:repsense_mobile/core/api/repsense_api.dart';
import 'package:repsense_mobile/core/auth/auth.dart';
import 'package:repsense_mobile/design/theme.dart';
import 'package:repsense_mobile/features/photos/compare_screen.dart';
import 'package:repsense_mobile/features/photos/photos_screen.dart';
import 'package:repsense_mobile/features/photos/photos_service.dart';
import 'package:repsense_mobile/features/progress/progress_screen.dart';
import 'package:repsense_mobile/features/progress/progress_service.dart';

// Same seam as social_screens_test.dart: real RepSenseApi + real signed-in
// AuthClient over an in-memory HttpClient, so tests exercise the real
// getJson/postJson envelope + ApiError path — and the PhotosService DELETE —
// with assertions on wire payloads and headers (quoted If-Match).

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

const _photoA = 'aaaaaaaa-1111-2222-3333-444444444444';
const _photoB = 'bbbbbbbb-1111-2222-3333-444444444444';

Map<String, dynamic> _photo({
  required String id,
  required String takenOn,
  String status = 'pending_upload',
  String? caption,
  int? width,
  int? height,
  int version = 1,
}) =>
    {
      'id': id,
      'owner_id': 'u-1',
      'taken_on': takenOn,
      'storage_key': null,
      'url': null,
      'status': status,
      'visibility': 'private',
      'width': width,
      'height': height,
      'caption': caption,
      'is_sandbox': true,
      'version': version,
    };

List<Map<String, dynamic>> _photos() => [
      _photo(
        id: _photoB,
        takenOn: '2026-03-01',
        caption: 'March',
        width: 1080,
        height: 1920,
        version: 2,
      ),
      _photo(
        id: _photoA,
        takenOn: '2026-01-15',
        status: 'uploaded',
        caption: 'January',
        version: 1,
      ),
    ];

List<Map<String, dynamic>> _measurements() => [
      {'id': 'm-4', 'owner_id': 'u-1', 'measured_on': '2026-03-02', 'kind': 'waist', 'value': 88.0, 'unit': 'cm', 'notes': null, 'version': 1},
      {'id': 'm-3', 'owner_id': 'u-1', 'measured_on': '2026-02-28', 'kind': 'weight', 'value': 82.5, 'unit': 'kg', 'notes': null, 'version': 1},
      {'id': 'm-2', 'owner_id': 'u-1', 'measured_on': '2026-01-16', 'kind': 'waist', 'value': 90.0, 'unit': 'cm', 'notes': null, 'version': 1},
      {'id': 'm-1', 'owner_id': 'u-1', 'measured_on': '2026-01-14', 'kind': 'weight', 'value': 80.0, 'unit': 'kg', 'notes': null, 'version': 1},
    ];

final _streak = {'weeks': const [], 'streakWeeks': 0};
final _progress = {'weekly_volume': const [], 'records': const []};
final _achievements = {'earned': const [], 'available': const []};

void main() {
  late _FakeHttpClient http;
  late AuthClient auth;
  late RepSenseApi api;

  // Mutable fake state.
  var photos = <Map<String, dynamic>>[];
  var failList = false;

  setUp(() async {
    photos = _photos();
    failList = false;
    http = _FakeHttpClient((wire) {
      if (wire.uri.path == '/auth/v1/token') return _Reply(200, _tokenBody());
      if (wire.uri.host == 'fake.api.test') {
        final key = '${wire.method} ${wire.uri.path}';
        if (key == 'GET /v1/photos') {
          return failList
              ? const _Reply(
                  500, {'code': 'internal', 'message': 'photos unavailable'})
              : _Reply(200, _envelope(photos));
        }
        if (key == 'POST /v1/photos/upload-intent') {
          final id = wire.body['id'] as String;
          photos = [
            _photo(
              id: id,
              takenOn: wire.body['taken_on'] as String,
              caption: wire.body['caption'] as String?,
              version: 1,
            ),
            ...photos,
          ];
          return _Reply(201, _envelope({
            'photo_id': id,
            'upload_url': null,
            'status': 'sandbox',
            'provider': 'sandbox',
          }));
        }
        if (key == 'GET /v1/photos/compare') {
          final a = wire.uri.queryParameters['a'];
          final b = wire.uri.queryParameters['b'];
          final pa = photos.where((p) => p['id'] == a).firstOrNull;
          final pb = photos.where((p) => p['id'] == b).firstOrNull;
          if (pa == null || pb == null) {
            return const _Reply(
                404, {'code': 'not_found', 'message': 'Resource not found'});
          }
          return _Reply(200, _envelope({'a': pa, 'b': pb}));
        }
        if (key.startsWith('DELETE /v1/photos/')) {
          final id = key.substring('DELETE /v1/photos/'.length);
          photos = photos.where((p) => p['id'] != id).toList();
          return _Reply(200, _envelope({'id': id, 'deleted': true}));
        }
        return switch (key) {
          'GET /v1/measurements' => _Reply(200, _envelope(_measurements())),
          'GET /v1/streak' => _Reply(200, _envelope(_streak)),
          'GET /v1/progress' => _Reply(200, _envelope(_progress)),
          'GET /v1/achievements' => _Reply(200, _envelope(_achievements)),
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

  PhotosService photosService() =>
      PhotosService(api, auth: auth, clientFactory: () => http);

  List<_Wire> wires(String methodAndPath) => http.sent
      .where((w) => '${w.method} ${w.uri.path}' == methodAndPath)
      .toList();

  group('PhotosScreen', () {
    testWidgets('grid renders photo metadata from the service list',
        (tester) async {
      await tester
          .pumpWidget(shell(PhotosScreen(service: photosService())));
      await tester.pumpAndSettle();

      expect(wires('GET /v1/photos'), hasLength(1));
      expect(find.text('2026-03-01'), findsOneWidget);
      expect(find.text('2026-01-15'), findsOneWidget);
      expect(find.text('March'), findsOneWidget);
      expect(find.textContaining('1080×1920'), findsOneWidget);
      // Sandbox rows -> the honest banner, never a fake thumbnail.
      expect(find.textContaining('storage provider not connected'),
          findsOneWidget);
      expect(find.text('No image stored'), findsNWidgets(2));
    });

    testWidgets('empty state renders when the list is empty', (tester) async {
      photos = [];
      await tester
          .pumpWidget(shell(PhotosScreen(service: photosService())));
      await tester.pumpAndSettle();

      expect(find.text('No progress photos yet'), findsOneWidget);
      expect(find.text('Add photo'), findsOneWidget);
    });

    testWidgets('error state shows the problem message and retries',
        (tester) async {
      failList = true;
      await tester
          .pumpWidget(shell(PhotosScreen(service: photosService())));
      await tester.pumpAndSettle();

      expect(find.text('photos unavailable'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);

      failList = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('2026-03-01'), findsOneWidget);
    });

    testWidgets(
        'add photo posts upload-intent and shows the sandbox banner',
        (tester) async {
      photos = [];
      await tester
          .pumpWidget(shell(PhotosScreen(service: photosService())));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Add photo'));
      await tester.pumpAndSettle();
      expect(find.text('Save photo record'), findsOneWidget);

      await tester.enterText(
          find.widgetWithText(TextField, 'Caption (optional)'), 'Leg day');
      await tester.tap(find.text('Save photo record'));
      await tester.pumpAndSettle();

      final post = wires('POST /v1/photos/upload-intent').single;
      expect(post.body['taken_on'], matches(r'^\d{4}-\d{2}-\d{2}$'));
      expect(post.body['caption'], 'Leg day');
      expect(post.body['id'], isA<String>());
      expect(post.headers['idempotency-key'], isNotNull);

      // Honest sandbox surface — nothing pretends an upload happened.
      expect(find.textContaining('storage provider not connected'),
          findsOneWidget);
      // The new pending row shows after the refetch.
      expect(find.textContaining('Pending upload'), findsWidgets);
    });

    testWidgets('delete confirms, sends DELETE with quoted If-Match',
        (tester) async {
      await tester
          .pumpWidget(shell(PhotosScreen(service: photosService())));
      await tester.pumpAndSettle();

      // Delete the first card (photo B, version 2).
      await tester.tap(find.byIcon(Icons.delete_outline).first);
      await tester.pumpAndSettle();
      expect(find.text('Delete photo?'), findsOneWidget);

      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();

      final del = wires('DELETE /v1/photos/$_photoB').single;
      expect(del.headers['if-match'], '"2"');
      expect(del.headers['idempotency-key'], isNotNull);
      // Server truth refetched: only photo A remains.
      expect(find.text('2026-01-15'), findsOneWidget);
      expect(find.text('March'), findsNothing);
    });

    testWidgets('cancel in the delete dialog sends no request',
        (tester) async {
      await tester
          .pumpWidget(shell(PhotosScreen(service: photosService())));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.delete_outline).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(wires('DELETE /v1/photos/$_photoB'), isEmpty);
      expect(find.text('March'), findsOneWidget);
    });
  });

  group('PhotoCompareScreen', () {
    Future<void> pumpCompare(WidgetTester tester) async {
      await tester.pumpWidget(
          shell(PhotoCompareScreen(service: photosService())));
      await tester.pumpAndSettle();
    }

    Future<void> pick(WidgetTester tester, String field, String item) async {
      await tester.tap(find.widgetWithText(DropdownButtonFormField<String>, field));
      await tester.pumpAndSettle();
      await tester.tap(find.text(item).last);
      await tester.pumpAndSettle();
    }

    testWidgets('fetches the pair and shows placeholders + measured deltas',
        (tester) async {
      await pumpCompare(tester);
      expect(wires('GET /v1/photos'), hasLength(1));

      await pick(tester, 'First photo (before)', '2026-01-15 — January');
      await pick(tester, 'Second photo (after)', '2026-03-01 — March');
      await tester.tap(find.text('Compare'));
      await tester.pumpAndSettle();

      final cmp = wires('GET /v1/photos/compare').single;
      expect(cmp.uri.queryParameters['a'], _photoA);
      expect(cmp.uri.queryParameters['b'], _photoB);
      expect(wires('GET /v1/measurements'), hasLength(1));

      // Side-by-side labeled placeholders — no fake image bytes.
      expect(find.text('Image unavailable — sandbox storage'), findsNWidgets(2));
      expect(find.text('Before'), findsOneWidget);
      expect(find.text('After'), findsOneWidget);

      // Measured deltas: weight 80.0 -> 82.5 kg, waist 90.0 -> 88.0 cm.
      expect(find.text('Measured changes'), findsOneWidget);
      expect(find.text('+2.5 kg'), findsOneWidget);
      expect(find.text('-2 cm'), findsOneWidget);
      expect(find.textContaining('80 →'), findsOneWidget);
      // Comparability warning + no body-composition-from-photos claim.
      expect(find.textContaining('does not estimate body composition'),
          findsOneWidget);
    });

    testWidgets('the "before" pick is excluded from the "after" options',
        (tester) async {
      await pumpCompare(tester);
      await pick(tester, 'First photo (before)', '2026-01-15 — January');

      // Opening the "after" dropdown must not offer the same photo — a photo
      // can never be compared against itself.
      await tester.tap(find.widgetWithText(
          DropdownButtonFormField<String>, 'Second photo (after)'));
      await tester.pumpAndSettle();
      expect(find.text('2026-01-15 — January'), findsOneWidget); // field only
      expect(find.text('2026-03-01 — March'), findsOneWidget); // menu item
      // Dismiss without selecting; no compare request went out.
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(wires('GET /v1/photos/compare'), isEmpty);
    });

    testWidgets('needs two photos', (tester) async {
      photos = photos.sublist(0, 1);
      await pumpCompare(tester);
      expect(find.text('Add at least two photos to compare'), findsOneWidget);
    });
  });

  group('wiring', () {
    testWidgets('Progress "Progress photos" card pushes PhotosScreen',
        (tester) async {
      await tester.pumpWidget(shell(Scaffold(
        body: ProgressScreen(
          service: ProgressService(api),
          photos: photosService(),
        ),
      )));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Progress photos'));
      await tester.pumpAndSettle();
      expect(find.byType(PhotosScreen), findsOneWidget);
      expect(wires('GET /v1/photos'), hasLength(1));
    });
  });
}
