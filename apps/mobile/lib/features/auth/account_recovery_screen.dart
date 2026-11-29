/// Password recovery — `POST /auth/v1/recover {email}`.
///
/// GoTrue answers 200 even for unknown emails (anti-enumeration), so the
/// success panel is honest: the message was *accepted*, not that it arrived.
library;

import 'package:flutter/material.dart';

import '../../core/auth/auth.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import 'auth_widgets.dart';

class AccountRecoveryScreen extends StatefulWidget {
  const AccountRecoveryScreen({super.key, required this.auth, this.onBack});

  final AuthClient auth;
  final VoidCallback? onBack;

  @override
  State<AccountRecoveryScreen> createState() => _AccountRecoveryScreenState();
}

class _AccountRecoveryScreenState extends State<AccountRecoveryScreen> {
  final _email = TextEditingController();
  bool _busy = false;
  bool _sent = false;
  String? _serverError;
  String? _emailErr;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final emailErr = emailError(_email.text);
    if (emailErr != null) {
      setState(() => _emailErr = emailErr);
      return;
    }
    setState(() {
      _busy = true;
      _serverError = null;
      _emailErr = null;
    });
    try {
      await widget.auth.recover(_email.text.trim());
      if (mounted) setState(() => _sent = true);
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
        title: 'Reset password',
        subtitle: "We'll email you a reset link.",
        children: [
          if (_serverError != null) ...[
            AuthErrorBanner(message: _serverError!),
            const SizedBox(height: Rs.s3),
          ],
          if (_sent)
            RsCard(
              highlight: true,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Icon(Icons.mark_email_read_outlined, color: Rs.lime, size: 30),
                const SizedBox(height: Rs.s2),
                const Text('Check your inbox', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                const SizedBox(height: Rs.s1),
                Text(
                  'If an account exists for ${_email.text.trim()}, a reset link is on its way.',
                  style: const TextStyle(color: Rs.textSecondary),
                ),
                const SizedBox(height: Rs.s4),
                SizedBox(
                  height: Rs.minTarget,
                  child: FilledButton(onPressed: widget.onBack, child: const Text('Back to sign in')),
                ),
              ]),
            )
          else
            RsCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                AuthField(
                  label: 'Email',
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  error: _emailErr,
                  onSubmitted: (_) => _submit(),
                ),
                const SizedBox(height: Rs.s4),
                AuthSubmitButton(label: 'Send reset link', busy: _busy, onPressed: _submit),
              ]),
            ),
          const SizedBox(height: Rs.s3),
          TextButton.icon(
            onPressed: _busy ? null : widget.onBack,
            icon: const Icon(Icons.arrow_back, color: Rs.lime, size: 18),
            label: const Text('Back to sign in', style: TextStyle(color: Rs.lime)),
          ),
        ],
      );
}
