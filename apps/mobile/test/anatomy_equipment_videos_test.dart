import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:repsense_mobile/core/api/repsense_api.dart';
import 'package:repsense_mobile/core/auth/auth.dart';
import 'package:repsense_mobile/design/theme.dart';
import 'package:repsense_mobile/features/anatomy/anatomy_screen.dart';
import 'package:repsense_mobile/features/anatomy/anatomy_service.dart';
import 'package:repsense_mobile/features/equipment/equipment_screen.dart';
import 'package:repsense_mobile/features/equipment/equipment_service.dart';
import 'package:repsense_mobile/features/library/catalog_service.dart';
import 'package:repsense_mobile/features/progress/progress_screen.dart';
import 'package:repsense_mobile/features/progress/progress_service.dart';
import 'package:repsense_mobile/features/videos/videos_screen.dart';
import 'package:repsense_mobile/features/videos/videos_service.dart';

// Same seam as journal_screens_test.dart: real RepSenseApi + real signed-in
// AuthClient over an in-memory HttpClient, so tests exercise the real
// getJson/postJson envelope + ApiError path with assertions on wire payloads
// and the quoted If-Match header (equipment confirm, video cancel).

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

const _eq1 = '11111111-1111-4111-8111-111111111111';
const _eq2 = '22222222-2222-4222-8222-222222222222';
const _ex1 = '33333333-3333-4333-8333-333333333333';
const _ex2 = '44444444-4444-4444-8444-444444444444';

Map<String, dynamic> _scan(Map<String, dynamic> body,
        {String status = 'unconfirmed',
        String? confirmedId,
        int version = 1}) =>
    {
      'id': body['id'] as String,
      'image_ref': body['image_ref'] as String,
      'candidates': const <Map<String, dynamic>>[],
      'classifier_source': 'sandbox',
      'confirmed_equipment_id': confirmedId,
      'status': status,
      'created_at': '2026-03-02T10:00:00.000Z',
      'version': version,
    };

Map<String, dynamic> _reviewRow(Map<String, dynamic> body,
        {String status = 'queued', int version = 1}) =>
    {
      'id': body['id'] as String,
      'exercise_id': body['exercise_id'],
      'storage_key': null,
      'duration_seconds': body['duration_seconds'],
      'status': status,
      'observations': const <Map<String, dynamic>>[],
      'analysis_source': null,
      'created_at': '2026-03-02T10:00:00.000Z',
      'version': version,
    };

void main() {
  late _FakeHttpClient http;
  late AuthClient auth;
  late RepSenseApi api;

  var scans = <Map<String, dynamic>>[];
  var reviews = <Map<String, dynamic>>[];

  const musclesPayload = {
    'muscles': [
      {'muscle': 'quads', 'role': 'primary', 'exercises': 2},
      {'muscle': 'quads', 'role': 'secondary', 'exercises': 1},
      {'muscle': 'chest', 'role': 'primary', 'exercises': 1},
    ],
  };

  const quadExercises = {
    'muscle': 'quads',
    'exercises': [
      {
        'id': _ex1,
        'slug': 'barbell-squat',
        'name': 'Barbell Squat',
        'pattern': 'squat',
        'difficulty': 'intermediate',
        'role': 'primary',
      },
      {
        'id': _ex2,
        'slug': 'leg-press',
        'name': 'Leg Press',
        'pattern': 'squat',
        'difficulty': 'beginner',
        'role': 'secondary',
      },
    ],
  };

  const catalog = {
    'equipment': [
      {'id': _eq1, 'slug': 'barbell', 'name': 'Barbell', 'category': 'free weights'},
      {'id': _eq2, 'slug': 'treadmill', 'name': 'Treadmill', 'category': 'cardio'},
    ],
  };

  final exercises = [
    {
      'id': _ex1,
      'slug': 'barbell-squat',
      'name': 'Barbell Squat',
      'pattern': 'squat',
      'equipment': const ['barbell'],
      'difficulty': 'intermediate',
      'instructions': '',
      'camera_tracking_status': 'unsupported',
      'muscles': const <Map<String, dynamic>>[],
    },
  ];

  setUp(() async {
    scans = [];
    reviews = [];

    http = _FakeHttpClient((wire) {
      if (wire.uri.path == '/auth/v1/token') return _Reply(200, _tokenBody());
      if (wire.uri.host == 'fake.api.test') {
        final key = '${wire.method} ${wire.uri.path}';
        if (key == 'GET /v1/muscles') {
          return _Reply(200, _envelope(musclesPayload));
        }
        if (key == 'GET /v1/muscles/quads/exercises') {
          return _Reply(200, _envelope(quadExercises));
        }
        if (key == 'GET /v1/equipment') {
          return _Reply(200, _envelope(catalog));
        }
        if (key == 'GET /v1/equipment/scans') {
          return _Reply(200, _envelope({'scans': scans}));
        }
        if (key == 'POST /v1/equipment/scan') {
          final row = _scan(wire.body);
          scans = [row, ...scans];
          return _Reply(201, _envelope({
            'scan': row,
            'classifier': {
              'adapter': 'sandbox',
              'provider': 'vision-equipment',
              'note': 'SANDBOX adapter',
            },
          }));
        }
        if (key.startsWith('POST /v1/equipment/scans/')) {
          final id = key
              .substring('POST /v1/equipment/scans/'.length)
              .replaceAll('/confirm', '');
          final i = scans.indexWhere((s) => s['id'] == id);
          if (i < 0) {
            return const _Reply(404, {'code': 'not_found', 'message': 'Scan not found'});
          }
          final cur = scans[i];
          final match = wire.headers['if-match'];
          if (match != '"${cur['version']}"') {
            return _Reply(409, {
              'code': 'conflict',
              'message': 'Scan changed',
              'current': {'current': cur['version']},
            });
          }
          scans[i] = {
            ...cur,
            'status': wire.body['confirmed'] == true ? 'confirmed' : 'rejected',
            'confirmed_equipment_id':
                wire.body['confirmed'] == true ? wire.body['equipment_id'] : null,
            'version': (cur['version'] as int) + 1,
          };
          return _Reply(200, _envelope(scans[i]));
        }
        if (key == 'GET /v1/exercises' ||
            key.startsWith('GET /v1/exercises?')) {
          return _Reply(200, _envelope(exercises));
        }
        if (key == 'GET /v1/videos/reviews') {
          return _Reply(200, _envelope({'reviews': reviews}));
        }
        if (key == 'POST /v1/videos/review') {
          final row = _reviewRow(wire.body);
          reviews = [row, ...reviews];
          return _Reply(201, _envelope({
            'review': row,
            'upload_url': null,
            'upload_status': 'sandbox',
            'note':
                'clip storage and analysis are not connected — the review stays queued',
          }));
        }
        if (key.startsWith('POST /v1/videos/review/')) {
          final id = key
              .substring('POST /v1/videos/review/'.length)
              .replaceAll('/cancel', '');
          final i = reviews.indexWhere((r) => r['id'] == id);
          if (i < 0) {
            return const _Reply(404, {'code': 'not_found', 'message': 'Review not found'});
          }
          final cur = reviews[i];
          final match = wire.headers['if-match'];
          if (match != '"${cur['version']}"') {
            return _Reply(409, {
              'code': 'conflict',
              'message': 'Review changed',
              'current': {'current': cur['version']},
            });
          }
          reviews[i] = {
            ...cur,
            'status': 'cancelled',
            'version': (cur['version'] as int) + 1,
          };
          return _Reply(200, _envelope(reviews[i]));
        }
        if (key.startsWith('GET /v1/streak')) {
          return _Reply(
              200, _envelope({'weeks': const [], 'streakWeeks': 0}));
        }
        if (key.startsWith('GET /v1/progress')) {
          return _Reply(200,
              _envelope({'weekly_volume': const [], 'records': const []}));
        }
        if (key == 'GET /v1/achievements') {
          return _Reply(
              200, _envelope({'earned': const [], 'available': const []}));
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

  List<_Wire> wires(String methodAndPath) => http.sent
      .where((w) => '${w.method} ${w.uri.path}' == methodAndPath)
      .toList();

  group('AnatomyScreen', () {
    testWidgets('muscle map lists counts; tap opens exercises sheet',
        (tester) async {
      await tester.pumpWidget(
          shell(Scaffold(body: AnatomyScreen(service: AnatomyService(api)))));
      await tester.pumpAndSettle();

      expect(wires('GET /v1/muscles'), hasLength(1));
      expect(find.text('Quads'), findsOneWidget);
      expect(find.text('Chest'), findsOneWidget);
      expect(find.text('2 primary • 1 secondary'), findsOneWidget);
      expect(find.text('1 primary'), findsOneWidget);

      await tester.tap(find.text('Quads'));
      await tester.pumpAndSettle();

      expect(wires('GET /v1/muscles/quads/exercises'), hasLength(1));
      expect(find.text('Quads exercises'), findsOneWidget);
      expect(find.text('Barbell Squat'), findsOneWidget);
      expect(find.text('Leg Press'), findsOneWidget);
      // Role + difficulty chips ride each row.
      expect(find.text('primary'), findsWidgets);
      expect(find.text('secondary'), findsOneWidget);
      expect(find.text('intermediate'), findsOneWidget);
      expect(find.text('beginner'), findsOneWidget);
    });

    testWidgets('tapping an exercise opens an honest info sheet',
        (tester) async {
      await tester.pumpWidget(
          shell(Scaffold(body: AnatomyScreen(service: AnatomyService(api)))));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Quads'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Barbell Squat'));
      await tester.pumpAndSettle();

      expect(find.text('squat'), findsWidgets);
      expect(find.text('primary on Quads'), findsOneWidget);
      // No detail route exists — the sheet says where the full row lives.
      expect(
          find.text(
              'Open the Library tab for full instructions and equipment.'),
          findsOneWidget);
    });

    testWidgets('renders an honest not-connected state', (tester) async {
      await tester.pumpWidget(
          shell(const Scaffold(body: AnatomyScreen(service: null))));
      await tester.pumpAndSettle();
      expect(find.text('Muscle map not connected'), findsOneWidget);
    });
  });

  group('EquipmentScreen', () {
    testWidgets(
        'sandbox scan shows no detections; catalog confirm sends If-Match',
        (tester) async {
      await tester.pumpWidget(shell(
          Scaffold(body: EquipmentScreen(service: EquipmentService(api)))));
      await tester.pumpAndSettle();

      expect(find.textContaining('No scans yet'), findsOneWidget);

      await tester.tap(find.text('Scan equipment'));
      await tester.pumpAndSettle();
      // Honest camera disclosure on the sheet.
      expect(find.textContaining('Camera picker not connected'),
          findsOneWidget);
      await tester.enterText(find.byType(TextField), 'rack-corner.jpg');
      await tester.tap(find.text('Run scan'));
      await tester.pumpAndSettle();

      final scanPost = wires('POST /v1/equipment/scan').single;
      expect(scanPost.body['id'],
          matches(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'));
      expect(scanPost.body['image_ref'], 'rack-corner.jpg');
      expect(scanPost.headers['idempotency-key'], isNotNull);

      // Sandbox classifier: honest banner + no fabricated detections.
      expect(find.textContaining('Classifier is sandbox'), findsOneWidget);
      expect(find.text('No detections — pick your equipment below.'),
          findsOneWidget);

      // Pick the equipment from the catalog (grouped by category).
      expect(find.text('free weights'), findsOneWidget);
      await tester.tap(find.text('Barbell'));
      await tester.pumpAndSettle();

      final scanId = scanPost.body['id'] as String;
      final confirm =
          wires('POST /v1/equipment/scans/$scanId/confirm').single;
      expect(confirm.headers['if-match'], '"1"');
      expect(confirm.body['equipment_id'], _eq1);
      expect(confirm.body['confirmed'], true);

      // The history row now carries the confirmed chip.
      expect(find.text('Confirmed: Barbell'), findsOneWidget);
      expect(find.text('Confirmed'), findsOneWidget);
    });

    testWidgets('renders an honest not-connected state', (tester) async {
      await tester.pumpWidget(
          shell(const Scaffold(body: EquipmentScreen(service: null))));
      await tester.pumpAndSettle();
      expect(find.text('Equipment not connected'), findsOneWidget);
    });
  });

  group('VideosScreen', () {
    Future<void> pumpVideos(WidgetTester tester) async {
      await tester.pumpWidget(shell(Scaffold(
          body: VideosScreen(
              service: VideoReviewService(api),
              catalog: CatalogService(api)))));
      await tester.pumpAndSettle();
    }

    testWidgets('consent is required before any wire call', (tester) async {
      await pumpVideos(tester);
      expect(find.textContaining('No reviews yet'), findsOneWidget);

      await tester.tap(find.text('Request review'));
      await tester.pumpAndSettle();

      // Checkbox off → submit refuses and nothing hits the wire.
      await tester.tap(find.widgetWithText(FilledButton, 'Request review'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Consent is required'), findsOneWidget);
      expect(wires('POST /v1/videos/review'), isEmpty);
    });

    testWidgets('consented request queues; banner admits no upload happened',
        (tester) async {
      await pumpVideos(tester);

      await tester.tap(find.text('Request review'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '45');
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Request review'));
      await tester.pumpAndSettle();

      final post = wires('POST /v1/videos/review').single;
      expect(post.body['id'],
          matches(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'));
      expect(post.body['consent_media'], true);
      expect(post.body['duration_seconds'], 45);
      expect(post.headers['idempotency-key'], isNotNull);

      // Honest queued state: upload_url was null, so the banner says no
      // upload happened — plus the queued chip on the new row.
      expect(
          find.text(
              'Clip storage not connected — review queued, no upload happened.'),
          findsOneWidget);
      expect(find.text('Queued'), findsOneWidget);
    });

    testWidgets('cancel asks for confirmation, then POSTs with If-Match',
        (tester) async {
      reviews = [
        _reviewRow(
            {'id': '55555555-5555-4555-8555-555555555555'},
            version: 1),
      ];
      await pumpVideos(tester);

      expect(find.text('Queued'), findsOneWidget);
      await tester.tap(find.text('Cancel review'));
      await tester.pumpAndSettle();
      expect(find.text('Cancel review?'), findsOneWidget);
      // "Keep it" does not send anything.
      await tester.tap(find.text('Keep it'));
      await tester.pumpAndSettle();
      expect(
          wires(
              'POST /v1/videos/review/55555555-5555-4555-8555-555555555555/cancel'),
          isEmpty);

      await tester.tap(find.text('Cancel review'));
      await tester.pumpAndSettle();
      await tester
          .tap(find.widgetWithText(FilledButton, 'Cancel review'));
      await tester.pumpAndSettle();

      final cancel = wires(
              'POST /v1/videos/review/55555555-5555-4555-8555-555555555555/cancel')
          .single;
      expect(cancel.headers['if-match'], '"1"');
      expect(cancel.headers['idempotency-key'], isNotNull);
      expect(find.text('Cancelled'), findsOneWidget);
    });

    testWidgets('renders an honest not-connected state', (tester) async {
      await tester.pumpWidget(
          shell(const Scaffold(body: VideosScreen(service: null))));
      await tester.pumpAndSettle();
      expect(find.text('Video review not connected'), findsOneWidget);
    });
  });

  group('Progress nav cards', () {
    Future<void> pumpProgress(WidgetTester tester) async {
      await tester.pumpWidget(shell(Scaffold(
          body: ProgressScreen(
        service: ProgressService(api),
        catalog: CatalogService(api),
        anatomy: AnatomyService(api),
        equipment: EquipmentService(api),
        videos: VideoReviewService(api),
      ))));
      await tester.pumpAndSettle();
    }

    testWidgets('Muscle map card pushes AnatomyScreen', (tester) async {
      await pumpProgress(tester);
      await tester.tap(find.text('Muscle map'));
      await tester.pumpAndSettle();
      expect(find.byType(AnatomyScreen), findsOneWidget);
      expect(find.text('Quads'), findsOneWidget);
    });

    testWidgets('Equipment card pushes EquipmentScreen', (tester) async {
      await pumpProgress(tester);
      await tester.tap(find.text('Equipment'));
      await tester.pumpAndSettle();
      expect(find.byType(EquipmentScreen), findsOneWidget);
      expect(wires('GET /v1/equipment/scans'), hasLength(1));
    });

    testWidgets('Video review card pushes VideosScreen', (tester) async {
      await pumpProgress(tester);
      await tester.tap(find.text('Video review'));
      await tester.pumpAndSettle();
      expect(find.byType(VideosScreen), findsOneWidget);
      expect(wires('GET /v1/videos/reviews'), hasLength(1));
    });
  });
}
