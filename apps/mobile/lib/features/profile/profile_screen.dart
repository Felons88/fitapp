/// Profile tab: shows the signed-in account and provides the sign-out
/// affordance. With no [AuthClient] wired (widget tests) it degrades to an
/// honest unavailable state.
library;

import 'package:flutter/material.dart';

import '../../core/auth/auth.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import '../settings/settings_screen.dart';
import '../settings/settings_service.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, this.auth, this.prefs});

  final AuthClient? auth;

  /// Feeds the pushed Settings route; null when no API client is wired.
  final NotificationPrefsService? prefs;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  bool _busy = false;

  Future<void> _signOut() async {
    final auth = widget.auth;
    if (auth == null) return;
    setState(() => _busy = true);
    try {
      await auth.signOut();
      // AuthState flips to signedOut; the gate swaps back to the auth flow.
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = widget.auth;
    return SafeArea(
      child: ListView(padding: const EdgeInsets.all(Rs.s4), children: [
        const RsLogo(),
        const SizedBox(height: Rs.s6),
        const Text('Profile', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800)),
        const SizedBox(height: Rs.s4),
        if (auth == null)
          const RsUnavailable(
              icon: Icons.person_outline,
              title: 'Account',
              subtitle: 'Sign-in is not wired in this build.')
        else ...[
          RsCard(
            semanticLabel: 'Signed in as ${auth.session?.user?.email ?? 'unknown account'}',
            child: Row(children: [
              const Icon(Icons.account_circle_outlined, color: Rs.lime, size: 28),
              const SizedBox(width: Rs.s3),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Account', style: TextStyle(color: Rs.textSecondary, fontSize: 12)),
                  Text(auth.session?.user?.email ?? 'Signed in',
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                ]),
              ),
            ]),
          ),
          const SizedBox(height: Rs.s3),
          SizedBox(
            height: Rs.minTarget,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: Rs.danger,
                side: const BorderSide(color: Rs.outline),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Rs.rLg)),
                textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
              ),
              onPressed: _busy ? null : _signOut,
              icon: _busy
                  ? const SizedBox(
                      width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5, color: Rs.danger))
                  : const Icon(Icons.logout),
              label: const Text('Sign out'),
            ),
          ),
        ],
        // Settings rides a pushed route — the shell stays at five tabs. It's
        // API-gated (not auth-gated) so it also shows in bare test shells.
        if (widget.prefs != null) ...[
          const SizedBox(height: Rs.s3),
          SizedBox(
            height: Rs.minTarget,
            width: double.infinity,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: Rs.text,
                side: const BorderSide(color: Rs.outline),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Rs.rLg)),
                textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
              ),
              onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                      builder: (_) => SettingsScreen(
                          service: widget.prefs, auth: widget.auth))),
              icon: const Icon(Icons.settings_outlined),
              label: const Text('Settings'),
            ),
          ),
        ],
      ]),
    );
  }
}
