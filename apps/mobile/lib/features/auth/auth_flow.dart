/// Unauthenticated flow shown by the app gate while [AuthState] is signed
/// out: Welcome → sign in / register / recovery. Signing in flips the gate
/// via [AuthClient.changes]; no navigation code lives in the screens.
library;

import 'package:flutter/material.dart';

import '../../core/auth/auth.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import 'account_recovery_screen.dart';
import 'login_screen.dart';
import 'register_screen.dart';

enum _Step { welcome, signIn, register, recovery }

/// Hosts the Welcome screen and swaps between the auth screens.
class AuthFlowScreen extends StatefulWidget {
  const AuthFlowScreen({super.key, required this.auth});

  final AuthClient auth;

  @override
  State<AuthFlowScreen> createState() => _AuthFlowScreenState();
}

class _AuthFlowScreenState extends State<AuthFlowScreen> {
  _Step _step = _Step.welcome;

  void _go(_Step s) => setState(() => _step = s);

  @override
  Widget build(BuildContext context) => switch (_step) {
        _Step.welcome => _Welcome(
            onSignIn: () => _go(_Step.signIn),
            onCreateAccount: () => _go(_Step.register),
          ),
        _Step.signIn => LoginScreen(
            auth: widget.auth,
            onForgotPassword: () => _go(_Step.recovery),
            onCreateAccount: () => _go(_Step.register),
          ),
        _Step.register => RegisterScreen(
            auth: widget.auth,
            onSignIn: () => _go(_Step.signIn),
          ),
        _Step.recovery => AccountRecoveryScreen(
            auth: widget.auth,
            onBack: () => _go(_Step.signIn),
          ),
      };
}

/// Entry point for signed-out users: brand, honest pitch, two actions.
class _Welcome extends StatelessWidget {
  const _Welcome({required this.onSignIn, required this.onCreateAccount});

  final VoidCallback onSignIn;
  final VoidCallback onCreateAccount;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(Rs.s6),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Align(alignment: Alignment.centerLeft, child: RsLogo()),
                    const SizedBox(height: Rs.s8),
                    const Text('Strength tracking,\noffline-first.',
                        style: TextStyle(fontSize: 34, fontWeight: FontWeight.w800, height: 1.15)),
                    const SizedBox(height: Rs.s3),
                    const Text(
                      'Log every set even when the gym Wi-Fi drops. Syncs when you reconnect.',
                      style: TextStyle(color: Rs.textSecondary, fontSize: 15),
                    ),
                    const SizedBox(height: Rs.s8),
                    SizedBox(
                      height: Rs.minTarget,
                      child: FilledButton(onPressed: onSignIn, child: const Text('Sign in')),
                    ),
                    const SizedBox(height: Rs.s3),
                    SizedBox(
                      height: Rs.minTarget,
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Rs.lime,
                          side: const BorderSide(color: Rs.outline),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Rs.rLg)),
                          textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                        ),
                        onPressed: onCreateAccount,
                        child: const Text('Create account'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}
