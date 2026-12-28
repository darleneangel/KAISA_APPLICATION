import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/security/kaisa_password_policy.dart';
import '../../../core/widgets/action_reason.dart';
import '../../auth/widgets/kaisa_terms_privacy_dialog.dart';
import 'lgu_settings_sections.dart';

class AdminSettingsReferences extends StatelessWidget {
  const AdminSettingsReferences({super.key});

  @override
  Widget build(BuildContext context) => LguSettingsSection(
    title: 'Policies & References',
    description: 'Administrative decisions and KAISA policies',
    child: Wrap(
      spacing: 12,
      runSpacing: 8,
      children: [
        OutlinedButton(
          style: lguSettingsButtonStyle(context),
          onPressed: () => showAdministrativeReasonCodesReference(context),
          child: const Text('View Administrative Reason Codes'),
        ),
        OutlinedButton(
          style: lguSettingsButtonStyle(context),
          onPressed: () => showDialog<void>(
            context: context,
            builder: (_) => const KaisaTermsPrivacyDialog(readOnly: true),
          ),
          child: const Text('Terms of Use & Privacy Notice'),
        ),
      ],
    ),
  );
}

class AdminPasswordRow extends StatelessWidget {
  const AdminPasswordRow({super.key, this.showRecoveryNotice = true});
  final bool showRecoveryNotice;

  @override
  Widget build(BuildContext context) => LguSettingsActionRow(
    title: 'Password',
    subtitle: showRecoveryNotice
        ? 'Contact IT for account recovery assistance.'
        : 'Change your password using your current password.',
    action: OutlinedButton.icon(
      style: lguSettingsButtonStyle(context),
      icon: const Icon(Icons.lock_outline, size: 16),
      label: const Text('Change Password'),
      onPressed: () => showDialog<void>(
        context: context,
        builder: (_) => const _PasswordDialog(),
      ),
    ),
  );
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog();

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final form = GlobalKey<FormState>();
  final current = TextEditingController();
  final replacement = TextEditingController();
  final confirmation = TextEditingController();
  final auth = Supabase.instance.client.auth;
  final userId = Supabase.instance.client.auth.currentUser?.id;
  bool saving = false;
  String? error;

  @override
  void dispose() {
    current.dispose();
    replacement.dispose();
    confirmation.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (saving || !form.currentState!.validate()) return;
    if (userId == null || auth.currentUser?.id != userId) {
      setState(() => error = 'Sign in again to change your password.');
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await auth.updateUser(
        UserAttributes(
          currentPassword: current.text,
          password: replacement.text,
        ),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Password changed.')));
      Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() {
          saving = false;
          error =
              'Could not change your password. Check your current password and sign-in session.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Change Password'),
    content: Form(
      key: form,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final field in [
              (current, 'Current password'),
              (replacement, 'New password'),
              (confirmation, 'Confirm new password'),
            ])
              TextFormField(
                controller: field.$1,
                enabled: !saving,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(labelText: field.$2),
                validator: (value) {
                  if (value == null || value.isEmpty) return 'Required';
                  if (field.$1 == replacement)
                    return KaisaPasswordPolicy.error(value);
                  if (field.$1 == confirmation && value != replacement.text)
                    return 'Passwords must match';
                  return null;
                },
              ),
            if (error != null)
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: saving ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: saving ? null : save,
        child: const Text('Save password'),
      ),
    ],
  );
}
