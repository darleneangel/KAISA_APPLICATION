import '../../../core/widgets/action_reason.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'account_management_dialogs.dart';

const incidentStatuses = {
  'open': 'Open',
  'investigating': 'Investigating',
  'resolved': 'Resolved',
  'dismissed': 'Dismissed',
};

const incidentCategories = {
  'account_access': 'Account Access',
  'permissions': 'Role or Permission Violation',
  'data_privacy': 'Data Security Concern',
  'suspicious_activity': 'Suspicious Activity',
  'other': 'Other',
};

const incidentSeverities = {
  'low': 'Low',
  'medium': 'Medium',
  'high': 'High',
  'critical': 'Critical',
};

typedef IncidentRecord = Map<String, dynamic>;
typedef IncidentRpc = Future<dynamic> Function(String, Map<String, dynamic>);

String incidentLabel(Object? value) =>
    incidentStatuses[value] ??
    incidentCategories[value] ??
    incidentSeverities[value] ??
    'Unavailable';

String incidentReference(IncidentRecord record) =>
    record['id']?.toString() ?? 'Unavailable';

String incidentActor(IncidentRecord record, String name, String id) =>
    record[name]?.toString() ?? record[id]?.toString() ?? 'Unavailable';

List<String> _nextStatuses(Object? status) => switch (status) {
  'open' => ['investigating', 'dismissed'],
  'investigating' => ['resolved', 'dismissed'],
  'resolved' || 'dismissed' => ['open'],
  _ => const [],
};

String incidentError(Object error) => switch (error) {
  PostgrestException(code: '40001') =>
    'This incident changed. Close this window and review the latest record.',
  PostgrestException(code: '42501') =>
    'Current Systems Administrator access is required.',
  PostgrestException(code: '22023') =>
    'The database declined the supplied incident fields or status change.',
  _ =>
    'The save could not be confirmed. Close and refresh before trying again.',
};

class IncidentBadge extends StatelessWidget {
  const IncidentBadge(this.value, {super.key});
  final Object? value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (value == 'critical' || value == 'high') {
      return _chip(context, scheme.errorContainer, scheme.onErrorContainer);
    }
    final tone = switch (value) {
      'resolved' || 'low' => AccountTone.success,
      'investigating' || 'medium' => AccountTone.warning,
      'open' => AccountTone.brand,
      _ => AccountTone.neutral,
    };
    final (background, foreground) = tone.colors(context);
    return _chip(context, background, foreground);
  }

  Widget _chip(BuildContext context, Color background, Color foreground) =>
      Align(
        alignment: Alignment.centerLeft,
        widthFactor: 1,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(4),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
            child: Text(
              incidentLabel(value),
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: foreground),
            ),
          ),
        ),
      );
}

class IncidentMetrics extends StatelessWidget {
  const IncidentMetrics({super.key, required this.summary});
  final Map summary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        final columns = box.maxWidth >= 680
            ? 4
            : box.maxWidth >= 340
            ? 2
            : 1;
        final width = (box.maxWidth - (columns - 1) * 14) / columns;
        const data = [
          (
            'open',
            'Open Incidents',
            'Awaiting review',
            Icons.flag_outlined,
            AccountTone.brand,
          ),
          (
            'investigating',
            'Investigating',
            'Under active review',
            Icons.manage_search,
            AccountTone.warning,
          ),
          (
            'resolved',
            'Resolved',
            'Verified and closed',
            Icons.check_circle_outline,
            AccountTone.success,
          ),
          (
            'dismissed',
            'Dismissed',
            'Closed without action',
            Icons.block_outlined,
            AccountTone.neutral,
          ),
        ];
        return Wrap(
          spacing: 14,
          runSpacing: 14,
          children: [
            for (final (key, label, subtitle, icon, tone) in data)
              SizedBox(
                width: width,
                child: AccountSurface(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AccountIcon(icon: icon, tone: tone, size: 32),
                      const SizedBox(height: 10),
                      Text(
                        summary[key] is num
                            ? MaterialLocalizations.of(
                                context,
                              ).formatDecimal((summary[key] as num).toInt())
                            : '\u2014',
                        style: theme.textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 4),
                      Text(label, style: theme.textTheme.labelLarge),
                      Text(subtitle, style: theme.textTheme.bodySmall),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

Future<bool?> showIncidentForm(
  BuildContext context, {
  IncidentRecord? record,
  required IncidentRpc rpc,
}) => showDialog<bool>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _IncidentForm(record: record, rpc: rpc),
);

Future<bool?> showIncidentDetails(
  BuildContext context, {
  required IncidentRecord record,
  required IncidentRpc rpc,
}) => showDialog<bool>(
  context: context,
  builder: (_) => _IncidentDetails(record: record, rpc: rpc),
);

class _IncidentDetails extends StatefulWidget {
  const _IncidentDetails({required this.record, required this.rpc});
  final IncidentRecord record;
  final IncidentRpc rpc;

  @override
  State<_IncidentDetails> createState() => _IncidentDetailsState();
}

class _IncidentDetailsState extends State<_IncidentDetails> {
  late Future<dynamic> _history = _loadHistory();

  Future<dynamic> _loadHistory() => widget.rpc(
    'kaisa_systems_incident_history',
    {'p_id': widget.record['id']},
  );

  Future<void> _update() async {
    final changed = await showIncidentForm(
      context,
      record: widget.record,
      rpc: widget.rpc,
    );
    if (mounted && changed == true) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final row = widget.record;
    final actor = incidentActor(row, 'reported_by_name', 'created_by');
    return _IncidentDialog(
      width: 760,
      title: row['title']?.toString() ?? 'Incident Details',
      subtitle:
          '${incidentLabel(row['category'])} \u00b7 Reported by $actor on ${accountDate(row['created_at'])}',
      icon: Icons.policy_outlined,
      badges: [IncidentBadge(row['severity']), IncidentBadge(row['status'])],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _IncidentField('Incident Reference', incidentReference(row)),
          const SizedBox(height: 16),
          AccountSurface(
            inset: true,
            padding: const EdgeInsets.all(14),
            child: _IncidentField(
              'Full Incident Description',
              row['description']?.toString() ?? 'Unavailable',
            ),
          ),
          const SizedBox(height: 12),
          AccountSurface(
            inset: true,
            padding: const EdgeInsets.all(14),
            child: _IncidentField(
              'Latest Status Remarks',
              row['latest_reason']?.toString() ?? 'No status remarks recorded.',
            ),
          ),
          const SizedBox(height: 20),
          Text(
            'Chronological Incident Activity History',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 8),
          FutureBuilder<dynamic>(
            future: _history,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const LinearProgressIndicator();
              }
              final entries = snapshot.data;
              if (snapshot.hasError || entries is! List) {
                return Row(
                  children: [
                    const Expanded(
                      child: Text('Unable to load incident history.'),
                    ),
                    TextButton(
                      onPressed: () =>
                          setState(() => _history = _loadHistory()),
                      child: const Text('Retry'),
                    ),
                  ],
                );
              }
              if (entries.isEmpty) return const Text('No history recorded.');
              // The RPC returns newest first, using the database identity sequence.
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final entry in entries.reversed.whereType<Map>()) ...[
                    _IncidentField(
                      entry['previous_status'] == null
                          ? 'Incident created'
                          : '${incidentLabel(entry['previous_status'])} \u2192 ${incidentLabel(entry['new_status'])}',
                      '${accountDate(entry['created_at'])}\n'
                      'By ${incidentActor(Map<String, dynamic>.from(entry), 'performed_by_name', 'performed_by')}\n'
                      '${entry['reason'] ?? 'No remarks recorded.'}',
                    ),
                    const Divider(),
                  ],
                ],
              );
            },
          ),
        ],
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        if (row['version'] is int && _nextStatuses(row['status']).isNotEmpty)
          FilledButton.icon(
            onPressed: _update,
            icon: const Icon(Icons.sync, size: 16),
            label: const Text('Update Status'),
          ),
      ],
    );
  }
}

class _IncidentForm extends StatefulWidget {
  const _IncidentForm({required this.record, required this.rpc});
  final IncidentRecord? record;
  final IncidentRpc rpc;

  @override
  State<_IncidentForm> createState() => _IncidentFormState();
}

class _IncidentFormState extends State<_IncidentForm> {
  final _form = GlobalKey<FormState>();
  static const _types = [
    'Unauthorized Access Attempt',
    'Suspicious Account Activity',
    'Account Compromise',
    'Violation of Terms and Conditions',
    'Misuse of Administrative Privileges',
    'Data Privacy Incident',
    'System Malfunction',
    'Other',
  ];
  String? _type;
  final _notes = TextEditingController();
  String? _category, _severity;
  String? _status, _error, _code;
  bool _saving = false, _requiresRefresh = false;

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving || _requiresRefresh || !_form.currentState!.validate()) return;
    final row = widget.record;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (row == null) {
        await widget.rpc('kaisa_systems_incident_create', {
          'p_title': _type!,
          'p_category': _category,
          'p_severity': _severity,
          'p_description': _notes.text.trim(),
        });
      } else {
        await widget.rpc('kaisa_systems_incident_transition', {
          'p_id': row['id'],
          'p_expected_version': row['version'],
          'p_status': _status,
          'p_reason': decisionReason(_code!, _notes.text),
        });
      }
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              row == null ? 'Incident created.' : 'Incident status updated.',
            ),
          ),
        );
        Navigator.pop(context, true);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _requiresRefresh =
            error is! PostgrestException || error.code != '22023';
        _error = incidentError(error);
      });
    }
  }

  Widget _select(
    String label,
    String? value,
    Map<String, String> choices,
    ValueChanged<String> change,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _FieldLabel(label),
      const SizedBox(height: 4),
      DropdownButtonFormField<String>(
        initialValue: value,
        hint: Text('Select ${label.toLowerCase()}'),
        decoration: const InputDecoration(),
        isExpanded: true,
        items: [
          for (final choice in choices.entries)
            DropdownMenuItem(
              value: choice.key,
              child: Text(choice.value, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: _saving
            ? null
            : (value) {
                if (value != null) setState(() => change(value));
              },
        validator: (value) =>
            value == null ? 'Select ${label.toLowerCase()}.' : null,
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final row = widget.record;
    final updating = row != null;
    return _IncidentDialog(
      width: updating ? 512 : 640,
      title: updating ? 'Update Incident Status' : 'Create Security Incident',
      subtitle: updating
          ? 'Confirm an authorized status change and record the reason.'
          : 'Record a security concern for review and investigation.',
      icon: updating ? Icons.sync : Icons.shield_outlined,
      saving: _saving,
      body: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (row == null) ...[
              _select('Incident type', _type, {
                for (final type in _types) type: type,
              }, (v) => _type = v),
              const SizedBox(height: 12),
              LayoutBuilder(
                builder: (context, box) {
                  final width = box.maxWidth >= 360
                      ? (box.maxWidth - 12) / 2
                      : box.maxWidth;
                  return Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      SizedBox(
                        width: width,
                        child: _select(
                          'Category',
                          _category,
                          incidentCategories,
                          (v) => _category = v,
                        ),
                      ),
                      SizedBox(
                        width: width,
                        child: _select(
                          'Severity',
                          _severity,
                          incidentSeverities,
                          (v) => _severity = v,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ] else ...[
              AccountSurface(
                inset: true,
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _IncidentField(
                      'Incident Reference',
                      incidentReference(row),
                    ),
                    const SizedBox(height: 6),
                    Text(row['title']?.toString() ?? 'Incident'),
                    const SizedBox(height: 6),
                    IncidentBadge(row['status']),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              _select(
                'New status *',
                _status,
                {
                  for (final status in _nextStatuses(row['status']))
                    status: incidentLabel(status),
                },
                (value) {
                  _status = value;
                  _code = null;
                },
              ),
            ],
            const SizedBox(height: 16),
            if (updating)
              ActionReason(
                codes: switch (_status) {
                  'resolved' => const ['R09'],
                  'dismissed' => const ['R04', 'R06'],
                  _ => const ['R03', 'R07'],
                },
                value: _code,
                enabled: !_saving,
                onChanged: (v) => setState(() => _code = v),
              ),
            if (!updating || _code == 'R10') ...[
              _FieldLabel(
                updating
                    ? switch (_status) {
                        'resolved' => 'Resolution remarks *',
                        'dismissed' => 'Dismissal remarks *',
                        'open' => 'Reopening remarks *',
                        _ => 'Reason or investigation findings *',
                      }
                    : 'Incident description *',
              ),
              const SizedBox(height: 4),
              TextFormField(
                controller: _notes,
                onChanged: (_) => setState(() {}),
                enabled: !_saving,
                minLines: 3,
                maxLines: 6,
                maxLength: 2000,
                decoration: InputDecoration(
                  hintText: updating
                      ? 'Explain the decision and record the relevant findings'
                      : 'Describe the observed issue, affected module, and supporting context',
                ),
                validator: (value) {
                  final min = updating ? 5 : 10;
                  return (value?.trim().length ?? 0) < min
                      ? 'Enter at least $min characters.'
                      : null;
                },
              ),
              const SizedBox(height: 8),
            ],
            AccountSurface(
              inset: true,
              padding: const EdgeInsets.all(12),
              child: Text(
                updating
                    ? 'The reason, responsible administrator, and timestamp are recorded in incident history.'
                    : 'The database records the reporting administrator, incident reference, and timestamp. Keep passwords, tokens, and private documents out of the description.',
              ),
            ),
            if (_saving) const LinearProgressIndicator(),
            if (_error case final error?) ...[
              const SizedBox(height: 8),
              Builder(
                builder: (context) => Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: _saving
              ? null
              : () => Navigator.pop(context, _requiresRefresh),
          child: Text(_requiresRefresh ? 'Close and refresh' : 'Cancel'),
        ),
        FilledButton(
          onPressed:
              _saving ||
                  _requiresRefresh ||
                  (updating
                      ? _status == null || _code == null
                      : _type == null ||
                            _severity == null ||
                            _category == null) ||
                  (!updating || _code == 'R10') &&
                      _notes.text.trim().length < (updating ? 5 : 10)
              ? null
              : _submit,
          child: Text(updating ? 'Confirm' : 'Create Incident'),
        ),
      ],
    );
  }
}

class _IncidentField extends StatelessWidget {
  const _IncidentField(this.label, this.value);
  final String label, value;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _FieldLabel(label),
      const SizedBox(height: 4),
      SelectableText(value),
    ],
  );
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.label);
  final String label;

  @override
  Widget build(BuildContext context) =>
      Text(label, style: Theme.of(context).textTheme.labelLarge);
}

class _IncidentDialog extends StatelessWidget {
  const _IncidentDialog({
    required this.width,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.body,
    required this.actions,
    this.saving = false,
    this.badges = const [],
  });

  final double width;
  final String title, subtitle;
  final IconData icon;
  final Widget body;
  final List<Widget> actions, badges;
  final bool saving;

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
              vertical: 24,
            ),
            clipBehavior: Clip.antiAlias,
            backgroundColor: colors.surfaceContainerLowest,
            shape: RoundedRectangleBorder(
              side: BorderSide(color: colors.outlineVariant),
              borderRadius: BorderRadius.circular(12),
            ),
            child: SizedBox(
              width: width,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 16,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AccountIcon(icon: icon, tone: AccountTone.brand),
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
                                  ...badges,
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(subtitle, style: theme.textTheme.bodySmall),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.outlined(
                          tooltip: 'Close modal',
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: saving
                              ? null
                              : () => Navigator.pop(context),
                        ),
                      ],
                    ),
                  ),
                  Divider(height: 1, color: colors.outlineVariant),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(24),
                      child: body,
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
