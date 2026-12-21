import '../../../core/widgets/chart_details_dialog.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/database_reconciler.dart';
import 'account_management_dialogs.dart';
import 'account_management_page.dart' show systemsAccountRoles;
import 'security_incident_widgets.dart' show incidentStatuses;
import 'system_health_probe.dart';

typedef SystemsDashboardRpc =
    Future<Map<String, dynamic>> Function(
      String name,
      Map<String, dynamic> params,
    );

const _accountsPath = '/lgu-admin/it/accounts';
const _rolesPath = '/lgu-admin/it/roles';
const _incidentsPath = '/lgu-admin/it/security';
const _healthPath = '/lgu-admin/it/system-health';
const _auditPath = '/lgu-admin/it/security-logs';

class LguItDashboardPage extends StatefulWidget {
  const LguItDashboardPage({super.key, this.callRpc});

  final SystemsDashboardRpc? callRpc;

  @override
  State<LguItDashboardPage> createState() => _LguItDashboardPageState();
}

class _LguItDashboardPageState extends State<LguItDashboardPage> {
  DatabaseReconciler? _sync;
  StreamSubscription<AuthState>? _auth;
  SupabaseClient? _client;
  SystemsHealthSession? _health;
  String? _owner;
  _DashboardData? _data;
  DateTime? _lastRefresh;
  bool _loading = true;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    if (widget.callRpc == null) {
      final client = Supabase.instance.client;
      _client = client;
      _owner = client.auth.currentSession?.user.id;
      _health = SystemsHealthSession.forClient(client);
      _sync = DatabaseReconciler(
        client: client,
        tables: const {},
        refresh: () async {
          if (!_loading) await _load();
        },
        visible: () => mounted && ModalRoute.isCurrentOf(context) != false,
      );
      _auth = client.auth.onAuthStateChange.listen((event) {
        final owner = event.session?.user.id;
        if (!mounted || owner == _owner) return;
        setState(() {
          _owner = owner;
          _data = null;
          _lastRefresh = null;
        });
        unawaited(_load());
      });
    }
    unawaited(_load());
  }

  @override
  void dispose() {
    _sync?.dispose();
    _auth?.cancel();
    super.dispose();
  }

  Future<Map<String, dynamic>?> _read(
    String name,
    Map<String, dynamic> params,
  ) async {
    try {
      final custom = widget.callRpc;
      final request = custom == null
          ? _client!.rpc<Map<String, dynamic>>(name, params: params)
          : custom(name, params);
      return await request.timeout(const Duration(seconds: 15));
    } catch (_) {
      return null;
    }
  }

  Future<void> _load() async {
    final request = ++_request;
    final owner = _owner;
    setState(() => _loading = true);
    if (_client != null && owner == null) {
      setState(() => _loading = false);
      return;
    }
    final values = await Future.wait([
      _read('kaisa_systems_account_directory', {'p_limit': 1}),
      _read('kaisa_systems_roles_permissions', {}),
      _read('kaisa_systems_incident_list', {'p_limit': 1}),
      _read('kaisa_systems_security_logs', {'p_days': 30, 'p_limit': 5}),
      // One small authorized directory lookup per role preserves the backend's
      // single primary role per Auth account without downloading directories.
      for (final role in systemsAccountRoles.keys)
        _read('kaisa_systems_account_directory', {
          'p_limit': 1,
          'p_role': role,
        }),
    ]);
    if (!mounted || request != _request || owner != _owner) return;
    final data = _DashboardData(
      accounts: _map(values[0]?['summary']),
      roleMismatches: _count(values[1]?['role_mismatches']),
      incidents: _map(values[2]?['summary']),
      audit: values[3]?['rows'] is List
          ? (values[3]!['rows'] as List).whereType<Map>().toList()
          : null,
      distribution: {
        for (final (index, role) in systemsAccountRoles.keys.indexed)
          role: _count(values[index + 4]?['total']),
      },
    );
    setState(() {
      _data = data;
      if (data.complete) _lastRefresh = DateTime.now();
      _loading = false;
    });
  }

  void _auditDetails(BuildContext context, Map row) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_auditLabel(row['action'])),
        content: SizedBox(
          width: 450,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_auditActor(row)),
                Text(_date(row['created_at'])),
                const SizedBox(height: 12),
                for (final label in const {
                  'event_id': 'Audit reference',
                  'subject': 'Subject',
                  'details': 'Description',
                  'reason': 'Remarks',
                  'previous_status': 'Previous status',
                  'new_status': 'New status',
                }.entries)
                  if (row[label.key]?.toString().trim().isNotEmpty == true)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: SelectableText(
                        '${label.value}: ${row[label.key]}',
                      ),
                    ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Widget _connectivity(BuildContext context) {
    final readings = _health?.latest ?? const <HealthService, HealthReading>{};
    return _DashboardPanel(
      title: 'System connectivity overview',
      subtitle: 'Latest measurements from this signed-in app session.',
      action: _Link('Open System Health', _healthPath),
      content: _DashboardTable(
        headings: const ['Service', 'Connectivity Status', 'Last Checked'],
        sizes: const [1.55, 1, 1.3],
        minimumWidth: 540,
        rows: [
          for (final service in HealthService.values)
            [
              Text(service.label),
              _HealthBadge(
                readings[service]?.status ?? HealthStatus.notChecked,
              ),
              Align(
                alignment: Alignment.centerRight,
                child: Text(_date(readings[service]?.checkedAt)),
              ),
            ],
        ],
      ),
    );
  }

  Widget _audit(BuildContext context, List<Map>? rows) => _DashboardPanel(
    title: 'Recent security activities',
    subtitle: 'Latest recorded security and administrative events.',
    action: _Link('View All Audit Logs', _auditPath),
    content: rows == null
        ? const Text('Recent activities are unavailable.')
        : rows.isEmpty
        ? const Text('No audit records are available for the last 30 days.')
        : _DashboardTable(
            headings: const [
              'Administrator / Actor',
              'Action',
              'Subject',
              'Date & Time',
              'Details',
            ],
            sizes: const [1.2, 1, 1.4, 1, .75],
            minimumWidth: 720,
            rows: [
              for (final row in rows)
                [
                  Text(
                    _auditActor(row),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(_auditLabel(row['action'])),
                  Text(
                    '${row['subject'] ?? row['target_id'] ?? row['organization_id'] ?? 'Not recorded'}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(_date(row['created_at'])),
                  Align(
                    alignment: Alignment.centerRight,
                    child: OutlinedButton(
                      onPressed: () => _auditDetails(context, row),
                      child: const Text('View Record'),
                    ),
                  ),
                ],
            ],
          ),
  );

  Widget _body(BuildContext context) {
    final theme = Theme.of(context);
    final data = _data;
    final colors = theme.colorScheme;
    final formatter = MaterialLocalizations.of(context);
    final total = _count(data?.accounts?['total']);
    final active = _count(data?.accounts?['enabled']);
    final incidents = data?.incidents;
    final open = _count(incidents?['open']);
    final investigating = _count(incidents?['investigating']);
    final counts = incidentStatuses.keys
        .map((status) => _count(incidents?[status]))
        .toList();
    final incidentTotal = counts.any((value) => value == null)
        ? null
        : counts.fold(0, (int sum, count) => sum + count!);
    final distribution = data?.matchingDistribution == true
        ? data!.distribution
        : null;
    final metrics = [
      _DashboardMetric(
        label: 'Total Registered Accounts',
        value: total,
        caption: active == null
            ? 'Open Account Management'
            : '${formatter.formatDecimal(active)} active accounts',
        icon: Icons.group_outlined,
        tone: AccountTone.brand,
        path: _accountsPath,
      ),
      _DashboardMetric(
        label: 'Suspended Accounts',
        value: _count(data?.accounts?['suspended']),
        caption: 'Review restricted access',
        icon: Icons.person_off_outlined,
        tone: AccountTone.warning,
        path: '$_accountsPath?status=suspended',
      ),
      _DashboardMetric(
        label: 'Role Inconsistencies',
        value: data?.roleMismatches,
        caption: 'Open Roles & Permissions',
        icon: Icons.admin_panel_settings_outlined,
        tone: AccountTone.neutral,
        path: _rolesPath,
      ),
      _DashboardMetric(
        label: 'Open Security Incidents',
        value: open,
        caption: 'Open Security Management',
        icon: Icons.gpp_maybe_outlined,
        tone: AccountTone.warning,
        path: _incidentsPath,
      ),
    ];
    final panels = [
      _DistributionPanel(
        title: 'Account distribution by role',
        subtitle:
            'Primary account role across the Account Management directory.',
        entries: [
          for (final entry in systemsAccountRoles.entries)
            (entry.value, distribution?[entry.key], colors.primary),
        ],
        total: distribution == null ? null : total,
        totalLabel: 'Total primary accounts',
        suffix: 'Excludes organization memberships',
        percentages: true,
      ),
      _DistributionPanel(
        title: 'Security incident overview',
        subtitle: 'Distribution of recorded incidents by status.',
        entries: [
          ('Open', open, colors.error),
          ('Investigating', investigating, const Color(0xFFD09725)),
          ('Resolved', _count(incidents?['resolved']), colors.primary),
          ('Dismissed', _count(incidents?['dismissed']), colors.outline),
        ],
        total: incidentTotal,
        totalLabel: 'Total recorded incidents',
        suffix: open == null || investigating == null
            ? null
            : 'Active: ${formatter.formatDecimal(open + investigating)}',
      ),
    ];

    return LayoutBuilder(
      builder: (context, box) {
        final padding = box.maxWidth < 650 ? 12.0 : 24.0;
        final width = box.maxWidth - padding * 2;
        final columns = width >= 730
            ? 4
            : width >= 360
            ? 2
            : 1;
        return ListView(
          padding: EdgeInsets.all(padding),
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.end,
              spacing: 12,
              runSpacing: 12,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'KAISA / SYSTEM ADMINISTRATION / OVERVIEW',
                      style: theme.textTheme.labelSmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Systems Dashboard',
                      style: theme.textTheme.headlineSmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Monitor account access, incidents, and measured service connectivity.',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _loading ? null : _load,
                      icon: const Icon(Icons.refresh, size: 16),
                      label: const Text('Refresh'),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Last successful refresh: ${_date(_lastRefresh)}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ],
            ),
            if (_loading) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
            if (!_loading && data?.complete != true) ...[
              const SizedBox(height: 12),
              const Text(
                'Some dashboard data could not be verified. Refresh to retry.',
              ),
            ],
            const SizedBox(height: 20),
            Text('System overview', style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
            _CardRows(columns: columns, width: width, children: metrics),
            const SizedBox(height: 16),
            _CardRows(
              columns: width >= 740 ? 2 : 1,
              width: width,
              children: panels,
            ),
            const SizedBox(height: 16),
            _connectivity(context),
            const SizedBox(height: 16),
            _audit(context, data?.audit),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => AccountDesign(
    child: Builder(
      builder: (context) => ColoredBox(
        color: Theme.of(context).colorScheme.surface,
        child: _body(context),
      ),
    ),
  );
}

class _DashboardData {
  const _DashboardData({
    required this.accounts,
    required this.roleMismatches,
    required this.incidents,
    required this.audit,
    required this.distribution,
  });

  final Map? accounts, incidents;
  final int? roleMismatches;
  final List<Map>? audit;
  final Map<String, int?> distribution;

  bool get matchingDistribution {
    final total = _count(accounts?['total']);
    return total != null &&
        distribution.values.every((value) => value != null) &&
        distribution.values.fold(0, (int sum, value) => sum + value!) == total;
  }

  bool get complete =>
      matchingDistribution &&
      _count(accounts?['enabled']) != null &&
      _count(accounts?['suspended']) != null &&
      roleMismatches != null &&
      incidentStatuses.keys.every(
        (status) => _count(incidents?[status]) != null,
      ) &&
      audit != null;
}

Map? _map(Object? value) => value is Map ? value : null;
int? _count(Object? value) => value is num && value >= 0 ? value.toInt() : null;
String _date(Object? timestamp) =>
    timestamp == null ? '\u2014' : '${accountDate(timestamp)} PHT';

String _auditLabel(Object? value) {
  final label = value?.toString().trim() ?? '';
  if (label.isEmpty) return 'Unclassified';
  return label
      .split(RegExp(r'[_\s.]+'))
      .where((word) => word.isNotEmpty)
      .map((word) => '${word[0].toUpperCase()}${word.substring(1)}')
      .join(' ');
}

String _auditActor(Map row) {
  final name = row['actor_name'] ?? row['actor_email'] ?? row['actor_id'];
  final role = row['actor_role'];
  return name == null
      ? 'Unavailable'
      : role == null
      ? '$name'
      : '$name ($role)';
}

class _CardRows extends StatelessWidget {
  const _CardRows({
    required this.columns,
    required this.width,
    required this.children,
  });
  final int columns;
  final double width;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    const gap = 14.0;
    final cellWidth = (width - gap * (columns - 1)) / columns;
    return Column(
      children: [
        for (var offset = 0; offset < children.length; offset += columns) ...[
          if (offset > 0) const SizedBox(height: gap),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (
                  var i = offset;
                  i < offset + columns && i < children.length;
                  i++
                ) ...[
                  if (i > offset) const SizedBox(width: gap),
                  SizedBox(width: cellWidth, child: children[i]),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _DashboardMetric extends StatelessWidget {
  const _DashboardMetric({
    required this.label,
    required this.value,
    required this.caption,
    required this.icon,
    required this.tone,
    required this.path,
  });
  final String label, caption, path;
  final int? value;
  final IconData icon;
  final AccountTone tone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final count = value;
    return AccountSurface(
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: () => context.go(path),
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    AccountIcon(icon: icon, tone: tone, size: 32),
                    Icon(
                      Icons.arrow_outward,
                      size: 15,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  count == null
                      ? '\u2014'
                      : MaterialLocalizations.of(context).formatDecimal(count),
                  style: theme.textTheme.headlineSmall,
                ),
                const SizedBox(height: 4),
                Text(label, style: theme.textTheme.labelLarge),
                Text(caption, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DistributionPanel extends StatelessWidget {
  const _DistributionPanel({
    required this.title,
    required this.subtitle,
    required this.entries,
    required this.total,
    required this.totalLabel,
    this.suffix,
    this.percentages = false,
  });
  final String title, subtitle, totalLabel;
  final String? suffix;
  final List<(String, int?, Color)> entries;
  final int? total;
  final bool percentages;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final formatter = MaterialLocalizations.of(context);
    final denominator = total;
    return _DashboardPanel(
      title: title,
      subtitle: subtitle,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (denominator == null)
            const Text('Distribution is unavailable.')
          else ...[
            for (final (label, value, color) in entries)
              chartDrilldown(
                onTap: value == null
                    ? null
                    : () => showChartBreakdown(
                        context,
                        label,
                        value,
                        total: denominator,
                      ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(label, style: theme.textTheme.labelLarge),
                        ),
                        Text(
                          value == null
                              ? '\u2014'
                              : _label(formatter, value, denominator),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    LinearProgressIndicator(
                      value: denominator == 0
                          ? 0
                          : ((value ?? 0) / denominator).clamp(0.0, 1.0),
                      minHeight: 8,
                      color: color,
                      backgroundColor: colors.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(8),
                      semanticsLabel: label,
                    ),
                    const SizedBox(height: 10),
                  ],
                ),
              ),
            const Divider(),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
              runSpacing: 4,
              children: [
                Text(
                  '$totalLabel: ${formatter.formatDecimal(denominator)}',
                  style: theme.textTheme.bodySmall,
                ),
                if (suffix case final note?)
                  Text(note, style: theme.textTheme.bodySmall),
              ],
            ),
          ],
        ],
      ),
    );
  }

  String _label(MaterialLocalizations formatter, int value, int denominator) =>
      !percentages
      ? formatter.formatDecimal(value)
      : '${formatter.formatDecimal(value)} (${(denominator == 0 ? 0.0 : value * 100 / denominator).toStringAsFixed(1)}%)';
}

class _DashboardPanel extends StatelessWidget {
  const _DashboardPanel({
    required this.title,
    required this.subtitle,
    required this.content,
    this.action,
  });
  final String title, subtitle;
  final Widget content;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AccountSurface(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 4,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.titleMedium),
                  Text(subtitle, style: theme.textTheme.bodySmall),
                ],
              ),
              ?action,
            ],
          ),
          const SizedBox(height: 14),
          content,
        ],
      ),
    );
  }
}

class _DashboardTable extends StatelessWidget {
  const _DashboardTable({
    required this.headings,
    required this.sizes,
    required this.minimumWidth,
    required this.rows,
  });
  final List<String> headings;
  final List<double> sizes;
  final double minimumWidth;
  final List<List<Widget>> rows;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    Widget cell(Widget child) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      child: DefaultTextStyle.merge(
        style: theme.textTheme.bodySmall,
        child: child,
      ),
    );
    return Material(
      color: colors.surfaceContainerLowest,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      child: LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: box.maxWidth < minimumWidth ? minimumWidth : box.maxWidth,
            child: Table(
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              columnWidths: {
                for (final (i, width) in sizes.indexed)
                  i: FlexColumnWidth(width),
              },
              border: TableBorder(
                horizontalInside: BorderSide(color: colors.outlineVariant),
              ),
              children: [
                TableRow(
                  decoration: BoxDecoration(color: colors.surfaceContainerLow),
                  children: [
                    for (final (i, heading) in headings.indexed)
                      cell(
                        Text(
                          heading,
                          style: theme.textTheme.labelMedium,
                          textAlign: i == headings.length - 1
                              ? TextAlign.right
                              : TextAlign.start,
                        ),
                      ),
                  ],
                ),
                for (final row in rows)
                  TableRow(children: row.map(cell).toList()),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Link extends StatelessWidget {
  const _Link(this.label, this.path);
  final String label, path;

  @override
  Widget build(BuildContext context) =>
      TextButton(onPressed: () => context.go(path), child: Text(label));
}

class _HealthBadge extends StatelessWidget {
  const _HealthBadge(this.status);
  final HealthStatus status;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (background, foreground) = switch (status) {
      HealthStatus.operational => AccountTone.success.colors(context),
      HealthStatus.degraded => AccountTone.warning.colors(context),
      HealthStatus.unavailable => (
        colors.errorContainer,
        colors.onErrorContainer,
      ),
      HealthStatus.notChecked => AccountTone.neutral.colors(context),
    };
    return Align(
      alignment: Alignment.centerLeft,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
          child: Text(
            status.label,
            style: TextStyle(color: foreground, fontWeight: FontWeight.w600),
          ),
        ),
      ),
    );
  }
}
