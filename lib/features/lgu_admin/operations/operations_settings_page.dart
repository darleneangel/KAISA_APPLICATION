import '../shared/admin_settings_references.dart';
import 'package:flutter/material.dart';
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
  bool _loading = false;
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
    if (_loading) return;
    setState(() => _loading = true);
    try {
      final profile = await _store.profile();
      if (!mounted) return;
      setState(() {
        _profile = profile;
        _error = _authorized
            ? null
            : 'Operations Administrator access is required.';
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _profile = null;
          _error = 'Could not load account settings. Try refreshing.';
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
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
          'Manage your administrator profile, account security, and operational responsibilities.',
      sections: [
        if (_authorized) ...[
          _profileSection(),
          _securitySection(),
          _responsibilitiesSection(),
          const AdminSettingsReferences(),
        ] else if (_loading)
          const Center(child: CircularProgressIndicator())
        else
          _errorRow(),
      ],
    );
  }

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
    child: const AdminPasswordRow(),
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
        onPressed: _loading ? null : _load,
        style: lguSettingsButtonStyle(context),
        child: const Text('Refresh'),
      ),
    ],
  );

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
