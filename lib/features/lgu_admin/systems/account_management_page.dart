import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class AccountManagementPage extends StatefulWidget {
  const AccountManagementPage({super.key, this.loadDirectory});

  // Allows a deterministic widget test without a real Supabase session.
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>)? loadDirectory;

  @override
  State<AccountManagementPage> createState() => _AccountManagementPageState();
}

class _AccountManagementPageState extends State<AccountManagementPage> {
  static const _pageSize = 20;
  static const _roles = {
    'systems': 'Systems Superadmin',
    'community': 'Community Affairs',
    'operations': 'Operations',
    'organization_admin': 'Organization Admin',
    'organization_officer': 'Organization Officer',
    'resident': 'Resident',
    'other': 'Other account',
  };
  static const _statuses = {
    'enabled': 'Enabled',
    'suspended': 'Suspended',
    'unconfirmed': 'Unconfirmed',
    'archived': 'Archived',
  };

  final _searchController = TextEditingController();
  StreamSubscription<AuthState>? _authSubscription;
  Map<String, dynamic>? _data;
  String? _role, _status, _error;
  String _search = '';
  int _page = 0, _request = 0;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    if (widget.loadDirectory == null) {
      _authSubscription = Supabase.instance.client.auth.onAuthStateChange.listen((_) {
        if (mounted) unawaited(_load());
      });
    }
    unawaited(_load());
  }

  @override
  void dispose() {
    _request++;
    _authSubscription?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    final request = ++_request;
    setState(() {
      _loading = true;
      _error = null;
      _data = null;
    });
    final params = <String, dynamic>{
      'p_search': _search.isEmpty ? null : _search,
      'p_role': _role,
      'p_status': _status,
      'p_limit': _pageSize,
      'p_offset': _page * _pageSize,
    };
    try {
      final loader = widget.loadDirectory;
      final client = loader == null ? Supabase.instance.client : null;
      final userId = client?.auth.currentUser?.id;
      final result = await (loader != null
              ? loader(params)
              : client!.rpc<Map<String, dynamic>>(
                  'kaisa_systems_account_directory', params: params))
          .timeout(const Duration(seconds: 30));
      if (!mounted || request != _request) return;
      if (client != null &&
          (userId == null || client.auth.currentUser?.id != userId)) {
        throw StateError('Account changed');
      }
      final total = result['total'];
      if (total is! num || result['rows'] is! List || result['summary'] is! Map) {
        throw const FormatException('Invalid account directory');
      }
      if (_page > 0 && _page * _pageSize >= total) {
        _page = total == 0 ? 0 : (total.toInt() - 1) ~/ _pageSize;
        await _load();
        return;
      }
      setState(() {
        _data = result;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        _data = null;
        _error = 'Unable to load accounts. Check your Systems access and connection.';
        _loading = false;
      });
    }
  }

  void _applySearch() {
    setState(() {
      _search = _searchController.text.trim();
      _page = 0;
    });
    unawaited(_load());
  }

  String _date(dynamic value) {
    final parsed = DateTime.tryParse(value?.toString() ?? '');
    if (parsed == null) return '—';
    final d = parsed.toUtc().add(const Duration(hours: 8));
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)} · ${two(d.hour)}:${two(d.minute)}';
  }

  String _roleLabel(Map row) => _roles[row['role']] ?? 'Other account';
  String _statusLabel(Map row) => _statuses[row['status']] ?? 'Unknown';

  Widget _statusChip(Map row) {
    final color = switch (row['status']) {
      'enabled' => const Color(0xFF196B49),
      'suspended' => const Color(0xFFA52A2A),
      'unconfirmed' => const Color(0xFF815900),
      _ => const Color(0xFF5E6570),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .09),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(_statusLabel(row), style: TextStyle(color: color, fontWeight: FontWeight.w600)),
    );
  }

  Widget _metric(String label, dynamic value, IconData icon) => SizedBox(
    width: 190,
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 8),
            Text(value?.toString() ?? '—', style: Theme.of(context).textTheme.headlineMedium),
            Text(label),
          ],
        ),
      ),
    ),
  );

  Widget _filter(String label, String? value, Map<String, String> options,
      ValueChanged<String?> onChanged) => SizedBox(
    width: 225,
    child: DropdownButtonFormField<String>(
      initialValue: value ?? '',
      decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
      isExpanded: true,
      items: [
        const DropdownMenuItem(value: '', child: Text('All')),
        for (final entry in options.entries)
          DropdownMenuItem(value: entry.key, child: Text(entry.value)),
      ],
      onChanged: (value) {
        setState(() {
          onChanged(value == '' ? null : value);
          _page = 0;
        });
        unawaited(_load());
      },
    ),
  );

  Widget _accountName(Map row) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(row['display_name']?.toString() ?? 'Account', style: const TextStyle(fontWeight: FontWeight.w600)),
      Text(row['masked_email']?.toString() ?? 'No email displayed',
          style: Theme.of(context).textTheme.bodySmall),
    ],
  );

  Widget _records(List<Map<String, dynamic>> rows, bool compact) {
    if (rows.isEmpty) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Center(child: Text('No accounts match the selected filters.')),
        ),
      );
    }
    if (compact) {
      return Column(
        children: [
          for (final row in rows)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _accountName(row),
                    const SizedBox(height: 8),
                    Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center,
                      children: [Text(_roleLabel(row)), _statusChip(row)]),
                    const SizedBox(height: 8),
                    Text('Created: ${_date(row['created_at'])}'),
                    Text('Last sign-in: ${_date(row['last_sign_in_at'])}'),
                    const SizedBox(height: 8),
                    SelectableText('Account ID: ${row['id']}', style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
              ),
            ),
        ],
      );
    }
    return Card(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          dataRowMinHeight: 64,
          dataRowMaxHeight: 82,
          columns: const [
            DataColumn(label: Text('Account')),
            DataColumn(label: Text('Primary role')),
            DataColumn(label: Text('Status')),
            DataColumn(label: Text('Created (PHT)')),
            DataColumn(label: Text('Last sign-in (PHT)')),
            DataColumn(label: Text('Account ID')),
          ],
          rows: [
            for (final row in rows)
              DataRow(cells: [
                DataCell(_accountName(row)),
                DataCell(Text(_roleLabel(row))),
                DataCell(_statusChip(row)),
                DataCell(Text(_date(row['created_at']))),
                DataCell(Text(_date(row['last_sign_in_at']))),
                DataCell(SelectableText('${row['id']}')),
              ]),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final summary = _data?['summary'] as Map?;
    final rows = (_data?['rows'] as List? ?? [])
        .map((r) => Map<String, dynamic>.from(r as Map)).toList();
    final total = (_data?['total'] as num?)?.toInt() ?? 0;
    return LayoutBuilder(
      builder: (context, constraints) => ListView(
        padding: EdgeInsets.all(constraints.maxWidth < 650 ? 16 : 24),
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Text('Account Management', style: Theme.of(context).textTheme.headlineMedium),
              OutlinedButton.icon(
                onPressed: _loading ? null : _load,
                icon: const Icon(Icons.refresh),
                label: const Text('Refresh data'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text('Monitor account access and role assignments across KAISA.'),
          const SizedBox(height: 16),
          if (summary != null)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _metric('Total accounts', summary['total'], Icons.people_outline),
                _metric('Enabled', summary['enabled'], Icons.check_circle_outline),
                _metric('Suspended', summary['suspended'], Icons.block_outlined),
                _metric('Unconfirmed', summary['unconfirmed'], Icons.pending_outlined),
                _metric('Archived', summary['archived'], Icons.archive_outlined),
              ],
            ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: constraints.maxWidth < 420 ? constraints.maxWidth - 32 : 350,
                child: TextField(
                  controller: _searchController,
                  maxLength: 120,
                  onSubmitted: (_) => _applySearch(),
                  decoration: InputDecoration(
                    labelText: 'Search accounts',
                    hintText: 'Name, masked email or account ID',
                    counterText: '',
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      tooltip: 'Search',
                      onPressed: _applySearch,
                      icon: const Icon(Icons.search),
                    ),
                  ),
                ),
              ),
              _filter('Primary role', _role, _roles, (value) => _role = value),
              _filter('Account status', _status, _statuses, (value) => _status = value),
            ],
          ),
          const SizedBox(height: 16),
          if (_loading)
            const LinearProgressIndicator()
          else if (_error != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_error!),
                    TextButton(onPressed: _load, child: const Text('Retry')),
                  ],
                ),
              ),
            )
          else ...[
            Text('$total matching accounts', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            _records(rows, constraints.maxWidth < 850),
            Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                Text(total == 0 ? '0 accounts' : '${_page * _pageSize + 1}–${_page * _pageSize + rows.length} of $total'),
                IconButton(
                  tooltip: 'Previous page',
                  onPressed: _page == 0 ? null : () {
                    setState(() => _page--);
                    unawaited(_load());
                  },
                  icon: const Icon(Icons.chevron_left),
                ),
                IconButton(
                  tooltip: 'Next page',
                  onPressed: (_page + 1) * _pageSize >= total ? null : () {
                    setState(() => _page++);
                    unawaited(_load());
                  },
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          const Text('Enabled means the account has a confirmed login and is not currently suspended. It does not indicate resident identity verification or online presence. Primary role shows the highest recognized role.'),
        ],
      ),
    );
  }
}
