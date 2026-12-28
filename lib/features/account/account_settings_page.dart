import '../lgu_admin/shared/admin_settings_references.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme/kaisa_responsive_layout.dart';
import '../../core/theme/kaisa_theme_controller.dart';
import 'appearance_mode_picker.dart';

class AccountSettingsPage extends StatefulWidget {
  const AccountSettingsPage({super.key, this.residentNotifications = false});

  final bool residentNotifications;

  @override
  State<AccountSettingsPage> createState() => _AccountSettingsPageState();
}

class _AccountSettingsPageState extends State<AccountSettingsPage> {
  static const _preferences = [
    (
      'organization_email',
      'Organization updates',
      'Receive email when a followed organization publishes an eligible announcement or event.',
    ),
    (
      'event_reminders',
      'Event reminders',
      'Get an in-app reminder within 24 hours of an upcoming event you registered for.',
    ),
    (
      'account_updates',
      'Account updates',
      'Get optional in-app notices when your resident profile changes. Security and verification messages are sent when needed.',
    ),
  ];
  final _db = Supabase.instance.client;
  Map<String, dynamic> _values = {};
  bool _loading = true;
  bool _saving = false;
  bool _failed = false;
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final id = _db.auth.currentUser?.id;
      if (id == null) throw StateError('No active account');
      final row = await _db
          .from('kaisa_user_preferences')
          .select()
          .eq('user_id', id)
          .maybeSingle()
          .timeout(const Duration(seconds: 12));
      if (!mounted || _db.auth.currentUser?.id != id) return;
      setState(() {
        _values = row ?? {};
        _dirty = false;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save() async {
    final id = _db.auth.currentUser?.id;
    if (id == null || _saving) return;
    setState(() => _saving = true);
    try {
      await _db
          .from('kaisa_user_preferences')
          .upsert({
            'user_id': id,
            for (final (key, _, _) in _preferences) key: _values[key] == true,
          })
          .timeout(const Duration(seconds: 12));
      if (!mounted || _db.auth.currentUser?.id != id) return;
      setState(() => _dirty = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Settings saved.')));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Could not save notification preferences. Try again.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _notifications() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_failed) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Notification preferences could not be loaded.'),
          TextButton(onPressed: _load, child: const Text('Try again')),
        ],
      );
    }
    return Column(
      children: [
        const ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('Issued certificates'),
          subtitle: Text(
            'KAISA sends an in-app notice and emails your verified address when a certificate is issued.',
          ),
        ),
        const Divider(),
        for (final (key, label, description) in _preferences) ...[
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(label),
            subtitle: Text(description),
            value: _values[key] == true,
            onChanged: _saving
                ? null
                : (value) => setState(() {
                    _values[key] = value;
                    _dirty = true;
                  }),
          ),
          const Divider(),
        ],
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: FilledButton(
            onPressed: _dirty && !_saving ? _save : null,
            child: Text(_saving ? 'Saving…' : 'Save changes'),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: widget.residentNotifications ? 2 : 1,
    child: KaisaAdaptiveContent(
      maxWidth: 850,
      verticalPadding: 22,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Settings', style: Theme.of(context).textTheme.headlineLarge),
          const SizedBox(height: 8),
          Text(
            widget.residentNotifications
                ? 'Manage how you hear from KAISA and how the portal looks.'
                : 'Manage how your KAISA workspace looks.',
          ),
          const SizedBox(height: 20),
          TabBar(
            tabs: [
              if (widget.residentNotifications)
                const Tab(text: 'Notifications'),
              const Tab(text: 'Appearance'),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: TabBarView(
              children: [
                if (widget.residentNotifications)
                  SingleChildScrollView(child: _notifications()),
                SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const AccountAppearanceSettings(),
                      if (!widget.residentNotifications) ...[
                        const SizedBox(height: 20),
                        const AdminSettingsReferences(),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class AccountAppearanceSettings extends StatefulWidget {
  const AccountAppearanceSettings({super.key});

  @override
  State<AccountAppearanceSettings> createState() =>
      _AccountAppearanceSettingsState();
}

class _AccountAppearanceSettingsState extends State<AccountAppearanceSettings> {
  final _theme = KaisaThemeController.instance;
  bool _saving = false;

  Future<void> _selectAppearance(ThemeMode mode) async {
    if (_saving) return;
    setState(() => _saving = true);
    final client = Supabase.instance.client;
    final id = client.auth.currentUser?.id;
    try {
      await _theme.change(mode);
      if (id == null || client.auth.currentUser?.id != id) return;
      await client
          .from('kaisa_user_preferences')
          .upsert({'user_id': id, 'theme_mode': mode.name})
          .timeout(const Duration(seconds: 12));
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Settings saved.')));
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not sync appearance. Your choice is saved on this device.',
            ),
          ),
        );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<ThemeMode>(
    valueListenable: _theme.mode,
    builder: (context, selected, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Color theme', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        const Text(
          'Choose a theme, or use System Default to follow your device.',
        ),
        const SizedBox(height: 20),
        AppearanceModePicker(
          selected: selected,
          onSelected: _saving ? null : _selectAppearance,
        ),
      ],
    ),
  );
}
