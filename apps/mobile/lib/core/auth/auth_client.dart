/// GoTrue REST client for the Supabase auth stack
/// (local default: `http://127.0.0.1:54321/auth/v1`).
///
/// Dependency-free by design: `dart:io` HttpClient + `dart:convert` only.
/// Endpoints covered:
///  * `POST /signup`                        {email, password}
///  * `POST /token?grant_type=password`     {email, password}
///  * `POST /token?grant_type=refresh_token` {refresh_token}
///  * `POST /recover`                      {email}
///  * `POST /logout`                       Authorization: Bearer
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'session.dart';
import 'session_store.dart';

/// Failure raised by auth calls. [code] carries GoTrue's `error_code`/`code`
/// (e.g. `invalid_grant`, `email_not_confirmed`) or a client-side code:
/// `network_error`, `invalid_response`, `signed_out`, `no_session`.
class AuthException implements Exception {
  const AuthException(this.code, this.message, {this.status = 0});

  final String code;
  final String message;

  /// HTTP status when the server answered, else 0.
  final int status;

  @override
  String toString() => 'AuthException($code): $message';
}

enum AuthStatus { signedOut, signedIn }

/// Snapshot broadcast on [AuthClient.changes] whenever the session changes.
class AuthState {
  const AuthState(this.status, this.session);

  final AuthStatus status;
  final AuthSession? session;

  bool get isSignedIn => status == AuthStatus.signedIn && session != null;

  /// Convenience for the profile/settings UI.
  String? get email => session?.user?.email;
}

/// Talks to GoTrue and owns the session lifecycle: persistence via a
/// [SecureSessionStore], refresh-before-expiry in [validAccessToken], and a
/// broadcast [changes] stream the app shell gates on.
class AuthClient {
  AuthClient({
    required this.baseUrl,
    SecureSessionStore? store,
    HttpClient Function()? clientFactory,
    DateTime Function()? clock,
    this.expiryLeeway = const Duration(seconds: 30),
    this.requestTimeout = const Duration(seconds: 15),
  })  : _store = store ?? MemorySessionStore(),
        _clientFactory = clientFactory ?? HttpClient.new,
        _clock = clock ?? DateTime.now;

  /// GoTrue REST base, e.g. `http://127.0.0.1:54321/auth/v1`.
  final String baseUrl;

  /// Tokens expiring within this window are refreshed before use.
  final Duration expiryLeeway;

  final Duration requestTimeout;

  final SecureSessionStore _store;
  final HttpClient Function() _clientFactory;
  final DateTime Function() _clock;
  HttpClient? _http;

  AuthSession? _session;
  Future<void>? _refreshing;
  final _changes = StreamController<AuthState>.broadcast(sync: true);

  AuthSession? get session => _session;
  bool get isSignedIn => _session != null;

  AuthState get state => AuthState(
      _session == null ? AuthStatus.signedOut : AuthStatus.signedIn, _session);

  /// Emits after every sign-in / refresh / sign-out. Broadcast + sync so a UI
  /// `StreamBuilder` with `initialData: state` never misses a transition.
  Stream<AuthState> get changes => _changes.stream;

  /// Loads a persisted session; call once at startup. Emits the result so an
  /// auth gate can flip straight into the authenticated shell.
  Future<void> restore() async {
    _session = await _store.read();
    _emit();
  }

  /// `POST /signup`. When email confirmation is disabled (local Supabase
  /// default) GoTrue returns a session directly; otherwise we attempt an
  /// immediate password grant and surface the server error if it refuses.
  /// [displayName] is sent as user_metadata `display_name` (the profiles
  /// table reads it on first upsert); omit to send no metadata.
  Future<AuthSession> signUp(String email, String password,
      {String? displayName}) async {
    final body = await _post('/signup', {
      'email': email,
      'password': password,
      if (displayName != null && displayName.isNotEmpty)
        'data': {'display_name': displayName},
    });
    if (body['access_token'] == null) {
      return signIn(email, password);
    }
    return _adopt(body);
  }

  /// `GET /authorize?provider=…` URL for an external OAuth flow. The
  /// provider must be enabled server-side with real client credentials —
  /// GoTrue answers 400 `provider is not enabled` otherwise, which callers
  /// should surface verbatim rather than pretend a flow exists.
  Uri oauthAuthorizeUrl(String provider, {required String redirectTo}) =>
      Uri.parse('$baseUrl/authorize')
          .replace(queryParameters: {'provider': provider, 'redirect_to': redirectTo});

  /// Preflight for the OAuth button: GETs the authorize URL with redirects
  /// off. Resolves when the provider is enabled (GoTrue answers with a
  /// redirect to the provider); throws [AuthException] carrying the
  /// server's verbatim message when it is not.
  Future<void> checkOAuthProvider(String provider, {required String redirectTo}) async {
    final uri = oauthAuthorizeUrl(provider, redirectTo: redirectTo);
    final http = _clientFactory();
    try {
      final req = await http
          .getUrl(uri)
          .timeout(requestTimeout);
      req.followRedirects = false;
      final res = await req.close().timeout(requestTimeout);
      if (res.statusCode >= 300 && res.statusCode < 400) return; // provider enabled
      final text = await utf8.decodeStream(res).timeout(requestTimeout);
      String? msg;
      String? code;
      try {
        final j = jsonDecode(text) as Map<String, dynamic>;
        msg = (j['msg'] ?? j['message'] ?? j['error_description']) as String?;
        code = (j['error_code'] ?? j['code'] ?? j['error']) as String?;
      } catch (_) {/* non-JSON body — generic below */}
      throw AuthException(code ?? 'oauth_unavailable',
          msg ?? 'OAuth provider returned status ${res.statusCode}',
          status: res.statusCode);
    } on AuthException {
      rethrow;
    } catch (e) {
      throw AuthException('network_error', 'Cannot reach auth server: $e');
    } finally {
      http.close(force: true);
    }
  }

  /// `POST /token?grant_type=password`.
  Future<AuthSession> signIn(String email, String password) async {
    final body = await _post(
        '/token?grant_type=password', {'email': email, 'password': password});
    return _adopt(body);
  }

  /// `POST /recover` — GoTrue emails a password-reset link. Resolves on 2xx;
  /// GoTrue answers 200 even for unknown emails to prevent enumeration.
  Future<void> recover(String email) async {
    await _post('/recover', {'email': email});
  }

  /// An access token guaranteed fresh: refreshes first when the stored one is
  /// expired or within [expiryLeeway]. Throws [AuthException] (`signed_out`)
  /// when there is no session.
  Future<String> validAccessToken() async {
    final s = _session;
    if (s == null) {
      throw const AuthException('signed_out', 'No active session.');
    }
    if (s.isExpiring(_clock(), expiryLeeway)) await refresh();
    return _session!.accessToken;
  }

  /// `POST /token?grant_type=refresh_token`. Single-flight: concurrent
  /// callers share one in-flight request. A rejected refresh token drops the
  /// session and emits `signedOut`.
  Future<void> refresh() {
    return _refreshing ??= _refresh().whenComplete(() => _refreshing = null);
  }

  Future<void> _refresh() async {
    final s = _session;
    if (s == null) {
      throw const AuthException('signed_out', 'No active session.');
    }
    try {
      final body = await _post('/token?grant_type=refresh_token',
          {'refresh_token': s.refreshToken});
      await _adopt(body);
    } on AuthException catch (e) {
      if (e.status == 400 || e.status == 401 || e.status == 403) {
        // Refresh credential rejected — the session is gone for good.
        await _dropSession();
      }
      rethrow;
    }
  }

  /// `POST /logout` (best effort) then drops the stored session. Revocation
  /// failures never block local sign-out.
  Future<void> signOut() async {
    final s = _session;
    if (s != null) {
      try {
        await _post('/logout', const {}, bearer: s.accessToken);
      } on AuthException {
        // Local state is dropped regardless.
      }
    }
    await _dropSession();
  }

  Future<void> dispose() async {
    await _changes.close();
    _http?.close(force: true);
  }

  // --- internals ---------------------------------------------------------

  Future<AuthSession> _adopt(Map<String, dynamic> tokenBody) async {
    AuthSession session;
    try {
      session = AuthSession.fromTokenResponse(tokenBody, clock: _clock);
    } on FormatException catch (e) {
      throw AuthException('no_session', e.message);
    }
    _session = session;
    await _store.write(session);
    _emit();
    return session;
  }

  Future<void> _dropSession() async {
    _session = null;
    await _store.clear();
    _emit();
  }

  void _emit() => _changes.add(state);

  /// One POST against GoTrue. Non-2xx becomes a typed [AuthException] with
  /// the server `error_code`/`code`/`error` and `msg`/`message`/
  /// `error_description` preserved.
  Future<Map<String, dynamic>> _post(
    String path,
    Map<String, dynamic> body, {
    String? bearer,
  }) async {
    final http = _http ??= _clientFactory();
    HttpClientRequest req;
    try {
      req = await http.postUrl(Uri.parse('$baseUrl$path'));
    } on SocketException {
      throw _networkError();
    }
    req.headers.set(HttpHeaders.contentTypeHeader, ContentType.json.value);
    if (bearer != null) {
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearer');
    }
    req.write(jsonEncode(body));
    HttpClientResponse res;
    try {
      res = await req.close().timeout(requestTimeout);
    } on SocketException {
      throw _networkError();
    } on TimeoutException {
      throw const AuthException(
          'network_error', 'Auth request timed out. Is Supabase running?');
    } on HttpException catch (e) {
      throw AuthException('network_error', e.message);
    }
    final text = await utf8.decodeStream(res);
    Map<String, dynamic> decoded;
    try {
      final raw = text.isEmpty ? null : jsonDecode(text);
      decoded =
          raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    } on FormatException {
      throw AuthException(
          'invalid_response', 'Auth server returned non-JSON.',
          status: res.statusCode);
    }
    if (res.statusCode >= 200 && res.statusCode < 300) return decoded;
    throw AuthException(
      decoded['error_code'] as String? ??
          decoded['code'] as String? ??
          decoded['error'] as String? ??
          'http_${res.statusCode}',
      decoded['msg'] as String? ??
          decoded['message'] as String? ??
          decoded['error_description'] as String? ??
          'Auth request failed (HTTP ${res.statusCode}).',
      status: res.statusCode,
    );
  }

  AuthException _networkError() => AuthException(
      'network_error', 'Cannot reach the auth server at $baseUrl.');
}
