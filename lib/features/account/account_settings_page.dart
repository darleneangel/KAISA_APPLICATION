import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/kaisa_responsive_layout.dart';
import '../../core/theme/kaisa_theme_controller.dart';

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
  final _theme = KaisaThemeController.instance;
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
          .maybeSingle();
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

  Future<void> _save({bool notifications = false}) async {
    final id = _db.auth.currentUser?.id;
    if (id == null || _saving) return;
    setState(() => _saving = true);
    try {
      await _db.from('kaisa_user_preferences').upsert({
        'user_id': id,
        if (notifications)
          for (final (key, _, _) in _preferences) key: _values[key] == true,
        if (!notifications) 'theme_mode': _theme.mode.value.name,
      });
      if (!mounted) return;
      if (notifications) setState(() => _dirty = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Settings saved.')));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not save account settings. Your device appearance is saved locally.',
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
            onPressed: _dirty && !_saving
                ? () => _save(notifications: true)
                : null,
            child: Text(_saving ? 'Saving…' : 'Save changes'),
          ),
        ),
      ],
    );
  }

  Widget _themeSwatch(ThemeData theme) => Container(
    width: 26,
    height: 17,
    decoration: BoxDecoration(
      color: theme.scaffoldBackgroundColor,
      border: Border.all(color: theme.colorScheme.outline),
      borderRadius: BorderRadius.circular(4),
    ),
    alignment: AlignmentDirectional.centerStart,
    padding: const EdgeInsetsDirectional.only(start: 3),
    child: Container(width: 7, height: 7, color: theme.colorScheme.primary),
  );

  Widget _appearance() => ValueListenableBuilder<ThemeMode>(
    valueListenable: _theme.mode,
    builder: (context, selected, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Color theme', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        const Text('Choose how KAISA looks on this device.'),
        const SizedBox(height: 20),
        Wrap(
          spacing: 14,
          runSpacing: 14,
          children: [
            for (final (mode, label, icon) in const [
              (ThemeMode.light, 'Light', Icons.light_mode_outlined),
              (ThemeMode.dark, 'Dark', Icons.dark_mode_outlined),
              (ThemeMode.system, 'System Default', Icons.settings_brightness),
            ])
              ChoiceChip(
                selected: selected == mode,
                avatar: Icon(icon),
                label: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 8,
                  children: [
                    Text(label),
                    if (mode != ThemeMode.dark)
                      _themeSwatch(AppTheme.lightTheme),
                    if (mode != ThemeMode.light)
                      _themeSwatch(AppTheme.darkTheme),
                  ],
                ),
                onSelected: _saving
                    ? null
                    : (active) async {
                        if (!active) return;
                        await _theme.change(mode);
                        if (mounted) await _save();
                      },
              ),
          ],
        ),
      ],
    ),
  );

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
                SingleChildScrollView(child: _appearance()),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
