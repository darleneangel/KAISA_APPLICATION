import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/database_reconciler.dart';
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
  const LguSettingsPage({super.key, this.store});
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
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ColoredBox(
      color: theme.brightness == Brightness.light
          ? const Color(0xfff7f7fc)
          : colors.surface,
      child: LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth >= 820;
          return ListView(
            padding: EdgeInsets.all(wide ? 28 : 16),
            children: [
              Text(
                'KAISA / OPERATIONS / GOVERNANCE',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.primary,
                  fontWeight: FontWeight.w700,
                  letterSpacing: .7,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'Operations Settings',
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Manage your administrator profile, account security, notification preferences, and operational responsibilities.',
              ),
              const SizedBox(height: 26),
              _pair(
                _profilePanel(wide),
                _securityPanel(),
                wide: wide,
                leftFlex: 7,
                rightFlex: 5,
              ),
              const SizedBox(height: 22),
              if (_authorized)
                _pair(
                  _notificationPanel(),
                  _responsibilitiesPanel(),
                  wide: wide,
                )
              else
                _notificationPanel(),
            ],
          );
        },
      ),
    );
  }

  Widget _pair(
    Widget left,
    Widget right, {
    required bool wide,
    int leftFlex = 1,
    int rightFlex = 1,
  }) {
    if (!wide) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [left, const SizedBox(height: 16), right],
      );
    }
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(flex: leftFlex, child: left),
          const SizedBox(width: 18),
          Expanded(flex: rightFlex, child: right),
        ],
      ),
    );
  }

  void _accountSettings() => context.push('/lgu-admin/account-settings');

  Widget _profilePanel(bool wide) {
    final theme = Theme.of(context);
    final name = _name();
    final account = _profile;
    final initials = name == 'Not provided'
        ? ''
        : name
              .split(RegExp(r'\s+'))
              .take(2)
              .map((word) => word.characters.first.toUpperCase())
              .join();
    final signIn = account?.lastSignInAt;
    final identity = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 46,
          height: 46,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: const Color(0xffb8efd5),
            borderRadius: BorderRadius.circular(12),
          ),
          child: initials.isEmpty
              ? const Icon(Icons.person_outline, color: Color(0xff00492c))
              : Text(
                  initials,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: const Color(0xff00492c),
                    fontWeight: FontWeight.w700,
                  ),
                ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: theme.textTheme.titleLarge),
              Text(account?.email ?? 'Email not provided'),
            ],
          ),
        ),
      ],
    );
    final edit = OutlinedButton.icon(
      onPressed: _authorized ? _accountSettings : null,
      icon: const Icon(Icons.edit_outlined, size: 16),
      label: const Text('Edit Profile'),
    );
    return _SettingsPanel(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (wide)
              Row(
                children: [
                  Expanded(child: identity),
                  const SizedBox(width: 8),
                  edit,
                ],
              )
            else ...[
              identity,
              const SizedBox(height: 8),
              Align(alignment: Alignment.centerRight, child: edit),
            ],
            const Divider(height: 26),
            _pair(
              _field('Official email', account?.email ?? 'Unavailable'),
              _field(
                'Assigned role',
                _authorized ? 'Operations Administrator' : 'Unavailable',
              ),
              wide: wide,
            ),
            const SizedBox(height: 14),
            _pair(
              _field(
                'Last successful sign-in',
                signIn == null
                    ? 'Unavailable'
                    : ParticipationReport.manilaDateTime(signIn),
              ),
              _field('Account status', 'Unavailable'),
              wide: wide,
            ),
          ],
        ),
      ),
    );
  }

  Widget _field(String label, String value) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: Theme.of(context).textTheme.labelMedium),
      const SizedBox(height: 4),
      Text(value),
    ],
  );

  Widget _securityPanel() {
    final theme = Theme.of(context);
    return _SettingsPanel(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                _tileIcon(Icons.shield_outlined),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Account Security',
                        style: theme.textTheme.titleLarge,
                      ),
                      const Text('Authentication and session controls'),
                    ],
                  ),
                ),
              ],
            ),
            const Divider(height: 24),
            Container(
              padding: const EdgeInsets.all(13),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Password & Recovery',
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 4),
                  const Text('Manage your password and recovery options.'),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    onPressed: _authorized ? _accountSettings : null,
                    icon: const Icon(Icons.manage_accounts_outlined, size: 17),
                    label: const Text('Account Settings'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _notificationPanel() {
    final theme = Theme.of(context);
    final enabled =
        _authorized && !_loading && !_saving && _preferences != null;
    return _SettingsPanel(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                Text(
                  'Notification Preferences',
                  style: theme.textTheme.titleLarge,
                ),
                TextButton.icon(
                  onPressed: enabled ? _restore : null,
                  icon: const Icon(Icons.restart_alt, size: 17),
                  label: const Text('Restore Defaults'),
                ),
              ],
            ),
            const Text('Account preferences for operational alerts.'),
            const Divider(height: 24),
            if (_loading || _saving) const LinearProgressIndicator(),
            if (_saving) const Text('Saving preferences…'),
            if (_error case final error?)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  error,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
                trailing: TextButton(
                  onPressed: _loading || _saving ? null : _load,
                  child: const Text('Refresh'),
                ),
              ),
            for (final (index, entry) in _options.entries.indexed) ...[
              if (index > 0) const Divider(height: 1),
              if (_preferences case final preferences?)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: Icon(
                    const [
                      Icons.notifications_active_outlined,
                      Icons.event_available_outlined,
                      Icons.manage_accounts_outlined,
                    ][index],
                    color: theme.colorScheme.primary,
                  ),
                  title: Text(entry.value.$1),
                  subtitle: Text(entry.value.$2),
                  value: preferences[entry.key]!,
                  onChanged: enabled
                      ? (value) => _save({entry.key: value})
                      : null,
                )
              else
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(entry.value.$1),
                  subtitle: Text(entry.value.$2),
                ),
            ],
            const SizedBox(height: 8),
            Text(
              'Operations notification delivery is not configured.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  Widget _tileIcon(IconData icon) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: colors.primary.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Icon(icon, size: 19, color: colors.primary),
    );
  }

  Widget _responsibilitiesPanel() {
    final theme = Theme.of(context);
    return _SettingsPanel(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Administrator Responsibilities',
              style: theme.textTheme.titleLarge,
            ),
            const Text('What the Operations Administrator oversees'),
            const Divider(height: 24),
            for (final (label, description, icon) in const [
              (
                'Organization Monitoring',
                'Review accredited organizations and civic activity.',
                Icons.apartment,
              ),
              (
                'Event Management',
                'Monitor city-wide community events.',
                Icons.event_outlined,
              ),
              (
                'Participation Monitoring',
                'Track registrations and recorded attendance.',
                Icons.groups_outlined,
              ),
              (
                'Official Announcements',
                'Manage city-wide civic advisories.',
                Icons.campaign_outlined,
              ),
              (
                'Reports & Analytics',
                'Review and export operational reports.',
                Icons.insert_chart_outlined,
              ),
              (
                'Audit Logs',
                'Review recorded administrative activity.',
                Icons.history,
              ),
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: theme.colorScheme.outlineVariant),
                  ),
                  child: ListTile(
                    dense: true,
                    leading: _tileIcon(icon),
                    title: Text(label),
                    subtitle: Text(description),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SettingsPanel extends StatelessWidget {
  const _SettingsPanel({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    elevation: 0,
    color: Theme.of(context).colorScheme.surface,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
      side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
    ),
    child: child,
  );
}
