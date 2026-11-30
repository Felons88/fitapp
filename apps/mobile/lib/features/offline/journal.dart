/// F20 — offline journal foundation.
///
/// An append-only journal of pending mutations. Every local mutation that must
/// reach the API is enqueued here first (durably, before any network call), so
/// an offline confirm survives process death and can be replayed exactly once.
/// The API dedupes by `Idempotency-Key` (= [JournalOp.opId]), so replaying a
/// pending op is equivalent to having sent it once online.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Client-generated v4 UUID. Implemented locally to avoid a uuid dependency;
/// `Random.secure()` is available on every Flutter target including tests.
String newUuid() {
  final b = List<int>.generate(16, (_) => _uuidRng.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40; // version 4
  b[8] = (b[8] & 0x3f) | 0x80; // variant 10xx
  final hex = b.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

final _uuidRng = Random.secure();

/// Lifecycle of a journaled operation. Serialized wire values are stable:
/// `pending`, `acked`, `failed_conflict`.
enum OpStatus {
  /// Waiting to be sent (or retryable after a transient failure).
  pending,

  /// Server returned 2xx; the op must never be applied again.
  acked,

  /// Server returned 409; the server's `current` resource is recorded on the
  /// op for last-write-wins server-authoritative resolution.
  failedConflict;

  static OpStatus parse(String wire) => switch (wire) {
        'pending' => OpStatus.pending,
        'acked' => OpStatus.acked,
        'failed_conflict' => OpStatus.failedConflict,
        _ => throw FormatException('unknown op status: $wire'),
      };

  String get wire => switch (this) {
        OpStatus.pending => 'pending',
        OpStatus.acked => 'acked',
        OpStatus.failedConflict => 'failed_conflict',
      };
}

/// How a conflicted op was resolved. We never auto-overwrite server state.
enum OpResolution {
  none,
  serverWins;

  static OpResolution parse(String wire) => switch (wire) {
        'none' => OpResolution.none,
        'server_wins' => OpResolution.serverWins,
        _ => throw FormatException('unknown op resolution: $wire'),
      };

  String get wire => switch (this) {
        OpResolution.none => 'none',
        OpResolution.serverWins => 'server_wins',
      };
}

/// One journaled mutation. Fields are mutable so the drain loop can update
/// status/attempts in place; every mutation is followed by a journal persist.
class JournalOp {
  JournalOp({
    required this.opId,
    required this.kind,
    required this.path,
    required Map<String, dynamic> payload,
    Map<String, String> headers = const {},
    DateTime? enqueuedAt,
    this.attemptCount = 0,
    this.status = OpStatus.pending,
    this.resolution = OpResolution.none,
    this.serverCurrent,
    this.lastError,
  })  : payload = Map.unmodifiable(payload),
        headers = Map.unmodifiable(headers),
        enqueuedAt = enqueuedAt ?? DateTime.now().toUtc();

  /// Client-generated UUID. Sent as `Idempotency-Key` on every replay.
  final String opId;

  /// Semantic label, e.g. `confirm_set`, `create_workout`, `edit`.
  final String kind;

  /// API path the op posts to, e.g. `/v1/workouts/<id>/sets`.
  final String path;

  /// JSON request body. Immutable after enqueue — replay sends the same bytes.
  final Map<String, dynamic> payload;

  /// Extra headers merged into the request, e.g. `If-Match` on edits.
  final Map<String, String> headers;

  final DateTime enqueuedAt;

  /// Number of failed send attempts (bounded-retry bookkeeping).
  int attemptCount;

  OpStatus status;

  /// Conflict resolution marker; `serverWins` after a 409.
  OpResolution resolution;

  /// The server's `current` resource captured from a 409 problem response.
  /// Kept separate from [payload] — server data is never overwritten into it.
  Map<String, dynamic>? serverCurrent;

  /// Last transient error description (network error or `http_<status>`).
  String? lastError;

  Map<String, dynamic> toJson() => {
        'op_id': opId,
        'kind': kind,
        'path': path,
        'payload': payload,
        'headers': headers,
        'enqueued_at': enqueuedAt.toIso8601String(),
        'attempt_count': attemptCount,
        'status': status.wire,
        'resolution': resolution.wire,
        'server_current': serverCurrent,
        'last_error': lastError,
      };

  factory JournalOp.fromJson(Map<String, dynamic> j) => JournalOp(
        opId: j['op_id'] as String,
        kind: j['kind'] as String,
        path: j['path'] as String,
        payload: Map<String, dynamic>.from(j['payload'] as Map),
        headers: Map<String, String>.from(j['headers'] as Map? ?? const {}),
        enqueuedAt: DateTime.parse(j['enqueued_at'] as String),
        attemptCount: j['attempt_count'] as int? ?? 0,
        status: OpStatus.parse(j['status'] as String),
        resolution: OpResolution.parse(j['resolution'] as String? ?? 'none'),
        serverCurrent: (j['server_current'] as Map?)?.cast<String, dynamic>(),
        lastError: j['last_error'] as String?,
      );
}

/// Persistence boundary for the journal document. Implementations must store
/// the exact document returned by [Journal.toJson] so a reopened journal
/// resumes mid-drain without losing or duplicating state.
abstract class JournalStore {
  /// Returns the persisted document, or `null` when nothing was saved yet.
  Future<Map<String, dynamic>?> load();

  /// Durably replaces the persisted document.
  Future<void> save(Map<String, dynamic> doc);
}

/// Volatile store — tests and offline-first composition roots.
class InMemoryJournalStore implements JournalStore {
  Map<String, dynamic>? _doc;

  /// Number of persisted writes; useful for asserting crash boundaries.
  int saveCount = 0;

  @override
  Future<Map<String, dynamic>?> load() async =>
      _doc == null ? null : jsonDecode(jsonEncode(_doc)) as Map<String, dynamic>;

  @override
  Future<void> save(Map<String, dynamic> doc) async {
    saveCount++;
    _doc = jsonDecode(jsonEncode(doc)) as Map<String, dynamic>;
  }
}

/// Single-file store at an explicit path (pass `path_provider`'s documents dir
/// from the app shell). Writes go through a temp file + rename so a crash mid-
/// write cannot leave a torn journal.
class FileJournalStore implements JournalStore {
  FileJournalStore(this.path);

  final String path;

  @override
  Future<Map<String, dynamic>?> load() async {
    final file = File(path);
    if (!await file.exists()) return null;
    final text = await file.readAsString();
    if (text.isEmpty) return null;
    return jsonDecode(text) as Map<String, dynamic>;
  }

  @override
  Future<void> save(Map<String, dynamic> doc) async {
    final file = File(path);
    await file.parent.create(recursive: true);
    final tmp = File('$path.tmp');
    await tmp.writeAsString(jsonEncode(doc), flush: true);
    try {
      await tmp.rename(path);
    } on FileSystemException {
      // Windows cannot rename over an existing file.
      if (await file.exists()) await file.delete();
      await tmp.rename(path);
    }
  }
}

/// Append-only local journal. Load with [Journal.open]; every state change is
/// persisted to the [JournalStore] before returning, so a persisted journal is
/// always at least as new as the last network effect.
class Journal {
  Journal._(this._store);

  final JournalStore _store;
  final List<JournalOp> _ops = [];

  /// Opens the journal, recovering any persisted ops.
  static Future<Journal> open(JournalStore store) async {
    final journal = Journal._(store);
    final doc = await store.load();
    if (doc != null) {
      final ops = doc['ops'] as List? ?? const [];
      for (final raw in ops) {
        journal._ops.add(JournalOp.fromJson(Map<String, dynamic>.from(raw as Map)));
      }
    }
    return journal;
  }

  /// All ops in enqueue order (FIFO), including acked/conflicted history.
  List<JournalOp> get ops => List.unmodifiable(_ops);

  /// Ops still awaiting a successful send, in enqueue order.
  List<JournalOp> get pending =>
      _ops.where((o) => o.status == OpStatus.pending).toList(growable: false);

  JournalOp? byId(String opId) {
    for (final op in _ops) {
      if (op.opId == opId) return op;
    }
    return null;
  }

  /// Listeners invoked after every persisted state change (enqueue, failed
  /// attempt, ack, conflict). UI surfaces — e.g. the F20 offline banner —
  /// subscribe here so pending/conflict counts stay honest when a drain is
  /// initiated elsewhere (app shell sign-in catch-up) instead of polling.
  final List<void Function()> _listeners = [];

  void addListener(void Function() listener) => _listeners.add(listener);

  void removeListener(void Function() listener) =>
      _listeners.remove(listener);

  /// Appends a new pending op and persists it before returning. This is the
  /// write-ahead point: after this Future completes, the mutation survives an
  /// app crash and will be replayed by the sync engine.
  Future<JournalOp> enqueue({
    required String kind,
    required String path,
    required Map<String, dynamic> payload,
    Map<String, String> headers = const {},
    String? opId,
    DateTime? enqueuedAt,
  }) async {
    final op = JournalOp(
      opId: opId ?? newUuid(),
      kind: kind,
      path: path,
      payload: payload,
      headers: headers,
      enqueuedAt: enqueuedAt,
    );
    _ops.add(op);
    await _persist();
    return op;
  }

  /// Records a failed send attempt; bumps [JournalOp.attemptCount].
  Future<void> recordFailure(JournalOp op, String error) async {
    op.attemptCount++;
    op.lastError = error;
    await _persist();
  }

  /// Marks the op acknowledged (2xx). Terminal — never replayed again.
  Future<void> markAcked(JournalOp op) async {
    op.status = OpStatus.acked;
    op.lastError = null;
    await _persist();
  }

  /// Marks the op conflicted (409) and records the server's `current`
  /// resource for last-write-wins server-authoritative resolution. Never
  /// overwrites [JournalOp.payload] with server data.
  Future<void> markConflict(JournalOp op, Map<String, dynamic>? current) async {
    op.status = OpStatus.failedConflict;
    op.resolution = OpResolution.serverWins;
    op.serverCurrent = current;
    op.lastError = null;
    await _persist();
  }

  /// Stable JSON document: schema `version` + ordered `ops` array.
  Map<String, dynamic> toJson() => {
        'version': 1,
        'ops': [for (final op in _ops) op.toJson()],
      };

  Future<void> _persist() async {
    await _store.save(toJson());
    // Notify only after the durable write — a listener that re-reads the
    // journal then sees state at least as new as what was persisted.
    for (final l in List<void Function()>.of(_listeners)) {
      l();
    }
  }
}
