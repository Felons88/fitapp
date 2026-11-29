/// Shared building blocks for the auth flow: field validators plus widgets
/// styled with the RepSense design tokens (dark charcoal, lime accents,
/// rounded cards).
library;

import 'package:flutter/material.dart';

import '../../design/tokens.dart';
import '../../design/widgets.dart';

final _emailRe = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

bool isValidEmail(String value) => _emailRe.hasMatch(value.trim());

/// `null` when valid, else the user-facing error string.
String? emailError(String value) {
  final v = value.trim();
  if (v.isEmpty) return 'Enter your email.';
  if (!isValidEmail(v)) return 'Enter a valid email address.';
  return null;
}

/// `null` when valid, else the user-facing error string. GoTrue requires a
/// minimum password length (6 locally); we validate before hitting the wire.
String? passwordError(String value, {int min = 6}) {
  if (value.isEmpty) return 'Enter your password.';
  if (value.length < min) {
    return 'Password must be at least $min characters.';
  }
  return null;
}

/// Centered, scrollable auth layout: brand up top, a rounded [RsCard] for the
/// form, constrained width so it still reads well on tablets.
class AuthScaffold extends StatelessWidget {
  const AuthScaffold({super.key, required this.title, required this.subtitle, required this.children});

  final String title;
  final String subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              padding: const EdgeInsets.all(Rs.s4),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight - Rs.s8),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const RsLogo(),
                        const SizedBox(height: Rs.s8),
                        Text(title, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800)),
                        const SizedBox(height: Rs.s2),
                        Text(subtitle, style: const TextStyle(color: Rs.textSecondary)),
                        const SizedBox(height: Rs.s5),
                        ...children,
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}

/// Labeled input styled to the tokens: filled surface, rounded corners, lime
/// focus ring, danger error text. A form label + Semantics on every field.
class AuthField extends StatelessWidget {
  const AuthField({
    super.key,
    required this.label,
    required this.controller,
    this.keyboardType,
    this.obscure = false,
    this.error,
    this.onSubmitted,
  });

  final String label;
  final TextEditingController controller;
  final TextInputType? keyboardType;
  final bool obscure;
  final String? error;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(Rs.rMd),
      borderSide: const BorderSide(color: Rs.outline),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: const TextStyle(color: Rs.textSecondary, fontSize: 13, fontWeight: FontWeight.w600)),
        const SizedBox(height: Rs.s1),
        Semantics(
          label: label,
          textField: true,
          child: TextField(
            controller: controller,
            keyboardType: keyboardType,
            obscureText: obscure,
            autocorrect: false,
            enableSuggestions: !obscure,
            onSubmitted: onSubmitted,
            style: const TextStyle(color: Rs.text),
            cursorColor: Rs.lime,
            decoration: InputDecoration(
              filled: true,
              fillColor: Rs.surfaceLow,
              border: border,
              enabledBorder: border,
              focusedBorder: border.copyWith(borderSide: const BorderSide(color: Rs.lime, width: 1.5)),
              errorBorder: border.copyWith(borderSide: const BorderSide(color: Rs.danger)),
              focusedErrorBorder: border.copyWith(borderSide: const BorderSide(color: Rs.danger, width: 1.5)),
              errorText: error,
              errorStyle: const TextStyle(color: Rs.danger),
              contentPadding: const EdgeInsets.symmetric(horizontal: Rs.s4, vertical: Rs.s3),
            ),
          ),
        ),
      ],
    );
  }
}

/// Server-failure banner (danger outline, error icon) rendered above a form.
class AuthErrorBanner extends StatelessWidget {
  const AuthErrorBanner({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(Rs.s3),
        decoration: BoxDecoration(
          color: Rs.danger.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(Rs.rMd),
          border: Border.all(color: Rs.danger),
        ),
        child: Row(children: [
          const Icon(Icons.error_outline, color: Rs.danger, size: 20),
          const SizedBox(width: Rs.s2),
          Expanded(child: Text(message, style: const TextStyle(color: Rs.danger))),
        ]),
      );
}

/// Primary action for auth forms: lime filled button that swaps to a spinner
/// and disables while [busy].
class AuthSubmitButton extends StatelessWidget {
  const AuthSubmitButton({super.key, required this.label, required this.onPressed, this.busy = false});

  final String label;
  final VoidCallback onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: Rs.minTarget,
        child: FilledButton(
          onPressed: busy ? null : onPressed,
          child: busy
              ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Rs.onLime))
              : Text(label),
        ),
      );
}
