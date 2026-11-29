/// Persistence boundary for the auth session, plus dependency-free
/// implementations for dev and tests.
library;

import 'dart:convert';
import 'dart:io';

import 'session.dart';

/// Where an [AuthSession] survives between launches. Implementations must
/// treat the document as opaque credential material.
abstract class SecureSessionStore {
  /// Returns the persisted session, or `null` when none was saved. A corrupt
  /// document must read as `null`, never throw.
  Future<AuthSession?> read();

  /// Durably replaces the persisted session.
  Future<void> write(AuthSession session);

  /// Removes any persisted session.
  Future<void> clear();
}

/// Volatile store — the default for tests and for composition roots that do
/// not yet have a real secure location.
class MemorySessionStore implements SecureSessionStore {
  MemorySessionStore([this._session]);

  AuthSession? _session;

  @override
  Future<AuthSession?> read() async => _session;

  @override
  Future<void> write(AuthSession session) async => _session = session;

  @override
  Future<void> clear() async => _session = null;
}

/// Single-file store at an explicit path (the app shell supplies it; use the
/// documents dir in dev builds).
///
/// NOTE: this writes tokens as plain JSON — acceptable for local development
/// only. Production builds must back [SecureSessionStore] with
/// `flutter_secure_storage` (Keychain/Keystore) instead; this class exists so
/// the codebase runs dependency-free today.
class FileSessionStore implements SecureSessionStore {
  FileSessionStore(this.path);

  final String path;

  @override
  Future<AuthSession?> read() async {
    final file = File(path);
    if (!await file.exists()) return null;
    try {
      final raw = jsonDecode(await file.readAsString());
      if (raw is! Map) return null;
      return AuthSession.fromJson(Map<String, dynamic>.from(raw));
    } on FormatException {
      return null; // corrupt file reads as "no session", never throws
    }
  }

  @override
  Future<void> write(AuthSession session) async {
    final file = File(path);
    await file.parent.create(recursive: true);
    // Temp file + rename: a crash mid-write cannot leave a torn credential.
    final tmp = File('$path.tmp');
    await tmp.writeAsString(jsonEncode(session.toJson()), flush: true);
    try {
      await tmp.rename(path);
    } on FileSystemException {
      // Windows cannot rename over an existing file.
      if (await file.exists()) await file.delete();
      await tmp.rename(path);
    }
  }

  @override
  Future<void> clear() async {
    final file = File(path);
    if (await file.exists()) await file.delete();
  }
}
