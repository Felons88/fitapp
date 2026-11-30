/// Account registration via `POST /auth/v1/signup`.
///
/// When email confirmation is disabled (local default) GoTrue returns a
/// session and the gate flips straight into the authenticated shell.
library;

import 'package:flutter/material.dart';

import 'package:url_launcher/url_launcher.dart';

import '../../core/auth/auth.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import 'auth_widgets.dart';

class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key, required this.auth, this.onSignIn});

  final AuthClient auth;
  final VoidCallback? onSignIn;

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  String? _serverError;
  String? _emailErr;
  String? _passwordErr;
  String? _confirmErr;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final emailErr = emailError(_email.text);
    final passwordErr = passwordError(_password.text);
    final confirmErr =
        _confirm.text != _password.text ? 'Passwords do not match.' : null;
    if (emailErr != null || passwordErr != null || confirmErr != null) {
      setState(() {
        _emailErr = emailErr;
        _passwordErr = passwordErr;
        _confirmErr = confirmErr;
      });
      return;
    }
    setState(() {
      _busy = true;
      _serverError = null;
      _emailErr = null;
      _passwordErr = null;
      _confirmErr = null;
    });
    try {
      await widget.auth.signUp(_email.text.trim(), _password.text,
          displayName: _name.text.trim());
      // Session adopted → the gate swaps to the shell.
    } on AuthException catch (e) {
      setState(() => _serverError = e.message);
    } catch (_) {
      setState(() => _serverError = 'Something went wrong. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Google OAuth via GoTrue `/authorize`. Preflights the provider first —
  /// when it isn't enabled server-side (credentials pending) the button
  /// shows the server's verbatim answer instead of opening a dead link.
  Future<void> _google() async {
    setState(() {
      _busy = true;
      _serverError = null;
    });
    try {
      const redirect = 'repsense://auth/callback';
      await widget.auth.checkOAuthProvider('google', redirectTo: redirect);
      await launchUrl(widget.auth.oauthAuthorizeUrl('google', redirectTo: redirect),
          mode: LaunchMode.externalApplication);
    } on AuthException catch (e) {
      setState(() => _serverError = e.message);
    } catch (_) {
      setState(() => _serverError = 'Could not open Google sign-in.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AuthScaffold(
        title: 'Create account',
        subtitle: 'Start tracking your training.',
        children: [
          if (_serverError != null) ...[
            AuthErrorBanner(message: _serverError!),
            const SizedBox(height: Rs.s3),
          ],
          RsCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              AuthField(
                label: 'Name (optional)',
                controller: _name,
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: Rs.s3),
              AuthField(
                label: 'Email',
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                error: _emailErr,
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: Rs.s3),
              AuthField(
                label: 'Password',
                controller: _password,
                obscure: true,
                error: _passwordErr,
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: Rs.s3),
              AuthField(
                label: 'Confirm password',
                controller: _confirm,
                obscure: true,
                error: _confirmErr,
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: Rs.s4),
              AuthSubmitButton(label: 'Create account', busy: _busy, onPressed: _submit),
            ]),
          ),
          const SizedBox(height: Rs.s4),
          Row(children: [
            const Expanded(child: Divider()),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: Rs.s3),
              child: Text('or', style: TextStyle(color: Rs.textSecondary, fontSize: 12)),
            ),
            const Expanded(child: Divider()),
          ]),
          const SizedBox(height: Rs.s3),
          OutlinedButton.icon(
            onPressed: _busy ? null : _google,
            icon: const Icon(Icons.login, size: 18),
            label: const Text('Continue with Google'),
          ),
          const SizedBox(height: Rs.s3),
          TextButton(
            onPressed: _busy ? null : widget.onSignIn,
            child: const Text('Already have an account? Sign in', style: TextStyle(color: Rs.lime)),
          ),
        ],
      );
}
