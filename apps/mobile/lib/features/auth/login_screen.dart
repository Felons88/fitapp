/// Email + password sign-in against local GoTrue.
///
/// On success the [AuthClient] session change flips the app gate into the
/// authenticated shell — this screen never navigates itself.
library;

import 'package:flutter/material.dart';

import '../../core/auth/auth.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import 'auth_widgets.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.auth, this.onForgotPassword, this.onCreateAccount});

  final AuthClient auth;
  final VoidCallback? onForgotPassword;
  final VoidCallback? onCreateAccount;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  String? _serverError;
  String? _emailErr;
  String? _passwordErr;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final emailErr = emailError(_email.text);
    final passwordErr = passwordError(_password.text);
    if (emailErr != null || passwordErr != null) {
      setState(() {
        _emailErr = emailErr;
        _passwordErr = passwordErr;
      });
      return;
    }
    setState(() {
      _busy = true;
      _serverError = null;
      _emailErr = null;
      _passwordErr = null;
    });
    try {
      await widget.auth.signIn(_email.text.trim(), _password.text);
      // AuthState flips to signedIn; the gate swaps this flow for the shell.
    } on AuthException catch (e) {
      setState(() => _serverError = e.message);
    } catch (_) {
      setState(() => _serverError = 'Something went wrong. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AuthScaffold(
        title: 'Welcome back',
        subtitle: 'Sign in to keep training.',
        children: [
          if (_serverError != null) ...[
            AuthErrorBanner(message: _serverError!),
            const SizedBox(height: Rs.s3),
          ],
          RsCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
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
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _busy ? null : widget.onForgotPassword,
                  child: const Text('Forgot password?', style: TextStyle(color: Rs.lime)),
                ),
              ),
              AuthSubmitButton(label: 'Sign in', busy: _busy, onPressed: _submit),
            ]),
          ),
          const SizedBox(height: Rs.s3),
          TextButton(
            onPressed: _busy ? null : widget.onCreateAccount,
            child: const Text("Don't have an account? Create one", style: TextStyle(color: Rs.lime)),
          ),
        ],
      );
}
