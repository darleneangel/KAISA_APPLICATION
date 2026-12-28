import '../../../core/widgets/action_reason.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'account_management_dialogs.dart';

const _roles = {
  'lgu_verification_admin': 'Community Affairs Administrator',
  'lgu_operations_admin': 'Operations Administrator',
};
const _responsibilities = {
  'lgu_verification_admin': [
    'Review resident identity verification applications',
    'Manage the organization registry and administrator assignments',
    'Review verification history and community affairs reports',
  ],
  'lgu_operations_admin': [
    'Monitor organizations, events, and participation',
    'Manage official announcements subject to publication permissions',
    'Review operational reports and audit logs',
  ],
};
const _statuses = {
  'active': 'Active',
  'suspended': 'Suspended',
  'archived': 'Archived',
  'unconfirmed': 'Unconfirmed',
  'revoked': 'Revoked',
};

typedef AssignmentRpc =
    Future<dynamic> Function(String function, Map<String, dynamic> params);

List<Map<String, dynamic>> _records(Object? json) =>
    (json as List? ?? const []).cast<Map<String, dynamic>>();

String _text(Object? value) => value?.toString() ?? '—';
String _role(Object? code) => _roles[code] ?? '—';
String _activity(Map<String, dynamic> row) => row['new_role'] == null
    ? 'Assignment revoked'
    : row['old_role'] == null
    ? 'Role assigned'
    : 'Role changed';

String _failure(Object error) => switch (error) {
  PostgrestException(code: '40001') =>
    'This assignment changed. Refresh and try again.',
  PostgrestException(code: '42501') => 'This action is not authorized.',
  PostgrestException(code: '22023') =>
    'Choose a different role for an active account and enter a reason.',
  PostgrestException(code: 'PGRST202') =>
    'The LGU Admin Assignments database migration is required.',
  _ => 'The request could not be completed. Try again.',
};

class LguAdminAssignmentsPage extends StatefulWidget {
  const LguAdminAssignmentsPage({super.key, this.rpc});
  final AssignmentRpc? rpc;

  @override
  State<LguAdminAssignmentsPage> createState() =>
      _LguAdminAssignmentsPageState();
}

class _LguAdminAssignmentsPageState extends State<LguAdminAssignmentsPage> {
  final _search = TextEditingController();
  Timer? _debounce, _refresh;
  int _page = 0, _request = 0;
  String? _roleFilter, _status, _error;
  Map<String, dynamic>? _data;
  DateTime? _refreshed;
  bool _loading = true;
  StreamSubscription<AuthState>? _auth;

  Future<dynamic> _rpc(String function, Map<String, dynamic> params) async {
    final injected = widget.rpc;
    if (injected != null) return injected(function, params);
    final client = Supabase.instance.client;
    final user = client.auth.currentUser?.id;
    final result = await client.rpc<dynamic>(function, params: params);
    if (user == null || user != client.auth.currentUser?.id) {
      throw StateError('Session changed');
    }
    return result;
  }

  @override
  void initState() {
    super.initState();
    if (widget.rpc == null) {
      _auth = Supabase.instance.client.auth.onAuthStateChange.listen((event) {
        if (event.event == AuthChangeEvent.initialSession) return;
        if (mounted) {
          setState(() => _data = null);
          _load();
        }
      });
      _refresh = Timer.periodic(const Duration(minutes: 1), (_) {
        if (mounted && !_loading && ModalRoute.isCurrentOf(context) == true) {
          _load();
        }
      });
    }
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _refresh?.cancel();
    _auth?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final request = ++_request;
    final query = _search.text.trim();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result =
          await _rpc('kaisa_systems_lgu_assignments', {
                'p_search': query,
                'p_role': _roleFilter,
                'p_status': _status,
                'p_offset': _page * 15,
              })
              as Map<String, dynamic>;
      if (!mounted || request != _request) return;
      final total = result['total'] as int;
      if (_page > 0 && _page * 15 >= total) {
        _page = math.max(0, (total - 1) ~/ 15);
        await _load();
        return;
      }
      setState(() {
        _data = result;
        _refreshed = DateTime.now();
        _loading = false;
      });
    } catch (error) {
      if (!mounted || request != _request) return;
      setState(() {
        _error = _failure(error);
        _data = null;
        _loading = false;
      });
    }
  }

  void _filter() {
    _debounce?.cancel();
    _page = 0;
    _load();
  }

  Future<void> _edit([
    Map<String, dynamic>? target,
    bool revoke = false,
  ]) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) =>
          _AssignmentForm(rpc: _rpc, target: target, revoke: revoke),
    );
    if (mounted && saved == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(revoke ? 'Assignment revoked.' : 'Assignment saved.'),
        ),
      );
      await _load();
    }
  }

  Future<void> _details(Map<String, dynamic> row) async {
    final selection = await showGeneralDialog<(Map<String, dynamic>, bool)>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close assignment details',
      pageBuilder: (_, _, _) =>
          _AssignmentDetails(rpc: _rpc, id: row['id'] as String),
      transitionBuilder: (_, animation, _, child) => SlideTransition(
        position: Tween(begin: const Offset(1, 0), end: Offset.zero).animate(
          CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
        ),
        child: child,
      ),
    );
    if (mounted && selection != null) {
      await _edit(selection.$1, selection.$2);
    }
  }

  @override
  Widget build(BuildContext context) => AccountDesign(
    child: Builder(
      builder: (context) {
        final theme = Theme.of(context);
        final rows = _records(_data?['rows']);
        final activity = _records(_data?['activity']);
        final summary = _data?['summary'] as Map?;
        final total = _data?['total'] as int? ?? 0;
        return ColoredBox(
          color: theme.colorScheme.surface,
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 10,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'LGU Admin Assignments',
                        style: theme.textTheme.headlineSmall,
                      ),
                      const Text(
                        'Manage authorized LGU administrative role assignments.',
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (_refreshed != null)
                        Text(
                          'Last refreshed: ${accountDate(_refreshed)} PHT',
                          style: theme.textTheme.bodySmall,
                        ),
                      OutlinedButton.icon(
                        onPressed: _loading ? null : _load,
                        icon: const Icon(Icons.refresh, size: 16),
                        label: const Text('Refresh'),
                      ),
                      FilledButton.icon(
                        onPressed: _data == null || _loading
                            ? null
                            : () => _edit(),
                        icon: const Icon(Icons.person_add_alt_1, size: 16),
                        label: const Text('Assign Administrator'),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (_loading) const LinearProgressIndicator(minHeight: 2),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    _error!,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
              if (summary != null) ...[
                LayoutBuilder(
                  builder: (context, box) {
                    final columns = box.maxWidth >= 720
                        ? 4
                        : box.maxWidth >= 340
                        ? 2
                        : 1;
                    return Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        for (final (label, value, icon) in [
                          (
                            'Active Community Affairs Administrators',
                            _text(summary['community']),
                            Icons.groups_outlined,
                          ),
                          (
                            'Active Operations Administrators',
                            _text(summary['operations']),
                            Icons.manage_accounts_outlined,
                          ),
                          (
                            'Pending Invitations',
                            'Not supported',
                            Icons.mail_outline,
                          ),
                          (
                            'Revoked Assignments',
                            _text(summary['revoked']),
                            Icons.person_off_outlined,
                          ),
                        ])
                          SizedBox(
                            width:
                                (box.maxWidth - (columns - 1) * 12) / columns,
                            child: _Metric(
                              label: label,
                              value: value,
                              icon: icon,
                            ),
                          ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 16),
              ],
              AccountSurface(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                'Administrator Directory',
                                style: theme.textTheme.titleMedium,
                              ),
                              if (_data != null)
                                Text(
                                  'Showing ${rows.length} of $total records',
                                ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          LayoutBuilder(
                            builder: (context, box) {
                              final filters = [
                                _Filter(
                                  value: _roleFilter,
                                  label: 'All Roles',
                                  options: _roles,
                                  onChanged: (value) {
                                    _roleFilter = value;
                                    _filter();
                                  },
                                ),
                                _Filter(
                                  value: _status,
                                  label: 'All Statuses',
                                  options: _statuses,
                                  onChanged: (value) {
                                    _status = value;
                                    _filter();
                                  },
                                ),
                                OutlinedButton(
                                  onPressed: () {
                                    _search.clear();
                                    _status = _roleFilter = null;
                                    _filter();
                                  },
                                  child: const Text('Clear Filters'),
                                ),
                              ];
                              final search = TextField(
                                controller: _search,
                                decoration: const InputDecoration(
                                  prefixIcon: Icon(Icons.search, size: 18),
                                  hintText:
                                      'Search by name, email, or administrator ID',
                                ),
                                onChanged: (_) {
                                  _debounce?.cancel();
                                  _debounce = Timer(
                                    const Duration(milliseconds: 350),
                                    _filter,
                                  );
                                },
                                onSubmitted: (_) => _filter(),
                              );
                              if (box.maxWidth >= 790) {
                                return Row(
                                  children: [
                                    Expanded(child: search),
                                    for (final filter in filters) ...[
                                      const SizedBox(width: 8),
                                      filter,
                                    ],
                                  ],
                                );
                              }
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  search,
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: filters,
                                  ),
                                ],
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                    if (rows.isNotEmpty)
                      _AssignmentTable(
                        labels: const [
                          'Administrator',
                          'Assigned Role',
                          'Assignment Status',
                          'Assigned By',
                          'Date Assigned',
                          'Actions',
                        ],
                        widths: const [5, 4, 3, 3, 3, 4],
                        rows: [
                          for (final row in rows)
                            [
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _text(row['name']),
                                    style: theme.textTheme.labelLarge,
                                  ),
                                  Text(
                                    _text(row['email']),
                                    style: theme.textTheme.bodySmall,
                                  ),
                                  Text(
                                    _text(row['id']),
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ],
                              ),
                              Text(_role(row['display_role'])),
                              _Status(_text(row['status'])),
                              Text(_text(row['assigned_by'])),
                              Text(
                                accountDate(row['changed_at'], dateOnly: true),
                              ),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  _RowAction(
                                    'View Details',
                                    () => _details(row),
                                  ),
                                  if (row['role'] != null &&
                                      row['deleted'] != true) ...[
                                    if (row['account_status'] == 'active')
                                      _RowAction(
                                        'Change Assigned Role',
                                        () => _edit(row),
                                      ),
                                    _RowAction(
                                      'Revoke Assignment',
                                      () => _edit(row, true),
                                      danger: true,
                                    ),
                                  ],
                                ],
                              ),
                            ],
                        ],
                      )
                    else if (!_loading && _error == null)
                      const Padding(
                        padding: EdgeInsets.all(22),
                        child: Text(
                          'No administrator assignments match these filters.',
                        ),
                      ),
                    if (_data != null)
                      Padding(
                        padding: const EdgeInsets.all(10),
                        child: Wrap(
                          alignment: WrapAlignment.end,
                          spacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            OutlinedButton(
                              onPressed: _loading || _page == 0
                                  ? null
                                  : () {
                                      _page--;
                                      _load();
                                    },
                              child: const Text('Previous'),
                            ),
                            Text(
                              'Page ${_page + 1} of ${math.max(1, (total + 14) ~/ 15)}',
                            ),
                            OutlinedButton(
                              onPressed: _loading || (_page + 1) * 15 >= total
                                  ? null
                                  : () {
                                      _page++;
                                      _load();
                                    },
                              child: const Text('Next'),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              if (_data != null) ...[
                const SizedBox(height: 16),
                AccountSurface(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(14),
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              'Recent Assignment Activity',
                              style: theme.textTheme.titleMedium,
                            ),
                            _RowAction(
                              'View in Security & Audit Logs',
                              () => context.go('/lgu-admin/it/security-logs'),
                            ),
                          ],
                        ),
                      ),
                      if (activity.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(14),
                          child: Text(
                            'No assignment activity has been recorded.',
                          ),
                        )
                      else
                        _AssignmentTable(
                          labels: const [
                            'Administrator',
                            'Administrative Action',
                            'Previous Role',
                            'New Role',
                            'Performed By',
                            'Date & Time',
                          ],
                          widths: const [4, 4, 4, 4, 4, 4],
                          rows: [
                            for (final row in activity)
                              [
                                Text(_text(row['target_name'])),
                                Text(_activity(row)),
                                Text(_role(row['old_role'])),
                                Text(_role(row['new_role'])),
                                Text(_text(row['administrator'])),
                                Text(accountDate(row['created_at'])),
                              ],
                          ],
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        );
      },
    ),
  );
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value, required this.icon});
  final String label, value;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = switch (icon) {
      Icons.mail_outline => const Color(0xFFB67800),
      Icons.person_off_outlined => theme.colorScheme.outline,
      _ => theme.colorScheme.primary,
    };
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Stack(
        children: [
          AccountSurface(
            padding: const EdgeInsets.all(15),
            child: SizedBox(
              height: 88,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Icon(icon, size: 18, color: accent),
                    ],
                  ),
                  const Spacer(),
                  Text(
                    value,
                    style: value == 'Not supported'
                        ? theme.textTheme.labelLarge
                        : theme.textTheme.headlineSmall,
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: 3,
            child: ColoredBox(color: accent),
          ),
        ],
      ),
    );
  }
}

class _Filter extends StatelessWidget {
  const _Filter({
    required this.value,
    required this.label,
    required this.options,
    required this.onChanged,
  });
  final String? value;
  final String label;
  final Map<String, String> options;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) => DropdownButton<String>(
    value: value ?? '',
    underline: const SizedBox.shrink(),
    padding: const EdgeInsets.symmetric(horizontal: 8),
    style: Theme.of(context).textTheme.bodySmall,
    items: [
      DropdownMenuItem(value: '', child: Text(label)),
      for (final entry in options.entries)
        DropdownMenuItem(value: entry.key, child: Text(entry.value)),
    ],
    onChanged: (value) => onChanged(value == '' ? null : value),
  );
}

class _Status extends StatelessWidget {
  const _Status(this.value);
  final String value;

  @override
  Widget build(BuildContext context) {
    final (background, foreground) = (switch (value) {
      'active' => AccountTone.success,
      'suspended' || 'unconfirmed' => AccountTone.warning,
      _ => AccountTone.neutral,
    }).colors(context);
    return Align(
      alignment: Alignment.centerLeft,
      widthFactor: 1,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          child: Text(
            _statuses[value] ?? '—',
            style: TextStyle(fontSize: 11, color: foreground),
          ),
        ),
      ),
    );
  }
}

class _RowAction extends StatelessWidget {
  const _RowAction(this.label, this.onPressed, {this.danger = false});
  final String label;
  final VoidCallback onPressed;
  final bool danger;

  @override
  Widget build(BuildContext context) => TextButton(
    style: TextButton.styleFrom(
      minimumSize: const Size(0, 28),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      foregroundColor: danger ? Theme.of(context).colorScheme.error : null,
    ),
    onPressed: onPressed,
    child: Text(label, textAlign: TextAlign.end),
  );
}

class _AssignmentTable extends StatelessWidget {
  const _AssignmentTable({
    required this.labels,
    required this.widths,
    required this.rows,
  });
  final List<String> labels;
  final List<int> widths;
  final List<List<Widget>> rows;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme;
    return LayoutBuilder(
      builder: (context, box) {
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: math.max(720.0, box.maxWidth),
            child: Table(
              columnWidths: {
                for (var i = 0; i < widths.length; i++)
                  i: FlexColumnWidth(widths[i].toDouble()),
              },
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              border: TableBorder(
                horizontalInside: BorderSide(color: color.outlineVariant),
              ),
              children: [
                TableRow(
                  decoration: BoxDecoration(color: color.surfaceContainerLow),
                  children: [
                    for (final label in labels)
                      Padding(
                        padding: const EdgeInsets.all(10),
                        child: Text(
                          label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium,
                        ),
                      ),
                  ],
                ),
                for (final row in rows)
                  TableRow(
                    children: [
                      for (final cell in row)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          child: cell,
                        ),
                    ],
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _AssignmentForm extends StatefulWidget {
  const _AssignmentForm({required this.rpc, this.target, required this.revoke});
  final AssignmentRpc rpc;
  final Map<String, dynamic>? target;
  final bool revoke;

  @override
  State<_AssignmentForm> createState() => _AssignmentFormState();
}

class _AssignmentFormState extends State<_AssignmentForm> {
  final _search = TextEditingController();
  String? _code;
  final _reason = TextEditingController();
  final _form = GlobalKey<FormState>();
  Timer? _timer;
  int _request = 0;
  List<Map<String, dynamic>> _matches = const [];
  Map<String, dynamic>? _target;
  String? _selectedRole, _error, _searchError;
  bool _saving = false, _searching = false;

  @override
  void initState() {
    super.initState();
    _target = widget.target;
  }

  @override
  void dispose() {
    _timer?.cancel();
    _search.dispose();
    _reason.dispose();
    super.dispose();
  }

  void _lookup(String value) {
    _timer?.cancel();
    final request = ++_request;
    final query = value.trim();
    setState(() {
      _target = null;
      _matches = const [];
      _searchError = null;
      _searching = query.length >= 2;
    });
    if (!_searching) return;
    _timer = Timer(const Duration(milliseconds: 350), () async {
      try {
        final data =
            await widget.rpc('kaisa_systems_lgu_assignments', {
                  'p_search': query,
                  'p_eligible': true,
                })
                as Map<String, dynamic>;
        if (!mounted || request != _request) return;
        setState(() {
          _searching = false;
          _matches = _records(data['rows']);
        });
      } catch (error) {
        if (!mounted || request != _request) return;
        setState(() {
          _searching = false;
          _searchError = _failure(error);
        });
      }
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    final target = _target;
    final valid = _form.currentState!.validate();
    if (target == null || (!widget.revoke && _selectedRole == null)) {
      setState(() => _error = 'Select an eligible account and role.');
      return;
    }
    if (!valid) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.rpc('kaisa_systems_lgu_assignment_change', {
        'p_id': target['id'],
        'p_role': widget.revoke ? null : _selectedRole,
        'p_expected_role': target['role'],
        'p_version': target['version'],
        'p_reason': decisionReason(_code!, _reason.text),
      });
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = _failure(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.revoke
        ? 'Revoke Assignment'
        : widget.target == null
        ? 'Assign Administrator'
        : 'Change Assigned Role';
    return AccountDesign(
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          final formWidth = math.min(
            560.0,
            math.max(0.0, MediaQuery.sizeOf(context).width - 72),
          );
          return PopScope(
            canPop: !_saving,
            child: AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              insetPadding: const EdgeInsets.all(16),
              backgroundColor: theme.colorScheme.surfaceContainerLowest,
              scrollable: true,
              titlePadding: const EdgeInsets.fromLTRB(20, 14, 12, 8),
              title: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: theme.textTheme.titleLarge),
                        const SizedBox(height: 4),
                        Text(
                          widget.revoke
                              ? 'Remove this account’s LGU access and end its existing sessions.'
                              : 'Assign an eligible account to an authorized LGU administrative role.',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: _saving ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close, size: 19),
                  ),
                ],
              ),
              contentPadding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
              content: SizedBox(
                width: formWidth,
                child: Form(
                  key: _form,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Divider(height: 1),
                      const SizedBox(height: 12),
                      if (widget.target == null) ...[
                        const _Label(
                          'Search and select eligible existing account',
                        ),
                        TextField(
                          controller: _search,
                          enabled: !_saving,
                          onChanged: _lookup,
                          decoration: const InputDecoration(
                            prefixIcon: Icon(Icons.search, size: 17),
                            hintText: 'Search by name, email, or account ID',
                          ),
                        ),
                        if (_searching)
                          const LinearProgressIndicator(minHeight: 2),
                        if (_searchError != null) Text(_searchError!),
                        if (!_searching &&
                            _target == null &&
                            _searchError == null &&
                            _search.text.trim().length >= 2 &&
                            _matches.isEmpty)
                          const Padding(
                            padding: EdgeInsets.only(top: 8),
                            child: Text('No eligible accounts found.'),
                          ),
                        for (final match in _matches)
                          ListTile(
                            dense: true,
                            title: Text(_text(match['name'])),
                            subtitle: Text(_text(match['email'])),
                            onTap: () => setState(() {
                              _search.text = _text(match['name']);
                              _target = match;
                              _matches = const [];
                              _error = null;
                            }),
                          ),
                        const SizedBox(height: 8),
                      ],
                      if (_target case final target?)
                        AccountSurface(
                          inset: true,
                          child: ListTile(
                            dense: true,
                            leading: const Icon(Icons.account_circle_outlined),
                            title: Text(_text(target['name'])),
                            subtitle: Text(_text(target['email'])),
                            trailing: widget.target == null
                                ? const Text('Eligible Account')
                                : null,
                          ),
                        ),
                      if (!widget.revoke) ...[
                        const SizedBox(height: 14),
                        const _Label('Role Selection'),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final role in _roles.entries)
                              SizedBox(
                                width: formWidth >= 460
                                    ? (formWidth - 8) / 2
                                    : formWidth,
                                child: AccountSurface(
                                  inset: _selectedRole == role.key,
                                  child: Material(
                                    type: MaterialType.transparency,
                                    child: ListTile(
                                      dense: true,
                                      enabled:
                                          !_saving &&
                                          role.key != widget.target?['role'],
                                      leading: Icon(
                                        _selectedRole == role.key
                                            ? Icons.radio_button_checked
                                            : Icons.radio_button_off,
                                        size: 17,
                                      ),
                                      title: Text(role.value),
                                      subtitle: Text(
                                        role.key == 'lgu_verification_admin'
                                            ? 'Resident & organization verification'
                                            : 'Service workflows & field operations',
                                      ),
                                      onTap: () => setState(() {
                                        _selectedRole = role.key;
                                        _error = null;
                                      }),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        const _Label('Role Responsibilities Preview'),
                        _Responsibilities(_selectedRole),
                      ],
                      const SizedBox(height: 14),
                      _Label(
                        widget.revoke
                            ? 'Revocation Reason'
                            : 'Assignment Reason',
                      ),
                      ActionReason(
                        codes: widget.revoke
                            ? const ['R05', 'R08']
                            : const ['R01', 'R08'],
                        value: _code,
                        onChanged: (v) => setState(() => _code = v),
                      ),
                      if (_code == 'R10')
                        TextFormField(
                          controller: _reason,
                          onChanged: (_) => setState(() {}),
                          enabled: !_saving,
                          minLines: 3,
                          maxLines: 4,
                          maxLength: 500,
                          decoration: const InputDecoration(
                            hintText:
                                'Provide the administrative justification…',
                          ),
                          validator: (value) =>
                              value == null || value.trim().isEmpty
                              ? 'Enter a reason.'
                              : null,
                        ),
                      if (!widget.revoke)
                        AccountSurface(
                          inset: true,
                          padding: const EdgeInsets.all(10),
                          child: Text(
                            'The account holder will need to sign in again to use the assigned role.',
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                      if (_error != null)
                        Text(
                          _error!,
                          style: TextStyle(color: theme.colorScheme.error),
                        ),
                      if (_saving) const LinearProgressIndicator(minHeight: 2),
                    ],
                  ),
                ),
              ),
              actions: [
                OutlinedButton(
                  onPressed: _saving ? null : () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  style: widget.revoke
                      ? FilledButton.styleFrom(
                          backgroundColor: theme.colorScheme.error,
                          foregroundColor: theme.colorScheme.onError,
                        )
                      : null,
                  onPressed:
                      _code == null ||
                          _saving ||
                          _target == null ||
                          (!widget.revoke && _selectedRole == null) ||
                          _code == 'R10' && _reason.text.trim().isEmpty
                      ? null
                      : _save,
                  child: Text(
                    widget.revoke ? 'Confirm Revocation' : 'Confirm Assignment',
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(text, style: Theme.of(context).textTheme.labelLarge),
  );
}

class _Responsibilities extends StatelessWidget {
  const _Responsibilities(this.role);
  final Object? role;

  @override
  Widget build(BuildContext context) {
    final responsibilities = _responsibilities[role];
    return AccountSurface(
      inset: true,
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (responsibilities == null)
            const Text('Select a role to preview its responsibilities.'),
          for (final responsibility in responsibilities ?? const <String>[])
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Icon(
                    Icons.check_circle_outline,
                    size: 15,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Text(responsibility)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _AssignmentDetails extends StatefulWidget {
  const _AssignmentDetails({required this.rpc, required this.id});
  final AssignmentRpc rpc;
  final String id;

  @override
  State<_AssignmentDetails> createState() => _AssignmentDetailsState();
}

class _AssignmentDetailsState extends State<_AssignmentDetails> {
  late Future<dynamic> _details;

  @override
  void initState() {
    super.initState();
    _details = _load();
  }

  Future<dynamic> _load() =>
      widget.rpc('kaisa_systems_lgu_assignment_details', {'p_id': widget.id});

  @override
  Widget build(BuildContext context) => AccountDesign(
    child: Align(
      alignment: Alignment.centerRight,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 535),
        child: SizedBox.expand(
          child: Material(
            color: Theme.of(context).colorScheme.surfaceContainerLowest,
            child: SafeArea(
              child: FutureBuilder<dynamic>(
                future: _details,
                builder: (context, snapshot) {
                  final theme = Theme.of(context);
                  final data = snapshot.data as Map<String, dynamic>?;
                  final status = data?['role'] == null
                      ? 'revoked'
                      : _text(data?['account_status']);
                  final canManage =
                      data?['role'] != null && data?['deleted'] != true;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 14, 12, 12),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    spacing: 8,
                                    children: [
                                      Text(
                                        data == null
                                            ? 'Assignment Details'
                                            : _text(data['name']),
                                        style: theme.textTheme.titleLarge,
                                      ),
                                      if (data != null) _Status(status),
                                    ],
                                  ),
                                  if (data != null) ...[
                                    Text(_text(data['email'])),
                                    const SizedBox(height: 5),
                                    SelectableText(
                                      'Administrator ID: ${data['id']}',
                                      style: theme.textTheme.bodySmall,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: 'Close',
                              onPressed: () => Navigator.pop(context),
                              icon: const Icon(Icons.close),
                            ),
                          ],
                        ),
                      ),
                      const Divider(height: 1),
                      Expanded(
                        child: snapshot.connectionState != ConnectionState.done
                            ? const Center(child: CircularProgressIndicator())
                            : data == null
                            ? ListView(
                                padding: const EdgeInsets.all(20),
                                children: [
                                  Text(
                                    snapshot.hasError
                                        ? _failure(snapshot.error!)
                                        : 'Assignment no longer available.',
                                  ),
                                  OutlinedButton(
                                    onPressed: () =>
                                        setState(() => _details = _load()),
                                    child: const Text('Retry'),
                                  ),
                                ],
                              )
                            : ListView(
                                padding: const EdgeInsets.all(20),
                                children: [
                                  const _Label('Assignment Metadata'),
                                  AccountSurface(
                                    inset: true,
                                    padding: const EdgeInsets.all(12),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        _Detail(
                                          'Assigned Role',
                                          _role(
                                            data['role'] ??
                                                data['previous_role'],
                                          ),
                                        ),
                                        const SizedBox(height: 10),
                                        Wrap(
                                          spacing: 12,
                                          runSpacing: 10,
                                          children: [
                                            _Detail(
                                              'Account Status',
                                              _statuses[data['account_status']] ??
                                                  '—',
                                            ),
                                            _Detail(
                                              'Performed By',
                                              _text(data['assigned_by']),
                                            ),
                                            _Detail(
                                              status == 'revoked'
                                                  ? 'Date Revoked'
                                                  : 'Date Assigned',
                                              accountDate(data['changed_at']),
                                            ),
                                            _Detail(
                                              'Last Successful Sign-in',
                                              accountDate(
                                                data['last_sign_in_at'],
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  const _Label('Role Responsibilities'),
                                  if (data['role'] == null)
                                    const Text(
                                      'This account has no current LGU assignment.',
                                    )
                                  else
                                    _Responsibilities(data['role']),
                                  const SizedBox(height: 16),
                                  const _Label('Assignment History'),
                                  AccountSurface(
                                    child: Column(
                                      children: [
                                        if (_records(data['history']).isEmpty)
                                          const Padding(
                                            padding: EdgeInsets.all(12),
                                            child: Text(
                                              'No assignment history has been recorded.',
                                            ),
                                          ),
                                        for (final item in _records(
                                          data['history'],
                                        ))
                                          ListTile(
                                            dense: true,
                                            leading: const Icon(
                                              Icons.history,
                                              size: 18,
                                            ),
                                            title: Text(_activity(item)),
                                            subtitle: Text(
                                              [
                                                '${_role(item['old_role'])} → ${_role(item['new_role'])}',
                                                '${_text(item['administrator'])} · ${accountDate(item['created_at'])}',
                                                _text(item['reason']),
                                              ].join('\n'),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                      ),
                      const Divider(height: 1),
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            if (canManage)
                              OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: theme.colorScheme.error,
                                ),
                                onPressed: () =>
                                    Navigator.pop(context, (data!, true)),
                                child: const Text('Revoke Assignment'),
                              ),
                            OutlinedButton(
                              onPressed: () => Navigator.pop(context),
                              child: const Text('Close'),
                            ),
                            if (canManage &&
                                data?['account_status'] == 'active')
                              FilledButton(
                                onPressed: () =>
                                    Navigator.pop(context, (data!, false)),
                                child: const Text('Change Role'),
                              ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _Detail extends StatelessWidget {
  const _Detail(this.label, this.value);
  final String label, value;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 195,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        Text(value, style: Theme.of(context).textTheme.labelLarge),
      ],
    ),
  );
}
