import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class RolesPermissionsPage extends StatefulWidget {
  const RolesPermissionsPage({super.key, this.loadOverview});
  final Future<Map<String, dynamic>> Function()? loadOverview;

  @override
  State<RolesPermissionsPage> createState() => _RolesPermissionsPageState();
}

class _RolesPermissionsPageState extends State<RolesPermissionsPage> {
  static const _roles = [
    ('lgu_it_admin', 'Systems Superadmin', Icons.admin_panel_settings_outlined,
      'Account management, roles and permissions, security logs, system health and settings.'),
    ('lgu_verification_admin', 'Community Affairs Superadmin', Icons.verified_user_outlined,
      'Resident verification, resident directory, organization registry, admin assignments, reporting and audit logs.'),
    ('lgu_operations_admin', 'Operations Superadmin', Icons.insights_outlined,
      'Organization monitoring, event management, participation, official announcements, reporting and audit logs.'),
  ];
  StreamSubscription<AuthState>? _subscription;
  Map<String, dynamic>? _data;
  bool _loading = true;
  String? _error;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    if (widget.loadOverview == null) {
      _subscription = Supabase.instance.client.auth.onAuthStateChange.listen((_) {
        if (mounted) unawaited(_load());
      });
    }
    unawaited(_load());
  }

  @override
  void dispose() {
    _request++;
    _subscription?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    final request = ++_request;
    setState(() { _data = null; _loading = true; _error = null; });
    try {
      final loader = widget.loadOverview;
      final client = loader == null ? Supabase.instance.client : null;
      final uid = client?.auth.currentUser?.id;
      final data = await (loader != null
          ? loader()
          : client!.rpc<Map<String, dynamic>>('kaisa_systems_roles_permissions'))
          .timeout(const Duration(seconds: 30));
      if (!mounted || request != _request) return;
      if (client != null && (uid == null || client.auth.currentUser?.id != uid)) {
        throw StateError('Account changed');
      }
      if (data['lgu_roles'] is! List ||
          data['membership_roles'] is! List || data['staff_grants'] is! List ||
          data['lgu_assigned'] is! num || data['role_mismatches'] is! num ||
          data['staff_grant_total'] is! num) {
        throw const FormatException('Invalid role overview');
      }
      setState(() { _data = data; _loading = false; });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        _data = null; _loading = false;
        _error = 'Unable to load role assignments. Check your Systems access and connection.';
      });
    }
  }

  List<Map<String, dynamic>> _rows(String key) =>
      (_data?[key] as List? ?? []).map((r) => Map<String, dynamic>.from(r as Map)).toList();

  String _count(Object? value) => value is num ? value.toString() : '—';

  Widget _metric(String label, Object? value, IconData icon) => Card(
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: Theme.of(context).colorScheme.primary),
        const SizedBox(height: 12),
        Text(_count(value), style: Theme.of(context).textTheme.headlineMedium),
        Text(label),
      ]),
    ),
  );

  Widget _roleCard(String key, String title, IconData icon, String description) {
    Map<String, dynamic>? row;
    for (final candidate in _rows('lgu_roles')) {
      if (candidate['role_key'] == key) { row = candidate; break; }
    }
    final color = Theme.of(context).colorScheme.primary;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icon, color: color),
            const SizedBox(width: 8),
            Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
          ]),
          const SizedBox(height: 14),
          Text(_count(row?['assigned']), style: Theme.of(context).textTheme.headlineMedium),
          const Text('Assigned accounts'),
          Text('${_count(row?['suspended'])} suspended'),
          const Divider(height: 28),
          Text(description),
        ]),
      ),
    );
  }

  Widget _table(String title, String explanation, String empty, List<String> labels,
      List<String> keys, List<Map<String, dynamic>> rows) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 6),
          Text(explanation),
          const SizedBox(height: 12),
          if (rows.isEmpty) Padding(padding: const EdgeInsets.all(12), child: Text(empty))
          else SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columns: [
                for (var i = 0; i < labels.length; i++)
                  DataColumn(label: Text(labels[i]), numeric: i > 0),
              ],
              rows: [
                for (final row in rows)
                  DataRow(cells: [
                    for (final key in keys) DataCell(Text(row[key]?.toString() ?? '—')),
                  ]),
              ],
            ),
          ),
        ]),
      ),
    );
  }

  Widget _cards(List<Widget> cards, double width) {
    final columns = width >= 920 ? 3 : width >= 600 ? 2 : 1;
    final cardWidth = (width - (columns - 1) * 12) / columns;
    return Wrap(spacing: 12, runSpacing: 12, children: [
      for (final card in cards) SizedBox(width: cardWidth, child: card),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(builder: (context, constraints) {
      final padding = constraints.maxWidth < 650 ? 16.0 : 24.0;
      final width = constraints.maxWidth - padding * 2;
      return ListView(
        padding: EdgeInsets.all(padding),
        children: [
          Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12, runSpacing: 8, children: [
            Text('Roles & Permissions', style: theme.textTheme.headlineMedium),
            OutlinedButton.icon(onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh), label: const Text('Refresh data')),
          ]),
          const SizedBox(height: 6),
          const Text('Review assigned administrator roles and organization-scoped access grants.'),
          const SizedBox(height: 20),
          if (_loading) const LinearProgressIndicator()
          else if (_error != null) Card(child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_error!), TextButton(onPressed: _load, child: const Text('Retry')),
            ]),
          ))
          else ...[
            _cards([
              _metric('LGU role assignments', _data?['lgu_assigned'], Icons.groups_outlined),
              _metric('Role metadata mismatches', _data?['role_mismatches'], Icons.warning_amber_outlined),
              _metric('Recorded staff grants', _data?['staff_grant_total'], Icons.key_outlined),
            ], width),
            const SizedBox(height: 24),
            Text('LGU administrator roles', style: theme.textTheme.titleLarge),
            const SizedBox(height: 6),
            const Text('Live account counts with workspace scope descriptions. Descriptions are not an exhaustive database policy audit.'),
            const SizedBox(height: 8),
            _cards([
              for (final (key, label, icon, description) in _roles)
                _roleCard(key, label, icon, description),
            ], width),
            const SizedBox(height: 20),
            _table('Organization membership roles',
              'Approved membership records for existing accounts. One account may belong to multiple organizations.',
              'No approved membership records.',
              ['Role', 'Assignments', 'Accounts', 'Organizations'],
              ['role', 'assignments', 'accounts', 'organizations'],
              _rows('membership_roles')),
            const SizedBox(height: 14),
            _table('Organization staff permission grants',
              'Recorded grants per permission key. These are not LGU privileges or a guarantee of effective access.',
              'No organization staff grants recorded.',
              ['Permission key', 'Grants', 'Accounts', 'Organizations'],
              ['permission_key', 'grants', 'accounts', 'organizations'],
              _rows('staff_grants')),
            const SizedBox(height: 16),
            const Text('Read-only review. Administrator role changes and organization staff grants are not modified here.'),
          ],
        ],
      );
    });
  }
}
