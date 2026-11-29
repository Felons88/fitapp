import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:repsense_mobile/core/api/repsense_api.dart';
import 'package:repsense_mobile/core/auth/auth.dart';
import 'package:repsense_mobile/design/theme.dart';
import 'package:repsense_mobile/features/meals/meals_screen.dart';
import 'package:repsense_mobile/features/meals/meals_service.dart';
import 'package:repsense_mobile/features/nutrition/nutrition_service.dart';
import 'package:repsense_mobile/features/progress/progress_screen.dart';
import 'package:repsense_mobile/features/progress/progress_service.dart';
import 'package:repsense_mobile/features/scan/scan_screen.dart';
import 'package:repsense_mobile/features/scan/scan_service.dart';

// Same seam as anatomy_equipment_videos_test.dart: real RepSenseApi + real
// signed-in AuthClient over an in-memory HttpClient, so tests exercise the
// real getJson/postJson envelope + ApiError path with assertions on wire
// payloads.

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

void main() {
  late _FakeHttpClient http;
  late AuthClient auth;
  late RepSenseApi api;

  // Test-controlled payload pieces.
  Map<String, dynamic>? barcodeItem;
  var barcode404 = false;
  Map<String, dynamic> nutritionDay = {
    'entries': const <Map<String, dynamic>>[],
    'totals': {'kcal': 0, 'protein_g': 0},
    'target': null,
    'estimate': false,
  };
  Map<String, dynamic>? mealPlanData;
  var mealPlanConflict = false;

  const nutella = {
    'barcode': '3017620422003',
    'name': 'Nutella',
    'brand': 'Ferrero',
    'servingG': 15,
    'per100g': {'kcal': 539, 'proteinG': 6.3, 'carbsG': 57.5, 'fatG': 30.9},
    'source': 'openfoodfacts',
  };

  setUp(() async {
    barcodeItem = nutella;
    barcode404 = false;
    nutritionDay = {
      'entries': const <Map<String, dynamic>>[],
      'totals': {'kcal': 0, 'protein_g': 0},
      'target': null,
      'estimate': false,
    };
    mealPlanData = null;
    mealPlanConflict = false;

    http = _FakeHttpClient((wire) {
      if (wire.uri.path == '/auth/v1/token') return _Reply(200, _tokenBody());
      if (wire.uri.host == 'fake.api.test') {
        final key = '${wire.method} ${wire.uri.path}';
        if (key.startsWith('GET /v1/foods/barcode/')) {
          if (barcode404) {
            return const _Reply(404, {
              'code': 'not_found',
              'message': 'No product found for this barcode',
            });
          }
          return _Reply(200, _envelope({'item': barcodeItem}));
        }
        if (key == 'POST /v1/foods/photo-estimate') {
          return _Reply(200, _envelope({
            'items': const <Map<String, dynamic>>[],
            'estimate_only': true,
            'sandbox': true,
            'provider': 'vision-ai',
          }));
        }
        if (key == 'GET /v1/nutrition/day') {
          return _Reply(200, _envelope(nutritionDay));
        }
        if (key == 'POST /v1/meals/plan') {
          if (mealPlanConflict) {
            return const _Reply(409, {
              'code': 'conflict',
              'message':
                  'Set nutrition targets before requesting a meal plan',
            });
          }
          return _Reply(200, _envelope(mealPlanData));
        }
        if (key.startsWith('GET /v1/streak')) {
          return _Reply(200, _envelope({'weeks': const [], 'streakWeeks': 0}));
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

  Future<void> pumpScan(WidgetTester tester) async {
    await tester.pumpWidget(shell(Scaffold(
        body: ScanScreen(
            service: ScanService(api),
            nutrition: NutritionService(api)))));
    await tester.pumpAndSettle();
  }

  group('ScanScreen — barcode (F32)', () {
    testWidgets('hit renders product card with source badge', (tester) async {
      await pumpScan(tester);

      // Honest camera disclosure on the barcode section.
      expect(find.textContaining('Camera scanner not connected'),
          findsOneWidget);

      await tester.enterText(find.byType(TextField).first, '3017620422003');
      await tester.tap(find.text('Look up product'));
      await tester.pumpAndSettle();

      expect(wires('GET /v1/foods/barcode/3017620422003'), hasLength(1));
      expect(find.text('Nutella'), findsOneWidget);
      expect(find.text('Ferrero'), findsOneWidget);
      expect(find.text('Open Food Facts'), findsOneWidget);
      // Per-serving macros: 539 kcal/100g × 15 g ≈ 80.8 kcal.
      expect(find.textContaining('per 15 g serving'), findsOneWidget);
      expect(find.text('80.8 kcal'), findsOneWidget);
    });

    testWidgets('404 renders the honest not-found state', (tester) async {
      barcode404 = true;
      await pumpScan(tester);

      await tester.enterText(find.byType(TextField).first, '0000000000');
      await tester.tap(find.text('Look up product'));
      await tester.pumpAndSettle();

      expect(
          find.textContaining('No product found for this barcode'),
          findsOneWidget);
      // No fabricated product card.
      expect(find.text('Open Food Facts'), findsNothing);
    });

    testWidgets('bad digit shape never hits the wire', (tester) async {
      await pumpScan(tester);

      await tester.enterText(find.byType(TextField).first, 'abc');
      await tester.tap(find.text('Look up product'));
      await tester.pumpAndSettle();

      expect(find.textContaining('4–14 digits'), findsOneWidget);
      expect(http.sent.where((w) => w.uri.path.contains('barcode')), isEmpty);
    });
  });

  group('ScanScreen — photo estimate (F31)', () {
    testWidgets('sandbox reply renders honest no-detections state',
        (tester) async {
      await pumpScan(tester);

      await tester.enterText(
          find.byType(TextField).at(1), 'lunch-bowl.jpg');
      await tester.tap(find.text('Estimate photo'));
      await tester.pumpAndSettle();

      final post = wires('POST /v1/foods/photo-estimate').single;
      expect(post.body['image_ref'], 'lunch-bowl.jpg');
      expect(post.headers['idempotency-key'], isNotNull);

      expect(find.textContaining('Classifier is sandbox'), findsOneWidget);
      expect(find.text('No detections — sandbox classifier.'),
          findsOneWidget);
    });
  });

  group('MealsScreen (F34/F35)', () {
    Future<void> pumpMeals(WidgetTester tester) async {
      await tester.pumpWidget(shell(
          Scaffold(body: MealsScreen(service: MealsService(api)))));
      await tester.pumpAndSettle();
    }

    testWidgets('day plan shows entries and totals vs targets',
        (tester) async {
      nutritionDay = {
        'entries': const [
          {
            'id': 'e1',
            'description': 'Chicken bowl',
            'kcal': 600,
            'protein_g': 45.0,
            'is_estimate': false,
          },
        ],
        'totals': {'kcal': 600, 'protein_g': 45.0},
        'target': {'kcal': 2000, 'protein_g': 160.0},
        'estimate': false,
      };
      await pumpMeals(tester);

      expect(wires('GET /v1/nutrition/day'), hasLength(1));
      expect(find.text('Chicken bowl'), findsOneWidget);
      expect(find.text(' / 2000 kcal'), findsOneWidget);
      expect(find.text(' / 160 g'), findsOneWidget);
      expect(find.text('600 kcal • 45 g protein'), findsOneWidget);
    });

    testWidgets('empty day renders the honest empty state', (tester) async {
      await pumpMeals(tester);
      expect(find.text('Log foods to see your plan.'), findsOneWidget);
    });

    testWidgets('compose sends contract candidates and renders the plan',
        (tester) async {
      mealPlanData = {
        'plan': {
          'meals': const [
            {
              'slot': 'breakfast',
              'meal': {
                'id': 'candidate-0',
                'name': 'Oats+berries',
                'mealSlot': 'breakfast',
                'calories': 450,
                'proteinG': 18,
                'carbsG': 60,
                'fatG': 12,
              },
              'warnings': <String>[],
            },
          ],
          'totals': {'calories': 450, 'proteinG': 18, 'carbsG': 60, 'fatG': 12},
          'budget_cents': null,
          'within_targets': false,
          'warnings': const [
            'no eligible lunch option',
            'protein below target',
          ],
        },
        'targets_used': {
          'calories': 2000,
          'proteinG': 160,
          'carbsG': 220,
          'fatG': 70,
        },
        'disclaimer':
            'Suggestions are generated from declared ingredient metadata — always verify allergens yourself.',
      };
      await pumpMeals(tester);

      // The suggest card sits below the fold — scroll it into view first.
      await tester.ensureVisible(find.text('Add meal option'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add meal option'));
      await tester.pumpAndSettle();

      await tester.enterText(
          find.widgetWithText(TextField, 'Name'), 'Oats+berries');
      await tester.enterText(find.widgetWithText(TextField, 'kcal'), '450');
      await tester.enterText(
          find.widgetWithText(TextField, 'protein g'), '18');
      await tester.enterText(
          find.widgetWithText(TextField, 'carbs g'), '60');
      await tester.enterText(find.widgetWithText(TextField, 'fat g'), '12');
      await tester.tap(find.text('Add option'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Compose plan'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Compose plan'));
      await tester.pumpAndSettle();

      final post = wires('POST /v1/meals/plan').single;
      final candidates = post.body['candidates'] as List;
      expect(candidates, hasLength(1));
      final c = Map<String, dynamic>.from(candidates.single as Map);
      expect(c['id'], isA<String>());
      expect(c['name'], 'Oats+berries');
      expect(c['mealSlot'], 'breakfast');
      expect(c['calories'], 450);
      expect(c['proteinG'], 18);
      expect(c['carbsG'], 60);
      expect(c['fatG'], 12);
      expect(post.headers['idempotency-key'], isNotNull);

      expect(find.text('Suggested plan'), findsOneWidget);
      // Appears in both the declared-candidates list and the plan result.
      expect(find.text('Oats+berries — 450 kcal, 18 g protein'),
          findsNWidgets(2));
      expect(find.text('Outside targets'), findsOneWidget);
      expect(find.text('no eligible lunch option'), findsOneWidget);
      expect(find.text('protein below target'), findsOneWidget);
      expect(find.textContaining('always verify allergens yourself'),
          findsOneWidget);
    });

    testWidgets('409 surfaces the no-targets message verbatim',
        (tester) async {
      mealPlanConflict = true;
      await pumpMeals(tester);

      await tester.ensureVisible(find.text('Add meal option'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add meal option'));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.widgetWithText(TextField, 'Name'), 'Eggs');
      await tester.enterText(find.widgetWithText(TextField, 'kcal'), '300');
      await tester.enterText(
          find.widgetWithText(TextField, 'protein g'), '24');
      await tester.enterText(
          find.widgetWithText(TextField, 'carbs g'), '2');
      await tester.enterText(find.widgetWithText(TextField, 'fat g'), '20');
      await tester.tap(find.text('Add option'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Compose plan'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Compose plan'));
      await tester.pumpAndSettle();

      expect(
          find.text(
              'Set nutrition targets before requesting a meal plan'),
          findsOneWidget);
    });
  });

  group('Progress nav cards', () {
    Future<void> pumpProgress(WidgetTester tester) async {
      await tester.pumpWidget(shell(Scaffold(
          body: ProgressScreen(
        service: ProgressService(api),
        nutrition: NutritionService(api),
        scan: ScanService(api),
        meals: MealsService(api),
      ))));
      await tester.pumpAndSettle();
    }

    testWidgets('Food scan card pushes ScanScreen', (tester) async {
      await pumpProgress(tester);
      await tester.tap(find.text('Food scan'));
      await tester.pumpAndSettle();
      expect(find.byType(ScanScreen), findsOneWidget);
      expect(find.text('Barcode lookup'), findsOneWidget);
    });

    testWidgets('Meal plan card pushes MealsScreen', (tester) async {
      await pumpProgress(tester);
      await tester.tap(find.text('Meal plan'));
      await tester.pumpAndSettle();
      expect(find.byType(MealsScreen), findsOneWidget);
      expect(wires('GET /v1/nutrition/day'), hasLength(1));
    });
  });

  group('not connected', () {
    testWidgets('ScanScreen renders an honest not-connected state',
        (tester) async {
      await tester.pumpWidget(
          shell(const Scaffold(body: ScanScreen(service: null))));
      await tester.pumpAndSettle();
      expect(find.text('Food scan not connected'), findsOneWidget);
    });

    testWidgets('MealsScreen renders an honest not-connected state',
        (tester) async {
      await tester.pumpWidget(
          shell(const Scaffold(body: MealsScreen(service: null))));
      await tester.pumpAndSettle();
      expect(find.text('Meal plan not connected'), findsOneWidget);
    });
  });
}
