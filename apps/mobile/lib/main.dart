import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'app/app.dart';
import 'core/api/repsense_api.dart';
import 'core/auth/auth.dart';
import 'features/offline/journal.dart';
import 'features/offline/pending_workout.dart';
import 'features/offline/sync.dart';

/// Local dev endpoints; override with `--dart-define`:
///   flutter run `--dart-define=RS_AUTH_URL=http://host:54321/auth/v1` \
///               `--dart-define=RS_API_URL=http://host:3000`
const _authUrl = String.fromEnvironment('RS_AUTH_URL',
    defaultValue: 'http://127.0.0.1:54321/auth/v1');
const _apiUrl = String.fromEnvironment('RS_API_URL',
    defaultValue: 'http://127.0.0.1:3000');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Dev data dir under the OS temp dir. Production resolves the documents
  // directory via path_provider and swaps FileSessionStore for
  // flutter_secure_storage — see SecureSessionStore's doc.
  final dir = Directory('${Directory.systemTemp.path}/repsense');

  final auth = AuthClient(
    baseUrl: _authUrl,
    store: FileSessionStore('${dir.path}/session.json'),
  );
  await auth.restore();

  // RepSenseApi is the real ApiTransport: Authorization + Idempotency-Key +
  // If-Match, refresh-once-on-401, problem+json into typed ApiError.
  final api = RepSenseApi(baseUrl: _apiUrl, auth: auth);
  final journal = await Journal.open(FileJournalStore('${dir.path}/journal.json'));
  final engine = SyncEngine(journal: journal, transport: api);

  runApp(RepSenseApp(
    auth: auth,
    pendingWorkouts: PendingWorkoutJournal(journal),
    syncEngine: engine,
    api: api,
  ));

  // Catch-up pass for anything journaled before the last shutdown.
  if (auth.isSignedIn) unawaited(engine.drain());
}
