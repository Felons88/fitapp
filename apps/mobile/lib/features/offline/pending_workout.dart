/// F20 — integration seam between the train feature and the offline journal.
///
/// A set confirmation is written to the journal FIRST (durably, status
/// `pending`) and only then replayed by [SyncEngine]. If the app dies between
/// the user's tap and the network response, the op is still on disk and the
/// server dedupes it by `Idempotency-Key` — a replayed confirm is equivalent
/// to having confirmed once online. Confirmed sets are never silently
/// overwritten: a 409 records the server's `current` row on the op.
library;

import '../train/domain/workout_draft.dart';
import 'journal.dart';

/// Matches the API `SetSource` contract enum (`manual|voice|camera`).
enum SetSource { manual, voice, camera }

/// Queues workout mutations as journaled ops. Pure seam: no transport, no
/// timers — enqueue is the write-ahead point; the engine drains later.
class PendingWorkoutJournal {
  PendingWorkoutJournal(this.journal);

  final Journal journal;

  /// Journals `POST /v1/workouts/{workoutId}/sets` (ConfirmSet contract).
  ///
  /// [setId] is the client-generated UUID identifying the set; defaults to a
  /// fresh v4 id. It rides inside the payload so the same logical set keeps a
  /// stable identity across replays.
  Future<JournalOp> enqueueSetConfirmation({
    required String workoutId,
    required String exerciseId,
    required int setIndex,
    required int reps,
    required double? weight,
    required WeightUnit unit,
    double? rpe,
    SetSource source = SetSource.manual,
    DateTime? performedAt,
    String? setId,
  }) {
    final body = <String, dynamic>{
      'id': setId ?? newUuid(),
      'exercise_id': exerciseId,
      'set_index': setIndex,
      'reps': reps,
      'weight': weight,
      'unit': unit.name,
      'rpe': ?rpe,
      'source': source.name,
      'performed_at': (performedAt ?? DateTime.now().toUtc()).toIso8601String(),
    };
    return journal.enqueue(
      kind: 'confirm_set',
      path: '/v1/workouts/$workoutId/sets',
      payload: body,
    );
  }

  /// Convenience for the train screen: journal a confirmed [SetEntry].
  Future<JournalOp> enqueueConfirmedEntry({
    required String workoutId,
    required String exerciseId,
    required SetEntry entry,
    required WeightUnit unit,
    double? rpe,
    SetSource source = SetSource.manual,
    DateTime? performedAt,
  }) =>
        enqueueSetConfirmation(
          workoutId: workoutId,
          exerciseId: exerciseId,
          setIndex: entry.index,
          reps: entry.reps,
          weight: entry.weight,
          unit: unit,
          rpe: rpe,
          source: source,
          performedAt: performedAt,
        );

  /// Journals an edit that must satisfy optimistic concurrency: the replayed
  /// request carries `If-Match: "<expectedVersion>"`. A stale version comes
  /// back as 409 and lands in the journal as `failed_conflict`/`server_wins`.
  Future<JournalOp> enqueueEdit({
    required String path,
    required Map<String, dynamic> patch,
    required int expectedVersion,
    String kind = 'edit',
  }) =>
        journal.enqueue(
          kind: kind,
          path: path,
          payload: patch,
          headers: {'If-Match': '"$expectedVersion"'},
        );

  /// Looks up the op carrying a given client set id — e.g. so the UI can show
  /// `pending` / `acked` / `failed_conflict` on a confirmed set row.
  JournalOp? opForSet(String setId) {
    for (final op in journal.ops) {
      if (op.kind == 'confirm_set' && op.payload['id'] == setId) return op;
    }
    return null;
  }
}
