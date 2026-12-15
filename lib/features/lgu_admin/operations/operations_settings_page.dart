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
    final enabled =
        _authorized && !_loading && !_saving && _preferences != null;
    final account = _profile;
    return ColoredBox(
      color: theme.brightness == Brightness.light
          ? const Color(0xfff6f6fc)
          : colors.surface,
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(
            'KAISA / LGU ADMINISTRATION / SETTINGS',
            style: theme.textTheme.labelMedium,
          ),
          const SizedBox(height: 6),
          Text(
            'Operations Settings',
            style: theme.textTheme.headlineMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const Text(
            'Review your account, notification preferences, and assigned responsibilities.',
          ),
          const Divider(height: 30),
          Text('Administrator Profile', style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          _SettingsPanel(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.person_outline, color: colors.primary),
                    title: Text(_name(), style: theme.textTheme.titleMedium),
                    subtitle: Text(account?.email ?? 'Email not provided'),
                  ),
                  const Divider(),
                  LayoutBuilder(
                    builder: (context, box) {
                      final width = box.maxWidth >= 580
                          ? (box.maxWidth - 24) / 3
                          : box.maxWidth;
                      return Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          for (final (label, value) in [
                            (
                              'Assigned role',
                              _authorized
                                  ? 'Operations Administrator'
                                  : 'Unavailable',
                            ),
                            ('Account status', 'Unavailable'),
                            (
                              'Last successful sign-in',
                              account?.lastSignInAt == null
                                  ? 'Unavailable'
                                  : ParticipationReport.manilaDateTime(
                                      account!.lastSignInAt,
                                    ),
                            ),
                          ])
                            SizedBox(
                              width: width,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    label,
                                    style: theme.textTheme.labelMedium,
                                  ),
                                  const SizedBox(height: 3),
                                  Text(value),
                                ],
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerRight,
                    child: OutlinedButton.icon(
                      onPressed: _authorized
                          ? () => context.push('/lgu-admin/account-settings')
                          : null,
                      icon: const Icon(
                        Icons.manage_accounts_outlined,
                        size: 18,
                      ),
                      label: const Text('Account Settings'),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 22),
          Text('Notification Preferences', style: theme.textTheme.titleLarge),
          const Text(
            'Saved to your account. Operations notification delivery is not configured.',
          ),
          const SizedBox(height: 8),
          if (_loading || _saving) const LinearProgressIndicator(),
          if (_saving) const Text('Saving preferences…'),
          if (_error case final error?)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(error, style: TextStyle(color: colors.error)),
              trailing: TextButton(
                onPressed: _loading || _saving ? null : () => _load(),
                child: const Text('Refresh'),
              ),
            ),
          if (_preferences != null) ...[
            _SettingsPanel(
              child: Column(
                children: [
                  for (final (index, entry) in _options.entries.indexed) ...[
                    if (index > 0) const Divider(height: 1),
                    SwitchListTile(
                      title: Text(entry.value.$1),
                      subtitle: Text(entry.value.$2),
                      value: _preferences![entry.key]!,
                      onChanged: enabled
                          ? (value) => _save({entry.key: value})
                          : null,
                    ),
                  ],
                ],
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: enabled ? _restore : null,
                child: const Text('Restore Defaults'),
              ),
            ),
          ],
          if (_authorized) ...[
            const SizedBox(height: 18),
            Text(
              'Administrator Responsibilities',
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            _SettingsPanel(
              child: Column(
                children: [
                  for (final (index, label) in const [
                    'Organization Monitoring',
                    'Event Management',
                    'Participation Monitoring',
                    'Official Announcements',
                    'Reports & Analytics',
                    'Audit Logs',
                  ].indexed) ...[
                    if (index > 0) const Divider(height: 1),
                    ListTile(
                      dense: true,
                      leading: const Icon(Icons.check_circle_outline, size: 18),
                      title: Text(label),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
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
