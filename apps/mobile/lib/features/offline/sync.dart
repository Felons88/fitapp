/// F20 — sync engine: drains the offline journal FIFO against the API.
///
/// Contract (ADR-0001 / architecture/03-api.md):
/// * every replayed op sends `Idempotency-Key: <op_id>` so the server applies
///   it at most once — a crash between send and ack is replayed harmlessly;
/// * edits carry `If-Match` via [JournalOp.headers];
/// * 2xx marks the op `acked`; 409 marks `failed_conflict` and exposes the
///   problem response's `current` resource as server-authoritative state;
/// * transient failures (network exceptions, 5xx/429) retry with bounded
///   exponential backoff tracked by `attempt_count`; 401/403 halt the drain
///   without retrying (spec: "on permission denial do not retry automatically").
library;

import 'journal.dart';

/// Transport-level failure (offline, DNS, reset). The engine retries these.
class TransportException implements Exception {
  const TransportException(this.message);
  final String message;
  @override
  String toString() => 'TransportException: $message';
}

/// Minimal HTTP response the engine needs from the transport.
class ApiResponse {
  const ApiResponse(this.status, [this.body = const {}]);

  final int status;
  final Map<String, dynamic> body;

  bool get ok => status >= 200 && status < 300;
}

/// Pluggable HTTP seam. Implementations add auth/base-URL concerns; the engine
/// owns idempotency headers, ordering and retry policy.
abstract class ApiTransport {
  /// Sends a POST. Throws [Exception] (e.g. [TransportException]) on network
  /// failure; returns an [ApiResponse] for any HTTP status received.
  Future<ApiResponse> post(
    String path,
    Map<String, dynamic> body,
    Map<String, String> headers,
  );
}

/// Outcome of one [SyncEngine.drain] pass.
class DrainResult {
  /// Ops that reached 2xx during this pass, in order.
  final List<JournalOp> acked = [];

  /// Ops that got a 409; each carries `serverCurrent` + `server_wins`.
  final List<JournalOp> conflicts = [];

  /// First op that could not be sent (attempts exhausted or auth denied) and
  /// therefore blocked the FIFO. `null` when the journal fully drained.
  JournalOp? blocker;
  String? blockerReason;

  bool get fullyDrained => blocker == null;
}

/// Drains a [Journal] strictly in FIFO order. A stuck op blocks later ops —
/// ordering is never sacrificed for throughput.
class SyncEngine {
  SyncEngine({
    required this.journal,
    required this.transport,
    this.maxAttempts = 5,
    this._baseBackoff = const Duration(milliseconds: 200),
    this._maxBackoff = const Duration(seconds: 30),
    Future<void> Function(Duration delay)? sleep,
  }) : _sleep = sleep ?? Future.delayed;

  final Journal journal;
  final ApiTransport transport;

  /// Total failed attempts allowed per op before it blocks the drain.
  final int maxAttempts;

  final Duration _baseBackoff;
  final Duration _maxBackoff;
  final Future<void> Function(Duration delay) _sleep;

  /// Exponential backoff for the [attempts]-th failure, capped at max.
  Duration backoffFor(int attempts) {
    final shift = (attempts - 1).clamp(0, 10);
    final ms = _baseBackoff.inMilliseconds << shift;
    return Duration(milliseconds: ms > _maxBackoff.inMilliseconds ? _maxBackoff.inMilliseconds : ms);
  }

  /// Sends pending ops oldest-first until the journal is empty or a blocker
  /// stops the pass. Network errors and 5xx/429 retry in place with bounded
  /// backoff; a permanently-failed op stays `pending` for the next pass.
  Future<DrainResult> drain() async {
    final result = DrainResult();
    for (final op in journal.pending) {
      if (op.status != OpStatus.pending) continue;
      final sent = await _send(op);
      switch (sent) {
        case _Outcome.acked:
          result.acked.add(op);
        case _Outcome.conflict:
          result.conflicts.add(op);
        case _Outcome.blockedAttempts:
          result.blocker = op;
          result.blockerReason = 'attempts_exhausted';
          return result;
        case _Outcome.blockedAuth:
          result.blocker = op;
          result.blockerReason = 'auth_denied';
          return result;
      }
    }
    return result;
  }

  Map<String, String> _headersFor(JournalOp op) =>
      {'Idempotency-Key': op.opId, ...op.headers};

  Future<_Outcome> _send(JournalOp op) async {
    while (true) {
      ApiResponse res;
      try {
        res = await transport.post(op.path, op.payload, _headersFor(op));
      } on Exception catch (e) {
        // Transient: persist the attempt, back off, retry — bounded.
        if (await _failedAttempt(op, e.toString())) return _Outcome.blockedAttempts;
        continue;
      }
      if (res.ok) {
        await journal.markAcked(op);
        return _Outcome.acked;
      }
      if (res.status == 409) {
        // Server-authoritative last-write-wins: record `current`, never merge.
        final current = res.body['current'];
        await journal.markConflict(
          op,
          current is Map ? Map<String, dynamic>.from(current) : null,
        );
        return _Outcome.conflict;
      }
      if (res.status == 401 || res.status == 403) {
        return _Outcome.blockedAuth; // no automatic retry on denial
      }
      if (await _failedAttempt(op, 'http_${res.status}')) {
        return _Outcome.blockedAttempts;
      }
    }
  }

  /// Persists a failed attempt; returns true when the op is exhausted.
  Future<bool> _failedAttempt(JournalOp op, String error) async {
    await journal.recordFailure(op, error);
    if (op.attemptCount >= maxAttempts) return true;
    await _sleep(backoffFor(op.attemptCount));
    return false;
  }
}

enum _Outcome { acked, conflict, blockedAttempts, blockedAuth }
