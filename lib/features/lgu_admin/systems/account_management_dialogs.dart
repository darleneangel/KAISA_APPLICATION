import '../../../core/widgets/action_reason.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String accountDate(Object? value, {bool dateOnly = false}) {
  final date = DateTime.tryParse(value?.toString() ?? '');
  if (date == null) return '\u2014';
  final manila = date.toUtc().add(const Duration(hours: 8));
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final day = '${months[manila.month - 1]} ${manila.day}, ${manila.year}';
  if (dateOnly) return day;
  final hour = (manila.hour + 11) % 12 + 1;
  final minute = manila.minute.toString().padLeft(2, '0');
  final period = manila.hour < 12 ? 'AM' : 'PM';
  return '$day \u00b7 $hour:$minute $period';
}

class AccountDesign extends StatelessWidget {
  const AccountDesign({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.brightness == Brightness.dark
        ? theme.colorScheme
        : theme.colorScheme.copyWith(
            primary: const Color(0xFF003418),
            onPrimary: Colors.white,
            surface: const Color(0xFFF8FAF4),
            surfaceContainerLowest: Colors.white,
            surfaceContainerLow: const Color(0xFFF2F4EF),
            surfaceContainer: const Color(0xFFECEFE9),
            onSurface: const Color(0xFF191C19),
            onSurfaceVariant: const Color(0xFF414941),
            outlineVariant: const Color(0xFFD5DBD4),
            error: const Color(0xFFBA1A1A),
            onError: Colors.white,
          );
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(4),
      borderSide: BorderSide(color: colors.outlineVariant),
    );
    final buttonPadding = const EdgeInsets.symmetric(
      horizontal: 12,
      vertical: 8,
    );
    const size = Size(0, 36);
    final text = theme.textTheme;
    return Theme(
      data: theme.copyWith(
        colorScheme: colors,
        textTheme: text
            .copyWith(
              headlineSmall: text.headlineSmall?.copyWith(
                fontSize: 24,
                height: 1.25,
                fontWeight: FontWeight.w700,
              ),
              titleLarge: text.titleLarge?.copyWith(
                fontSize: 20,
                fontWeight: FontWeight.w700,
              ),
              titleMedium: text.titleMedium?.copyWith(
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
              bodyMedium: text.bodyMedium?.copyWith(fontSize: 13),
              bodySmall: text.bodySmall?.copyWith(fontSize: 12),
              labelLarge: text.labelLarge?.copyWith(
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
              labelMedium: text.labelMedium?.copyWith(
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            )
            .apply(bodyColor: colors.onSurface, displayColor: colors.onSurface),
        inputDecorationTheme: InputDecorationTheme(
          isDense: true,
          filled: true,
          fillColor: colors.surfaceContainerLowest,
          border: border,
          enabledBorder: border,
          focusedBorder: border.copyWith(
            borderSide: BorderSide(color: colors.primary),
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 10,
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: colors.onSurface,
            backgroundColor: colors.surfaceContainerLowest,
            side: BorderSide(color: colors.outlineVariant),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(4),
            ),
            minimumSize: size,
            padding: buttonPadding,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            textStyle: text.labelMedium,
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(4),
            ),
            minimumSize: size,
            padding: buttonPadding,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            textStyle: text.labelMedium,
          ),
        ),
      ),
      child: child,
    );
  }
}

class AccountSurface extends StatelessWidget {
  const AccountSurface({
    super.key,
    required this.child,
    this.padding,
    this.inset = false,
  });
  final Widget child;
  final EdgeInsetsGeometry? padding;
  final bool inset;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: inset
            ? colors.surfaceContainerLow
            : colors.surfaceContainerLowest,
        border: Border.all(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
    );
  }
}

enum AccountTone {
  brand,
  success,
  warning,
  neutral;

  (Color, Color) colors(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (theme.brightness == Brightness.dark) {
      return switch (this) {
        brand => (scheme.secondaryContainer, scheme.onSecondaryContainer),
        success => (const Color(0xFF17462B), const Color(0xFFB4F4CA)),
        warning => (const Color(0xFF592B16), const Color(0xFFFFD6BC)),
        neutral => (scheme.surfaceContainerHigh, scheme.onSurfaceVariant),
      };
    }
    return switch (this) {
      brand => (const Color(0xFFCDE6CF), const Color(0xFF0B2514)),
      success => (const Color(0xFFDCFCE7), const Color(0xFF14532D)),
      warning => (const Color(0xFFFFEDD5), const Color(0xFF7C2D12)),
      neutral => (scheme.surfaceContainer, scheme.onSurfaceVariant),
    };
  }
}

class AccountIcon extends StatelessWidget {
  const AccountIcon({
    super.key,
    required this.icon,
    required this.tone,
    this.size = 40,
  });
  final IconData icon;
  final AccountTone tone;
  final double size;

  @override
  Widget build(BuildContext context) {
    final (background, foreground) = tone.colors(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(6),
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: size <= 32 ? 18 : 22, color: foreground),
    );
  }
}

class AccountStatusBadge extends StatelessWidget {
  const AccountStatusBadge({super.key, required this.status});
  final Object? status;

  @override
  Widget build(BuildContext context) {
    final (label, tone) = switch (status) {
      'enabled' => ('Active', AccountTone.success),
      'suspended' => ('Suspended', AccountTone.warning),
      'unconfirmed' => ('Unconfirmed', AccountTone.warning),
      'archived' => ('Archived', AccountTone.neutral),
      _ => ('Unknown', AccountTone.neutral),
    };
    final (background, foreground) = tone.colors(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.circle, size: 5, color: foreground),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                style: Theme.of(
                  context,
                ).textTheme.labelSmall?.copyWith(color: foreground),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<List<dynamic>> _loadHistory(Object? id) => Supabase.instance.client
    .rpc<List<dynamic>>('kaisa_systems_account_history', params: {'p_id': id})
    .timeout(const Duration(seconds: 20));

String _accountEmail(Map<String, dynamic> row) =>
    '${row['email'] ?? row['masked_email'] ?? 'Email unavailable'}';

Future<bool?> sendSystemsAccountRecovery(BuildContext context, String email) =>
    showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _RecoveryDialog(email: email),
    );

Future<bool?> showSystemsAccountDecision(
  BuildContext context, {
  required Map<String, dynamic> row,
  required String role,
  required String action,
}) => showDialog<bool>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _Decision(row: row, role: role, action: action),
);

class SystemsAccountDetails extends StatefulWidget {
  const SystemsAccountDetails({
    super.key,
    required this.row,
    required this.role,
    required this.live,
  });

  final Map<String, dynamic> row;
  final String role;
  final bool live;

  @override
  State<SystemsAccountDetails> createState() => _SystemsAccountDetailsState();
}

class _SystemsAccountDetailsState extends State<SystemsAccountDetails> {
  late final Future<List<dynamic>>? _history =
      widget.live && widget.row['management_available'] == true
      ? _loadHistory(widget.row['id'])
      : null;

  Future<void> _decide(String action) async {
    final changed = await showSystemsAccountDecision(
      context,
      row: widget.row,
      role: widget.role,
      action: action,
    );
    if (mounted && changed == true) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    final status = row['status'];
    final allowed =
        widget.live &&
        row['management_available'] == true &&
        row['id'] != Supabase.instance.client.auth.currentUser?.id &&
        status != 'archived';
    final signIn = row['last_sign_in_at'];
    return _AccountDialog(
      width: 672,
      icon: Icons.person_outline,
      tone: AccountTone.brand,
      title: '${row['display_name'] ?? 'Account Details'}',
      badge: AccountStatusBadge(status: status),
      subtitle: '${widget.role} · ${_accountEmail(row)}',
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _SectionLabel('Account Information'),
          const SizedBox(height: 8),
          AccountSurface(
            inset: true,
            padding: const EdgeInsets.all(16),
            child: LayoutBuilder(
              builder: (context, box) {
                final columns = box.maxWidth >= 355 ? 2 : 1;
                final width = (box.maxWidth - (columns - 1) * 24) / columns;
                final fields = [
                  _Metadata(
                    'Account ID',
                    row['id']?.toString() ?? 'Unavailable',
                  ),
                  _Metadata('Assigned role', widget.role),
                  _Metadata(
                    'Account creation date',
                    accountDate(row['created_at'], dateOnly: true),
                  ),
                  _Metadata('Last successful sign-in', accountDate(signIn)),
                ];
                return Wrap(
                  spacing: 24,
                  runSpacing: 12,
                  children: [
                    for (final field in fields)
                      SizedBox(width: width, child: field),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 24),
          const _SectionLabel('Account Access History'),
          const SizedBox(height: 8),
          AccountSurface(
            padding: const EdgeInsets.all(12),
            child: signIn == null
                ? const Text('No successful sign-in is recorded.')
                : _Metadata('Last successful sign-in', accountDate(signIn)),
          ),
          const SizedBox(height: 24),
          const _SectionLabel('Suspension & Reactivation History'),
          const SizedBox(height: 8),
          AccountSurface(
            padding: const EdgeInsets.all(12),
            child: FutureBuilder<List<dynamic>>(
              future: _history,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const LinearProgressIndicator();
                }
                if (snapshot.hasError || snapshot.data == null) {
                  return const Text('Lifecycle history is unavailable.');
                }
                final entries = snapshot.data!.whereType<Map>().toList();
                if (entries.isEmpty) {
                  return const Text(
                    'No suspension or reactivation events recorded for this account.',
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final entry in entries) ...[
                      if (entry != entries.first) const Divider(),
                      _Metadata(
                        '${_statusLabel(entry['previous_status'])} → ${_statusLabel(entry['new_status'])}',
                        '${accountDate(entry['created_at'])} · ${entry['administrator'] ?? 'Administrator unavailable'}\n${entry['reason'] ?? ''}',
                      ),
                    ],
                  ],
                );
              },
            ),
          ),
        ],
      ),
      actions: [
        if (allowed && status == 'enabled' && row['email'] is String)
          OutlinedButton(
            onPressed: () =>
                sendSystemsAccountRecovery(context, row['email'] as String),
            child: const Text('Send Password Recovery'),
          ),
        if (allowed) ...[
          if (status == 'suspended')
            OutlinedButton(
              onPressed: () => _decide('reactivate'),
              child: const Text('Reactivate'),
            )
          else
            OutlinedButton(
              onPressed: () => _decide('suspend'),
              child: const Text('Suspend'),
            ),
          OutlinedButton(
            onPressed: () => _decide('archive'),
            child: const Text('Archive'),
          ),
        ],
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

String _statusLabel(Object? value) => switch (value) {
  'enabled' => 'Active',
  'suspended' => 'Suspended',
  'archived' => 'Archived',
  'unconfirmed' => 'Unconfirmed',
  _ => 'Unknown',
};

class _Metadata extends StatelessWidget {
  const _Metadata(this.label, this.value);
  final String label, value;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 4),
        Text(value, style: theme.textTheme.bodyMedium),
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.label);
  final String label;
  @override
  Widget build(BuildContext context) => Text(
    label,
    style: Theme.of(context).textTheme.labelMedium?.copyWith(
      fontWeight: FontWeight.w700,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    ),
  );
}

class _AccountDialog extends StatelessWidget {
  const _AccountDialog({
    required this.width,
    required this.icon,
    required this.tone,
    required this.title,
    required this.subtitle,
    required this.content,
    required this.actions,
    this.saving = false,
    this.badge,
  });
  final double width;
  final IconData icon;
  final AccountTone tone;
  final String title, subtitle;
  final Widget content;
  final List<Widget> actions;
  final bool saving;
  final Widget? badge;

  @override
  Widget build(BuildContext context) => AccountDesign(
    child: Builder(
      builder: (context) {
        final theme = Theme.of(context);
        final colors = theme.colorScheme;
        return PopScope(
          canPop: !saving,
          child: Dialog(
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 20,
            ),
            backgroundColor: colors.surfaceContainerLowest,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: colors.outlineVariant),
            ),
            child: SizedBox(
              width: width,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 16, 20, 16),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AccountIcon(icon: icon, tone: tone),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    title,
                                    style: theme.textTheme.titleLarge,
                                  ),
                                  ?badge,
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                subtitle,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.outlined(
                          tooltip: 'Close modal',
                          constraints: const BoxConstraints.tightFor(
                            height: 36,
                            width: 36,
                          ),
                          padding: EdgeInsets.zero,
                          style: IconButton.styleFrom(
                            side: BorderSide(color: colors.outlineVariant),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                          onPressed: saving
                              ? null
                              : () => Navigator.pop(context),
                          icon: const Icon(Icons.close, size: 18),
                        ),
                      ],
                    ),
                  ),
                  Divider(height: 1, color: colors.outlineVariant),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(24),
                      child: content,
                    ),
                  ),
                  Divider(height: 1, color: colors.outlineVariant),
                  ColoredBox(
                    color: colors.surfaceContainerLow,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 16,
                      ),
                      child: Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 8,
                        runSpacing: 8,
                        children: actions,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}

class _Decision extends StatefulWidget {
  const _Decision({
    required this.row,
    required this.role,
    required this.action,
  });
  final Map<String, dynamic> row;
  final String role, action;

  @override
  State<_Decision> createState() => _DecisionState();
}

class _DecisionState extends State<_Decision> {
  final _form = GlobalKey<FormState>();
  final _reason = TextEditingController();
  String? _category, _duration;
  bool _confirmed = false, _saving = false;
  String? _error;
  bool get _suspend => widget.action == 'suspend';
  bool get _archive => widget.action == 'archive';
  late final Future<List<dynamic>> _history = _loadHistory(widget.row['id']);

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving ||
        !_form.currentState!.validate() ||
        ((_archive || _suspend) && !_confirmed)) {
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final note = _reason.text.trim();
    try {
      await Supabase.instance.client
          .rpc(
            'kaisa_systems_account_transition',
            params: {
              'p_id': widget.row['id'],
              'p_action': widget.action,
              'p_expected_status': widget.row['status'],
              'p_reason': decisionReason(_category!, note),
              'p_days': _suspend ? int.tryParse(_duration!) : null,
            },
          )
          .timeout(const Duration(seconds: 25));
      if (mounted) Navigator.pop(context, true);
    } on PostgrestException catch (error) {
      if (mounted) {
        setState(
          () => _error = switch (error.code) {
            '42501' => 'Account security rules prevent this action.',
            '40001' => 'The account status changed. Close and refresh.',
            _ => 'The server did not confirm this change.',
          },
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'Could not confirm this change. Refresh before retrying.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _dropdown({
    required String label,
    required String? initial,
    required Map<String, String> options,
    required ValueChanged<String> onChanged,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _SectionLabel(label),
      const SizedBox(height: 4),
      DropdownButtonFormField<String>(
        initialValue: initial,
        hint: Text(
          label.contains('duration') ? 'Select duration' : 'Select a reason',
        ),
        validator: (value) => value == null ? 'Select an option.' : null,
        isExpanded: true,
        decoration: const InputDecoration(),
        items: [
          for (final option in options.entries)
            DropdownMenuItem(
              value: option.key,
              child: Text(option.value, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: _saving
            ? null
            : (value) {
                if (value != null) setState(() => onChanged(value));
              },
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final (title, subtitle, icon, tone, confirm) = switch (widget.action) {
      'suspend' => (
        'Suspend Account',
        'Temporarily restrict access while preserving audit history.',
        Icons.person_off_outlined,
        AccountTone.warning,
        'Confirm Suspension',
      ),
      'archive' => (
        'Archive Account',
        'Restrict access and preserve historical records.',
        Icons.inventory_2_outlined,
        AccountTone.neutral,
        'Confirm Archive',
      ),
      _ => (
        'Reactivate Account',
        'Restore authorized KAISA access for this suspended account.',
        Icons.verified_user_outlined,
        AccountTone.success,
        'Confirm Reactivation',
      ),
    };
    return _AccountDialog(
      width: 512,
      icon: icon,
      tone: tone,
      title: title,
      subtitle: subtitle,
      saving: _saving,
      content: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AccountSurface(
              inset: true,
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Expanded(
                    child: _Metadata(
                      '${widget.row['display_name'] ?? 'Account'}',
                      '${_accountEmail(widget.row)} · ${widget.role}',
                    ),
                  ),
                  const SizedBox(width: 8),
                  AccountStatusBadge(status: widget.row['status']),
                ],
              ),
            ),
            const SizedBox(height: 16),
            _dropdown(
              label: _suspend
                  ? 'Suspension reason'
                  : _archive
                  ? 'Archive reason'
                  : 'Reactivation reason',
              initial: _category,
              options: {
                if (_suspend) ...{
                  'R07': reasonLabel('R07'),
                  'R05': reasonLabel('R05'),
                },
                if (_archive) 'R08': reasonLabel('R08'),
                if (!_archive && !_suspend) 'R09': reasonLabel('R09'),
                'R10': reasonLabel('R10'),
              },
              onChanged: (value) => _category = value,
            ),
            const SizedBox(height: 12),
            const Text(
              'Events, Organizations & Account Access - KAISA may restrict access to protect residents and platform integrity, subject to its adopted operating procedures.',
            ),
            const SizedBox(height: 16),
            if (_suspend) ...[
              _dropdown(
                label: 'Suspension duration',
                initial: _duration,
                options: const {
                  '7': '7 days',
                  '30': '30 days',
                  'indefinite': 'Indefinite (until manual review)',
                },
                onChanged: (value) => _duration = value,
              ),
              const SizedBox(height: 16),
            ] else if (!_archive) ...[
              AccountSurface(
                inset: true,
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const _SectionLabel('Existing Suspension Record'),
                    const SizedBox(height: 4),
                    FutureBuilder<List<dynamic>>(
                      future: _history,
                      builder: (context, snapshot) {
                        if (snapshot.connectionState ==
                            ConnectionState.waiting) {
                          return const LinearProgressIndicator();
                        }
                        final entry = snapshot.data
                            ?.whereType<Map>()
                            .where((row) => row['new_status'] == 'suspended')
                            .firstOrNull;
                        if (entry == null) {
                          return const Text('No suspension record available.');
                        }
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Reason: ${entry['reason'] ?? 'Unavailable'}',
                              style: Theme.of(context).textTheme.labelLarge,
                            ),
                            Text(
                              '${accountDate(entry['created_at'])} · ${entry['administrator'] ?? 'Administrator unavailable'}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],
            _SectionLabel(
              _suspend
                  ? 'Additional explanation'
                  : _archive
                  ? 'Archive remarks *'
                  : 'Reactivation remarks *',
            ),
            if (_suspend)
              const Text(
                'Required when “Other” is selected.',
                style: TextStyle(fontSize: 12),
              ),
            const SizedBox(height: 4),
            TextFormField(
              controller: _reason,
              onChanged: (_) => setState(() {}),
              enabled: !_saving,
              minLines: 3,
              maxLines: 5,
              maxLength: 900,
              textAlignVertical: TextAlignVertical.top,
              decoration: InputDecoration(
                hintText: _suspend
                    ? 'Provide supporting context for the audit log…'
                    : _archive
                    ? 'Document why account access should be archived…'
                    : 'Document the clearance or verification for reactivating access…',
              ),
              validator: (value) =>
                  (!_suspend || _category?.startsWith('R10') == true) &&
                      (value ?? '').trim().length < 5
                  ? 'Enter at least five characters.'
                  : null,
            ),
            if (_archive || _suspend)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _confirmed,
                onChanged: _saving
                    ? null
                    : (v) => setState(() => _confirmed = v ?? false),
                title: const Text(
                  'Restrict access and preserve historical records.',
                ),
              ),
            if (_saving) const LinearProgressIndicator(),
            if (_error case final error?)
              Builder(
                builder: (context) => Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        Builder(
          builder: (context) {
            final colors = Theme.of(context).colorScheme;
            return FilledButton(
              style: _suspend || _archive
                  ? FilledButton.styleFrom(
                      backgroundColor: colors.error,
                      foregroundColor: colors.onError,
                    )
                  : null,
              onPressed:
                  _saving ||
                      _category == null ||
                      (_suspend && _duration == null) ||
                      ((_archive || _suspend) && !_confirmed) ||
                      ((!_suspend || _category == 'R10') &&
                          _reason.text.trim().length < 5)
                  ? null
                  : _submit,
              child: Text(confirm),
            );
          },
        ),
      ],
    );
  }
}

class _RecoveryDialog extends StatefulWidget {
  const _RecoveryDialog({required this.email});
  final String email;
  @override
  State<_RecoveryDialog> createState() => _RecoveryDialogState();
}

class _RecoveryDialogState extends State<_RecoveryDialog> {
  bool _saving = false;
  String? _message;

  Future<void> _send() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _message = null;
    });
    try {
      await Supabase.instance.client.auth
          .resetPasswordForEmail(widget.email)
          .timeout(const Duration(seconds: 20));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Recovery request submitted.')),
        );
        Navigator.pop(context, true);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _message = 'Could not submit the recovery request.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => _AccountDialog(
    width: 440,
    icon: Icons.lock_reset,
    tone: AccountTone.brand,
    saving: _saving,
    title: 'Send recovery email?',
    subtitle: 'Request a password recovery email for this account.',
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(widget.email),
        if (_saving) const LinearProgressIndicator(),
        if (_message case final message?) Text(message),
      ],
    ),
    actions: [
      OutlinedButton(
        onPressed: _saving ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _saving ? null : _send,
        child: const Text('Send email'),
      ),
    ],
  );
}
