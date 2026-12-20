import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/database_reconciler.dart';
import '../shared/lgu_settings_layout.dart';
import '../shared/lgu_settings_sections.dart';
import 'operations_participation_model.dart';

const _options = {
  'general': ('Administrative Updates', 'Official operational updates.'),
  'events': ('Event Activity', 'Event reminders and monitoring updates.'),
  'assignments': (
    'Organization Assignment Changes',
    'Organization and representative updates.',
  ),
};

class OperationsSettingsStore {
  const OperationsSettingsStore();

  Future<User?> profile() async =>
      (await Supabase.instance.client.auth.getUser().timeout(
        const Duration(seconds: 15),
      )).user;

  Future<Map<String, bool>> preferences([
    Map<String, bool> changes = const {},
  ]) async {
    final client = Supabase.instance.client;
    final account = client.auth.currentUser?.id;
    if (account == null) throw StateError('Sign-in required.');
    final result = await client
        .rpc<Map<String, dynamic>>(
          'kaisa_operations_settings',
          params: {
            for (final entry in changes.entries) 'p_${entry.key}': entry.value,
          },
        )
        .timeout(const Duration(seconds: 15));
    if (client.auth.currentUser?.id != account)
      throw StateError('Session changed.');
    return {for (final key in _options.keys) key: result[key] as bool};
  }
}

class LguSettingsPage extends StatefulWidget {
  const LguSettingsPage({super.key, this.store, this.unified = false});
  final bool unified;
  final OperationsSettingsStore? store;
  @override
  State<LguSettingsPage> createState() => _LguSettingsPageState();
}

class _LguSettingsPageState extends State<LguSettingsPage> {
  late final _store = widget.store ?? const OperationsSettingsStore();
  DatabaseReconciler? _sync;
  User? _profile;
  Map<String, bool>? _preferences;
  bool _loading = false, _saving = false;
  String? _error;

  bool get _authorized =>
      _profile?.appMetadata['is_super_admin'] == true &&
      _profile?.appMetadata['kaisa_lgu_role'] == 'lgu_operations_admin';

  @override
  void initState() {
    super.initState();
    _load();
    if (widget.store == null) {
      _sync = DatabaseReconciler(
        client: Supabase.instance.client,
        tables: const {},
        refresh: _load,
        visible: () => mounted && (ModalRoute.isCurrentOf(context) ?? false),
      );
    }
  }

  @override
  void dispose() {
    _sync?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_loading || _saving) return;
    setState(() => _loading = true);
    try {
      final profile = await _store.profile();
      if (!mounted) return;
      setState(() {
        if (profile?.id != _profile?.id) _preferences = null;
        _profile = profile;
      });
      if (!_authorized) {
        setState(() {
          _preferences = null;
          _error = 'Operations Administrator access is required.';
        });
        return;
      }
      final values = await _store.preferences();
      if (mounted)
        setState(() {
          _preferences = values;
          _error = null;
        });
    } catch (error) {
      if (mounted) {
        setState(() {
          _preferences = null;
          _error = error is PostgrestException && error.code == 'PGRST202'
              ? 'Account preferences are unavailable until the database update is deployed.'
              : 'Could not load account settings. Try refreshing.';
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save(Map<String, bool> changes) async {
    if (_saving || _loading || !_authorized || _preferences == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final values = await _store.preferences(changes);
      if (!mounted) return;
      setState(() => _preferences = values);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Preferences saved.')));
    } catch (_) {
      if (mounted)
        setState(
          () => _error =
              'Could not confirm the save. Refresh to check your saved preferences.',
        );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _restore() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Restore defaults?'),
        content: const Text(
          'All three preferences will be enabled for this account.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Restore'),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) {
      await _save({for (final key in _options.keys) key: true});
    }
  }

  String _name() {
    for (final key in ['full_name', 'display_name', 'name']) {
      final value = _profile?.userMetadata?[key];
      if (value is String && value.trim().isNotEmpty) return value.trim();
    }
    return 'Not provided';
  }

  @override
  Widget build(BuildContext context) {
    return LguSettingsLayout(
      eyebrow: 'KAISA / OPERATIONS / GOVERNANCE',
      title: 'Operations Settings',
      description:
          'Manage your administrator profile, account security, notification preferences, and operational responsibilities.',
      sections: [
        if (_authorized) ...[
          _profileSection(),
          _securitySection(),
          _notificationSection(),
          _responsibilitiesSection(),
        ] else if (_loading)
          const Center(child: CircularProgressIndicator())
        else
          _errorRow(),
      ],
    );
  }

  void _passwordRecovery() => context.push('/forgot-password');

  Widget _profileSection() {
    final account = _profile!;
    final name = _name();
    final initials = name == 'Not provided'
        ? ''
        : name
              .split(RegExp(r'\s+'))
              .take(2)
              .map((word) => word.characters.first.toUpperCase())
              .join();
    final colors = lguSettingsColors(context);
    final signIn = account.lastSignInAt;
    return LguSettingsSection(
      title: 'Administrator Profile',
      description: 'Account identity and read-only role assignment',
      child: LguSettingsInset(
        child: LguSettingsGrid(
          children: [
            LguSettingsField(
              label: 'Full name',
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 16,
                    backgroundColor: colors.primaryContainer,
                    foregroundColor: colors.onPrimaryContainer,
                    child: initials.isEmpty
                        ? const Icon(Icons.person_outline, size: 18)
                        : Text(initials),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      name,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
            LguSettingsField(
              label: 'Official email',
              child: Text(account.email ?? 'Unavailable'),
            ),
            const LguSettingsField(
              label: 'Assigned role (read-only)',
              child: Text(
                'Operations Administrator',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            LguSettingsField(
              label: 'Last successful sign-in',
              child: Text(
                signIn == null
                    ? 'Unavailable'
                    : ParticipationReport.manilaDateTime(signIn),
              ),
            ),
            const LguSettingsField(
              label: 'Account status',
              child: Text('Unavailable'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _securitySection() => LguSettingsSection(
    title: 'Account Security',
    description: 'Password and account recovery',
    child: LguSettingsActionRow(
      title: 'Password & Recovery',
      subtitle: 'Manage your password and recovery options.',
      action: OutlinedButton.icon(
        onPressed: _authorized ? _passwordRecovery : null,
        style: lguSettingsButtonStyle(context),
        icon: const Icon(Icons.mail_outline_rounded, size: 16),
        label: const Text('Password Recovery'),
      ),
    ),
  );

  Widget _errorRow() => Wrap(
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 12,
    runSpacing: 10,
    children: [
      Text(
        _error ?? 'Could not load account settings.',
        style: TextStyle(color: lguSettingsColors(context).error),
      ),
      OutlinedButton(
        onPressed: _loading || _saving ? null : _load,
        style: lguSettingsButtonStyle(context),
        child: const Text('Refresh'),
      ),
    ],
  );

  Widget _notificationSection() {
    final colors = lguSettingsColors(context);
    final enabled =
        _authorized && !_loading && !_saving && _preferences != null;
    return LguSettingsSection(
      title: 'Notification Preferences',
      description: 'Account preferences for operational alerts.',
      action: OutlinedButton(
        onPressed: enabled ? _restore : null,
        style: lguSettingsButtonStyle(context),
        child: const Text('Restore Defaults'),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_loading || _saving) const LinearProgressIndicator(),
          if (_saving) const Text('Saving preferences…'),
          if (_error != null) ...[_errorRow(), const SizedBox(height: 8)],
          LguSettingsInset(
            filled: false,
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (final (index, entry) in _options.entries.indexed) ...[
                  if (index > 0) const LguSettingsDivider(),
                  LguSettingsPreference(
                    key: ValueKey('operations-pref-${entry.key}'),
                    title: entry.value.$1,
                    subtitle: entry.value.$2,
                    value: _preferences?[entry.key],
                    onChanged: enabled
                        ? (value) => _save({entry.key: value})
                        : null,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Operations notification delivery is not configured.',
            style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _responsibilitiesSection() => const LguSettingsSection(
    title: 'Administrator Responsibilities',
    description: 'What the Operations Administrator oversees',
    spacing: 14,
    child: LguSettingsGrid(
      spacing: 10,
      runSpacing: 10,
      children: [
        LguSettingsResponsibility(
          title: 'Organization Monitoring',
          description: 'Review accredited organizations and civic activity.',
          icon: Icons.apartment,
        ),
        LguSettingsResponsibility(
          title: 'Event Management',
          description: 'Monitor city-wide community events.',
          icon: Icons.event_outlined,
        ),
        LguSettingsResponsibility(
          title: 'Participation Monitoring',
          description: 'Track registrations and recorded attendance.',
          icon: Icons.groups_outlined,
        ),
        LguSettingsResponsibility(
          title: 'Official Announcements',
          description: 'Manage city-wide civic advisories.',
          icon: Icons.campaign_outlined,
        ),
        LguSettingsResponsibility(
          title: 'Reports & Analytics',
          description: 'Review and export operational reports.',
          icon: Icons.insert_chart_outlined,
        ),
        LguSettingsResponsibility(
          title: 'Audit Logs',
          description: 'Review recorded administrative activity.',
          icon: Icons.history,
        ),
      ],
    ),
  );
}
