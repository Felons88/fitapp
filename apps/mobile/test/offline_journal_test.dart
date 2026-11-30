import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:repsense_mobile/design/theme.dart';
import 'package:repsense_mobile/features/offline/journal.dart';
import 'package:repsense_mobile/features/offline/pending_workout.dart';
import 'package:repsense_mobile/features/offline/sync.dart';
import 'package:repsense_mobile/features/train/domain/workout_draft.dart';
import 'package:repsense_mobile/features/train/presentation/train_screen.dart';

/// Simulates process death mid-drain (an Error, not an Exception — the engine
/// deliberately only retries transport Exceptions).
class Crash extends Error {}

/// Server-side double: dedupes on Idempotency-Key exactly like the API
/// (claimKey/storeResponse), so [applied] counts effectful executions while
/// [posts] counts wire attempts including replays.
class FakeTransport implements ApiTransport {
  final posts = <String>[];
  final applied = <String>[];
  final stored = <String, ApiResponse>{};
  final headersSeen = <Map<String, String>>[];
  final scripted = <String, ApiResponse>{};
  final alwaysFailKeys = <String>{};
  int networkFailures = 0;
  int crashAfterApplies = -1;

  @override
  Future<ApiResponse> post(
    String path,
    Map<String, dynamic> body,
    Map<String, String> headers,
  ) async {
    final key = headers['Idempotency-Key'];
    expect(key, isNotNull, reason: 'every mutation needs Idempotency-Key');
    posts.add(key!);
    headersSeen.add(headers);
    if (alwaysFailKeys.contains(key)) {
      throw const TransportException('permanently offline for this op');
    }
    if (networkFailures > 0) {
      networkFailures--;
      throw const TransportException('network unreachable');
    }
    final replay = stored[key];
    if (replay != null) return replay; // idempotent replay, no re-apply
    final res = scripted[key] ?? const ApiResponse(201, {'ok': true});
    stored[key] = res;
    applied.add(key);
    if (applied.length == crashAfterApplies) throw Crash();
    return res;
  }
}

SyncEngine engine(Journal j, ApiTransport t,
        {int maxAttempts = 5, List<Duration>? delays}) =>
    SyncEngine(
      journal: j,
      transport: t,
      maxAttempts: maxAttempts,
      baseBackoff: const Duration(milliseconds: 10),
      sleep: (d) async => delays?.add(d),
    );

Future<JournalOp> enqueueOp(Journal j, String label) => j.enqueue(
      kind: 'test_op',
      path: '/v1/test/$label',
      payload: {'label': label},
    );

void main() {
  group('journal', () {
    test('serializes to a stable JSON document and restores fully', () async {
      final store = InMemoryJournalStore();
      final j = await Journal.open(store);
      final a = await enqueueOp(j, 'a');
      await enqueueOp(j, 'b');
      await j.markAcked(a);

      final doc = j.toJson();
      expect(doc['version'], 1);
      expect((doc['ops'] as List), hasLength(2));

      final restored = await Journal.open(store);
      expect(restored.ops.map((o) => o.opId), j.ops.map((o) => o.opId));
      expect(restored.ops.first.status, OpStatus.acked);
      expect(restored.pending, hasLength(1));
      expect(restored.ops.first.enqueuedAt, a.enqueuedAt);
    });

    test('FileJournalStore persists ops across reopen (app death)', () async {
      final dir = await Directory.systemTemp.createTemp('journal_test');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/journal.json';

      final j1 = await Journal.open(FileJournalStore(path));
      final op = await enqueueOp(j1, 'survives');
      await j1.markConflict(op, {'version': 4});

      final j2 = await Journal.open(FileJournalStore(path));
      expect(j2.ops, hasLength(1));
      final restored = j2.ops.single;
      expect(restored.opId, op.opId);
      expect(restored.status, OpStatus.failedConflict);
      expect(restored.resolution, OpResolution.serverWins);
      expect(restored.serverCurrent, {'version': 4});
    });

    test('op ids are RFC-4122 v4 UUIDs', () {
      final re = RegExp(
          '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\$');
      for (var i = 0; i < 50; i++) {
        expect(newUuid(), matches(re));
      }
    });
  });

  group('sync engine', () {
    test('crash mid-drain: persisted journal resumes without double-apply', () async {
      final store = InMemoryJournalStore();
      final j = await Journal.open(store);
      final a = await enqueueOp(j, 'a');
      final b = await enqueueOp(j, 'b');
      final c = await enqueueOp(j, 'c');

      final t = FakeTransport()..crashAfterApplies = 2;
      // op a acked+persisted; op b applied server-side then the app "dies".
      await expectLater(engine(j, t).drain(), throwsA(isA<Crash>()));

      // Reopen from the persisted journal — no in-memory state survives.
      final j2 = await Journal.open(store);
      expect(j2.byId(a.opId)!.status, OpStatus.acked);
      expect(j2.byId(b.opId)!.status, OpStatus.pending);
      expect(j2.byId(c.opId)!.status, OpStatus.pending);

      final result = await engine(j2, t).drain();
      expect(result.fullyDrained, isTrue);
      expect(j2.pending, isEmpty);
      expect(j2.ops.every((o) => o.status == OpStatus.acked), isTrue);

      // Exactly-once: b hit the wire twice (crash + replay) but applied once.
      expect(t.posts.where((k) => k == b.opId), hasLength(2));
      expect(t.applied, [a.opId, b.opId, c.opId]);
    });

    test('idempotent replay: same op_id header, server applies once', () async {
      final store = InMemoryJournalStore();
      final j = await Journal.open(store);
      final op = await enqueueOp(j, 'replay-me');

      final t = FakeTransport()..crashAfterApplies = 1;
      await expectLater(engine(j, t).drain(), throwsA(isA<Crash>()));

      final j2 = await Journal.open(store);
      await engine(j2, t).drain();

      // Every wire attempt for this op carried the same client UUID.
      final keys = t.headersSeen.map((h) => h['Idempotency-Key']).toSet();
      expect(keys, {op.opId});
      expect(t.applied.where((k) => k == op.opId), hasLength(1));
    });

    test('409 marks failed_conflict/server_wins and keeps server data separate',
        () async {
      final store = InMemoryJournalStore();
      final j = await Journal.open(store);
      final stale = await j.enqueue(
        kind: 'edit',
        path: '/v1/workouts/w1',
        payload: {'title': 'local title'},
        headers: {'If-Match': '"1"'},
      );
      final next = await enqueueOp(j, 'after');

      final serverRow = {
        'id': 'w1',
        'title': 'server title',
        'version': 3,
      };
      final t = FakeTransport()
        ..scripted[stale.opId] = ApiResponse(409, {
          'code': 'version_conflict',
          'message': 'Stale version',
          'current': serverRow,
        });

      final result = await engine(j, t).drain();

      expect(result.conflicts, [stale]);
      expect(stale.status, OpStatus.failedConflict);
      expect(stale.resolution, OpResolution.serverWins);
      expect(stale.serverCurrent, serverRow);
      // Server data is exposed, never merged into our payload.
      expect(stale.payload, {'title': 'local title'});
      // A conflicted op is terminal and does not block the FIFO.
      expect(next.status, OpStatus.acked);
      expect(result.fullyDrained, isTrue);
    });

    test('retry-after-network-error eventually succeeds with bounded backoff',
        () async {
      final store = InMemoryJournalStore();
      final j = await Journal.open(store);
      final op = await enqueueOp(j, 'flaky');

      final delays = <Duration>[];
      final t = FakeTransport()..networkFailures = 2;
      final result = await engine(j, t, maxAttempts: 5, delays: delays).drain();

      expect(result.fullyDrained, isTrue);
      expect(op.status, OpStatus.acked);
      expect(op.attemptCount, 2);
      expect(t.posts.where((k) => k == op.opId), hasLength(3));
      expect(delays, hasLength(2));
      expect(delays.last > delays.first, isTrue); // backoff grows
    });

    test('ordering preserved; a permanently-failing op blocks the FIFO',
        () async {
      final store = InMemoryJournalStore();
      final j = await Journal.open(store);
      final a = await enqueueOp(j, 'a');
      final b = await enqueueOp(j, 'b');
      final c = await enqueueOp(j, 'c');

      final t = FakeTransport()..alwaysFailKeys.add(a.opId);
      final result = await engine(j, t, maxAttempts: 2).drain();

      expect(result.fullyDrained, isFalse);
      expect(result.blocker!.opId, a.opId);
      expect(result.blockerReason, 'attempts_exhausted');
      expect(a.status, OpStatus.pending);
      expect(a.attemptCount, 2);
      // b and c never hit the wire — ordering is never sacrificed.
      expect(t.posts.where((k) => k != a.opId), isEmpty);
      expect(b.status, OpStatus.pending);
      expect(c.status, OpStatus.pending);
      expect(t.applied, isEmpty);
    });

    test('drains strictly FIFO across many ops', () async {
      final j = await Journal.open(InMemoryJournalStore());
      final ids = <String>[];
      for (var i = 0; i < 8; i++) {
        ids.add((await enqueueOp(j, 'op$i')).opId);
      }
      final t = FakeTransport();
      final result = await engine(j, t).drain();
      expect(result.fullyDrained, isTrue);
      expect(t.applied, ids);
    });
  });

  group('pending workout seam', () {
    test('set confirm is durable before send and replays once online', () async {
      final store = InMemoryJournalStore();
      final j = await Journal.open(store);
      final pending = PendingWorkoutJournal(j);

      const exerciseId = '11111111-2222-4333-8444-555566667777';
      final op = await pending.enqueueSetConfirmation(
        workoutId: 'w1',
        exerciseId: exerciseId,
        setIndex: 0,
        reps: 8,
        weight: 60,
        unit: WeightUnit.kg,
        rpe: 8,
        source: SetSource.manual,
        performedAt: DateTime.utc(2026, 1, 1, 10),
      );

      // Journal-first: the op is already durable before any transport exists.
      final reopened = await Journal.open(store);
      expect(reopened.pending.map((o) => o.opId), [op.opId]);
      final body = reopened.pending.single.payload;
      expect(body['exercise_id'], exerciseId);
      expect(body['set_index'], 0);
      expect(body['reps'], 8);
      expect(body['weight'], 60);
      expect(body['unit'], 'kg');
      expect(body['rpe'], 8);
      expect(body['source'], 'manual');
      expect(body['performed_at'], '2026-01-01T10:00:00.000Z');
      expect(op.path, '/v1/workouts/w1/sets');
      expect(PendingWorkoutJournal(reopened).opForSet(body['id'] as String)!.opId,
          op.opId);

      // Replayed exactly once when connectivity returns.
      final t = FakeTransport();
      await engine(reopened, t).drain();
      expect(t.applied, [op.opId]);
      expect(reopened.pending, isEmpty);
    });

    test('enqueueConfirmedEntry bridges a train SetEntry into the journal',
        () async {
      final j = await Journal.open(InMemoryJournalStore());
      final pending = PendingWorkoutJournal(j);
      const entry = SetEntry(index: 2, weight: 80, reps: 5, confirmed: true);
      final op = await pending.enqueueConfirmedEntry(
        workoutId: 'w9',
        exerciseId: 'e1',
        entry: entry,
        unit: WeightUnit.lb,
      );
      expect(op.payload['set_index'], 2);
      expect(op.payload['reps'], 5);
      expect(op.payload['weight'], 80);
      expect(op.payload['unit'], 'lb');
    });

    test('edits attach If-Match and conflict resolves server_wins', () async {
      final j = await Journal.open(InMemoryJournalStore());
      final pending = PendingWorkoutJournal(j);
      final op = await pending.enqueueEdit(
        path: '/v1/workouts/w1',
        patch: {'title': 'morning lift'},
        expectedVersion: 2,
      );
      expect(op.headers['If-Match'], '"2"');

      final t = FakeTransport()
        ..scripted[op.opId] = const ApiResponse(409, {
          'code': 'version_conflict',
          'current': {'id': 'w1', 'version': 5},
        });
      await engine(j, t).drain();

      expect(t.headersSeen.single['If-Match'], '"2"');
      expect(op.status, OpStatus.failedConflict);
      expect(op.resolution, OpResolution.serverWins);
      expect(op.serverCurrent!['version'], 5);
    });
  });

  group('journal listeners', () {
    test('fire after every persisted change, not before', () async {
      final j = await Journal.open(InMemoryJournalStore());
      var calls = 0;
      void listener() => calls++;
      j.addListener(listener);

      final op = await enqueueOp(j, 'watched');
      expect(calls, 1);

      await j.recordFailure(op, 'offline');
      expect(calls, 2);
      await j.markAcked(op);
      expect(calls, 3);

      j.removeListener(listener);
      await enqueueOp(j, 'unwatched');
      expect(calls, 3);
    });
  });

  group('train sync banner (F20)', () {
    Widget shell(Widget child) =>
        MaterialApp(theme: buildTheme(), home: Scaffold(body: child));

    testWidgets(
        'queued op + blocked drain shows an honest banner; Sync now clears it',
        (tester) async {
      final j = await Journal.open(InMemoryJournalStore());
      final t = FakeTransport()..networkFailures = 99;
      final e = engine(j, t, maxAttempts: 1);
      await tester.pumpWidget(shell(TrainScreen(
          pendingWorkouts: PendingWorkoutJournal(j), syncEngine: e)));
      await tester.pumpAndSettle();

      // Nothing to report — no banner.
      expect(find.textContaining('waiting to sync'), findsNothing);

      await tester.tap(find.byTooltip('Confirm set 1'));
      // Confirming also starts the periodic rest timer, so pumpAndSettle
      // would never settle — a few timed pumps flush the drain instead.
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }

      // maxAttempts 1 → the drain blocked on attempts_exhausted; the op is
      // still pending and the banner says so.
      expect(find.text('1 change waiting to sync'), findsOneWidget);
      expect(find.textContaining('Sync paused'), findsOneWidget);
      expect(j.pending, hasLength(1));

      t.networkFailures = 0;
      await tester.tap(find.text('Sync now'));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }

      expect(j.pending, isEmpty);
      expect(find.textContaining('waiting to sync'), findsNothing);
      expect(find.textContaining('Sync paused'), findsNothing);
    });

    testWidgets(
        'journal mutations made elsewhere still update the banner (listener)',
        (tester) async {
      final j = await Journal.open(InMemoryJournalStore());
      final t = FakeTransport();
      final e = engine(j, t);
      await tester.pumpWidget(shell(TrainScreen(
          pendingWorkouts: PendingWorkoutJournal(j), syncEngine: e)));
      await tester.pumpAndSettle();

      // A mutation journaled off-screen (e.g. another feature's write-ahead).
      await j.enqueue(kind: 'edit', path: '/v1/x', payload: const {});
      await tester.pump();
      expect(find.text('1 change waiting to sync'), findsOneWidget);

      // A drain started elsewhere (sign-in catch-up) clears it too.
      await e.drain();
      await tester.pumpAndSettle();
      expect(find.textContaining('waiting to sync'), findsNothing);
    });

    testWidgets('server-won conflicts are reported, not hidden',
        (tester) async {
      final j = await Journal.open(InMemoryJournalStore());
      final t = FakeTransport();
      final e = engine(j, t);
      await tester.pumpWidget(shell(TrainScreen(
          pendingWorkouts: PendingWorkoutJournal(j), syncEngine: e)));
      await tester.pumpAndSettle();

      final op = await j
          .enqueue(kind: 'edit', path: '/v1/x', payload: const {'v': 1});
      t.scripted[op.opId] =
          const ApiResponse(409, {'current': {'version': 4}});
      await e.drain();
      await tester.pumpAndSettle();

      expect(find.textContaining('replaced by newer server versions'),
          findsOneWidget);
      // A conflicted op is terminal — nothing is "waiting to sync".
      expect(find.textContaining('waiting to sync'), findsNothing);
    });
  });
}
