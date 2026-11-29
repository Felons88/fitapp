/// Settings — pushed as a full-screen route from the Profile tab (the shell
/// stays at five tabs).
///
/// Notification preferences are a full-replace resource: `GET` on open, `PUT`
/// on save with `If-Match: "<version>"`. A 409 surfaces the server's `current`
/// row ([ApiError.conflictCurrent]) and offers a "reload latest" path that
/// adopts it — version included — so the next save succeeds.
///
/// Account/sign-out is intentionally NOT duplicated here: the section links
/// back to the Profile tab, where the sign-out control lives.
library;

import 'package:flutter/material.dart';

import '../../core/api/repsense_api.dart';
import '../../core/auth/auth.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import 'settings_service.dart';

/// IANA area names (first path segment) per the tz database.
const _ianaAreas = {
  'Africa', 'America', 'Antarctica', 'Arctic', 'Asia', 'Atlantic',
  'Australia', 'Europe', 'Indian', 'Pacific', 'Etc',
};

/// Single-token zone names that exist in the tz database (`backward`,
/// `etcetera`, `northamerica` links). Abbreviations like `PST` or `IST` are
/// deliberately absent — they are not IANA ids.
const _ianaSingles = {
  'UTC', 'GMT', 'GMT0', 'GMT+0', 'GMT-0', 'UCT', 'Universal', 'Zulu',
  'Greenwich', 'CET', 'MET', 'EET', 'WET', 'EST', 'MST', 'HST',
  'EST5EDT', 'CST6CDT', 'MST7MDT', 'PST8PDT', 'AKST9AKDT',
  'Cuba', 'Egypt', 'Eire', 'GB', 'GB-Eire', 'Hongkong', 'Iceland', 'Iran',
  'Israel', 'Jamaica', 'Japan', 'Kwajalein', 'Libya', 'Navajo', 'NZ',
  'NZ-CHAT', 'Poland', 'Portugal', 'PRC', 'ROC', 'ROK', 'Singapore',
  'Turkey', 'W-SU', 'Factory',
};

/// Intl-free IANA sanity check: `Area/Name` with a real area prefix and no
/// spaces, or a known single-token zone. Best-effort — the server still
/// validates authoritatively via `Intl.DateTimeFormat` and 422s bad names.
bool isPlausibleIanaZone(String name) {
  if (name.isEmpty || name.length > 64 || name.contains(' ')) return false;
  if (_ianaSingles.contains(name)) return true;
  final slash = name.indexOf('/');
  if (slash <= 0 || slash == name.length - 1) return false;
  if (!_ianaAreas.contains(name.substring(0, slash))) return false;
  return RegExp(r'^[A-Za-z0-9_+\-./]+$').hasMatch(name.substring(slash + 1));
}

/// Device default for a fresh prefs row: the OS timezone name when it is a
/// plausible IANA id (e.g. `CET` on Linux, `Europe/Berlin` where reported) —
/// `UTC` otherwise (Windows reports display names like `Pacific Standard
/// Time`, which are not IANA ids).
String deviceTimezoneOrUtc() {
  final name = DateTime.now().timeZoneName.trim();
  return isPlausibleIanaZone(name) ? name : 'UTC';
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, this.service, this.auth});

  /// Null only when no [RepSenseApi] was wired; renders "not connected".
  final NotificationPrefsService? service;

  /// Optional — used to show the signed-in account in the Account section.
  final AuthClient? auth;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  NotificationPreferences? _prefs;
  String? _error;
  bool _loading = false;
  bool _saving = false;

  /// Server-authoritative row from a 409 — shown in the conflict banner and
  /// adopted by "Reload latest".
  NotificationPreferences? _conflict;

  late final TextEditingController _tzCtrl;
  String? _tzError;

  @override
  void initState() {
    super.initState();
    _tzCtrl = TextEditingController();
    _load();
  }

  @override
  void dispose() {
    _tzCtrl.dispose();
    super.dispose();
  }

  void _adopt(NotificationPreferences prefs) {
    _prefs = prefs;
    // A stored row (version > 0) keeps its server timezone; a fresh defaults
    // payload (version 0) seeds the device zone when it is IANA-plausible.
    _tzCtrl.text =
        prefs.version == 0 ? deviceTimezoneOrUtc() : prefs.timezone;
    _tzError = null;
    _conflict = null;
  }

  Future<void> _load() async {
    final service = widget.service;
    if (service == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final prefs = await service.fetchPreferences();
      if (!mounted) return;
      setState(() {
        _adopt(prefs);
        _loading = false;
      });
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  void _update(NotificationPreferences prefs) =>
      setState(() => _prefs = prefs);

  Future<void> _save() async {
    final service = widget.service;
    final prefs = _prefs;
    if (service == null || prefs == null) return;
    final tz = _tzCtrl.text.trim();
    if (!isPlausibleIanaZone(tz)) {
      setState(() => _tzError =
          'Use a valid IANA name (e.g. Europe/Berlin) or UTC.');
      return;
    }
    setState(() {
      _saving = true;
      _tzError = null;
    });
    try {
      final saved = await service
          .savePreferences(prefs.copy(timezone: tz));
      if (!mounted) return;
      setState(() => _adopt(saved));
      _toast('Preferences saved.');
    } on ApiError catch (e) {
      if (!mounted) return;
      if (e.status == 409 && e.conflictCurrent != null) {
        setState(() => _conflict =
            NotificationPreferences.fromJson(e.conflictCurrent!));
      } else {
        _toast(e.message);
      }
    } catch (e) {
      if (!mounted) return;
      _toast(e.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  TimeOfDay _parseHhmm(String v) {
    final p = v.split(':');
    return TimeOfDay(
        hour: int.tryParse(p.first) ?? 0,
        minute: p.length > 1 ? int.tryParse(p[1]) ?? 0 : 0);
  }

  String _fmt(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:'
      '${t.minute.toString().padLeft(2, '0')}';

  Future<void> _pickQuiet({required bool start}) async {
    final prefs = _prefs;
    final quiet = prefs?.quietHours;
    if (prefs == null || quiet == null) return;
    final picked = await showTimePicker(
      context: context,
      initialTime: _parseHhmm(start ? quiet.start : quiet.end),
    );
    if (picked == null) return;
    _update(prefs.copy(
        quietHours: () => QuietHours(
            start: start ? _fmt(picked) : quiet.start,
            end: start ? quiet.end : _fmt(picked))));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(backgroundColor: Rs.bg, title: const Text('Settings')),
      body: _body(),
    );
  }

  Widget _body() {
    if (widget.service == null) {
      return const SafeArea(
        child: Center(
          child: RsUnavailable(
            icon: Icons.cloud_off_outlined,
            title: 'Settings not connected',
            subtitle: 'No API client is configured for this session.',
          ),
        ),
      );
    }
    if (_loading && _prefs == null) {
      return const SafeArea(child: RsLoading(label: 'Loading settings'));
    }
    if (_error != null && _prefs == null) {
      return SafeArea(child: RsErrorView(message: _error!, onRetry: _load));
    }
    final prefs = _prefs;
    if (prefs == null) return const SizedBox.shrink();

    return SafeArea(
      child: Column(children: [
        // Pinned outside the scroll view so a stale-write conflict stays
        // visible until resolved.
        if (_conflict != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(Rs.s4, Rs.s4, Rs.s4, 0),
            child: _ConflictBanner(
              onReload: () => setState(() {
                _adopt(_conflict!);
              }),
            ),
          ),
        Expanded(
          child: ListView(padding: const EdgeInsets.all(Rs.s4), children: [
        const _SectionTitle('Notifications'),
        RsCard(
          semanticLabel: 'Push notifications master switch',
          child: SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Push notifications',
                style: TextStyle(fontWeight: FontWeight.w700)),
            subtitle: const Text('Master switch for all categories',
                style: TextStyle(
                    color: Rs.textSecondary, fontSize: 12)),
            value: prefs.pushEnabled,
            onChanged: (v) =>
                _update(prefs.copy(pushEnabled: v)),
          ),
        ),
        const SizedBox(height: Rs.s3),
        RsCard(
          semanticLabel: 'Notification categories',
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (key, label) in kNotificationCategories)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(label),
                    value: prefs.categories[key] ?? true,
                    onChanged: prefs.pushEnabled
                        ? (v) => _update(prefs.copy(
                            categories: {
                              ...prefs.categories,
                              key: v,
                            }))
                        : null,
                  ),
              ]),
        ),
        const SizedBox(height: Rs.s4),
        const _SectionTitle('Quiet hours'),
        RsCard(
          semanticLabel: 'Quiet hours',
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Quiet hours',
                      style:
                          TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text(
                      'Hold non-urgent notifications overnight',
                      style: TextStyle(
                          color: Rs.textSecondary, fontSize: 12)),
                  value: prefs.quietHours != null,
                  onChanged: prefs.pushEnabled
                      ? (on) => _update(prefs.copy(
                          quietHours: () => on
                              ? const QuietHours(
                                  start: '22:00', end: '07:00')
                              : null))
                      : null,
                ),
                if (prefs.quietHours != null)
                  Row(children: [
                    Expanded(
                      child: _TimeField(
                        label: 'Start',
                        value: prefs.quietHours!.start,
                        onTap: () => _pickQuiet(start: true),
                      ),
                    ),
                    const SizedBox(width: Rs.s3),
                    Expanded(
                      child: _TimeField(
                        label: 'End',
                        value: prefs.quietHours!.end,
                        onTap: () => _pickQuiet(start: false),
                      ),
                    ),
                  ]),
              ]),
        ),
        const SizedBox(height: Rs.s4),
        const _SectionTitle('Timezone'),
        RsCard(
          semanticLabel: 'Timezone',
          child: Semantics(
            label: 'IANA timezone',
            textField: true,
            child: TextField(
              controller: _tzCtrl,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: 'Timezone (IANA name)',
                hintText: 'e.g. Europe/Berlin or UTC',
                errorText: _tzError,
                filled: true,
                fillColor: Rs.surfaceLow,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(Rs.rLg),
                  borderSide: const BorderSide(color: Rs.outline),
                ),
              ),
              onChanged: (_) => setState(() => _tzError = null),
            ),
          ),
        ),
        const SizedBox(height: Rs.s4),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _saving ? null : _save,
            icon: _saving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Rs.onLime))
                : const Icon(Icons.save_outlined),
            label: Text(_saving ? 'Saving…' : 'Save preferences'),
          ),
        ),
        const SizedBox(height: Rs.s4),
        const RsUnavailable(
          icon: Icons.phonelink_ring_outlined,
          title: 'Push device registration',
          subtitle:
              'The registration endpoint is live, but no FCM token provider is wired in this build yet.',
        ),
        const SizedBox(height: Rs.s4),
        const _SectionTitle('Account'),
        RsCard(
          semanticLabel: 'Account settings link',
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  const Icon(Icons.account_circle_outlined,
                      color: Rs.lime, size: 26),
                  const SizedBox(width: Rs.s2),
                  Expanded(
                    child: Text(
                        widget.auth?.session?.user?.email ??
                            'Signed in',
                        style: const TextStyle(
                            fontWeight: FontWeight.w700)),
                  ),
                ]),
                const SizedBox(height: Rs.s2),
                const Text('Sign-in and sign-out live on the Profile tab.',
                    style: TextStyle(
                        color: Rs.textSecondary, fontSize: 12)),
                const SizedBox(height: Rs.s3),
                SizedBox(
                  width: double.infinity,
                  height: Rs.minTarget,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Rs.text,
                      side: const BorderSide(color: Rs.outline),
                      shape: RoundedRectangleBorder(
                          borderRadius:
                              BorderRadius.circular(Rs.rLg)),
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.person_outline),
                    label: const Text('Back to Profile'),
                  ),
                ),
              ]),
        ),
        const SizedBox(height: Rs.s6),
          ]),
        ),
      ]),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: Rs.s2),
        child: Text(text,
            style:
                const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
      );
}

/// 409 surface: adopt the server's `current` (including its newer version) so
/// a re-save sends a matching `If-Match`.
class _ConflictBanner extends StatelessWidget {
  const _ConflictBanner({required this.onReload});
  final VoidCallback onReload;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Preferences changed elsewhere',
      container: true,
      child: Container(
        padding: const EdgeInsets.all(Rs.s4),
        decoration: BoxDecoration(
          color: Rs.surfaceLow,
          borderRadius: BorderRadius.circular(Rs.rLg),
          border: Border.all(color: Rs.danger),
        ),
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(children: [
                Icon(Icons.sync_problem, color: Rs.danger),
                SizedBox(width: Rs.s2),
                Expanded(
                  child: Text('Changed elsewhere',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                ),
              ]),
              const SizedBox(height: Rs.s2),
              const Text(
                  'These preferences were updated on another device since you opened this page. Reload the latest values to keep editing.',
                  style: TextStyle(
                      color: Rs.textSecondary, fontSize: 12)),
              const SizedBox(height: Rs.s3),
              SizedBox(
                width: double.infinity,
                height: Rs.minTarget,
                child: FilledButton.icon(
                  onPressed: onReload,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Reload latest'),
                ),
              ),
            ]),
      ),
    );
  }
}

class _TimeField extends StatelessWidget {
  const _TimeField(
      {required this.label, required this.value, required this.onTap});

  final String label;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '$label time, $value',
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(Rs.rLg),
        onTap: onTap,
        child: Container(
          height: Rs.minTarget,
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: Rs.s3),
          decoration: BoxDecoration(
            color: Rs.surfaceLow,
            borderRadius: BorderRadius.circular(Rs.rLg),
            border: Border.all(color: Rs.outline),
          ),
          child: Row(children: [
            Expanded(
              child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label,
                        style: const TextStyle(
                            color: Rs.textSecondary, fontSize: 11)),
                    Text(value,
                        style: const TextStyle(
                            fontWeight: FontWeight.w700)),
                  ]),
            ),
            const Icon(Icons.schedule,
                color: Rs.textSecondary, size: 18),
          ]),
        ),
      ),
    );
  }
}
