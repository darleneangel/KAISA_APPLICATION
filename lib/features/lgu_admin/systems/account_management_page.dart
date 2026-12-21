import '../../../core/search/search_query.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/database_reconciler.dart';
import 'account_management_dialogs.dart';

const systemsAccountRoles = {
  'systems': 'Systems Administrator',
  'community': 'Community Affairs Administrator',
  'operations': 'Operations Administrator',
  'organization_admin': 'Organization Admin',
  'organization_officer': 'Organization Officer',
  'resident': 'Resident',
  'other': 'Other account',
};

class AccountManagementPage extends StatefulWidget {
  const AccountManagementPage({
    super.key,
    this.loadDirectory,
    this.initialStatus,
  });

  final String? initialStatus;

  // Allows a deterministic widget test without a real Supabase session.
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>)?
  loadDirectory;

  @override
  State<AccountManagementPage> createState() => _AccountManagementPageState();
}

class _AccountManagementPageState extends State<AccountManagementPage> {
  static const _pageSize = 20;
  static const _statuses = {
    'enabled': 'Active',
    'suspended': 'Suspended',
    'archived': 'Archived',
    'unconfirmed': 'Unconfirmed',
  };

  final _searchController = TextEditingController();
  StreamSubscription<AuthState>? _authSubscription;
  DatabaseReconciler? _reconciler;
  Map<String, dynamic>? _data;
  DateTime? _loadedAt;
  String? _role, _status, _error;
  String _search = '';
  Timer? _searchDebounce;
  int _page = 0, _request = 0;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    if (_statuses.containsKey(widget.initialStatus)) {
      _status = widget.initialStatus;
    }
    if (widget.loadDirectory == null) {
      _reconciler = DatabaseReconciler(
        client: Supabase.instance.client,
        tables: const {},
        visible: () => mounted && (ModalRoute.isCurrentOf(context) ?? false),
        refresh: () async {
          if (!_loading) await _load();
        },
      );
      _authSubscription = Supabase.instance.client.auth.onAuthStateChange
          .listen((_) {
            if (mounted) unawaited(_load());
          });
    }
    unawaited(_load());
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _request++;
    _authSubscription?.cancel();
    _reconciler?.dispose();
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
      final result =
          await (loader != null
                  ? loader(params)
                  : client!.rpc<Map<String, dynamic>>(
                      'kaisa_systems_account_directory',
                      params: params,
                    ))
              .timeout(const Duration(seconds: 30));
      if (!mounted || request != _request) return;
      if (client != null &&
          (userId == null || client.auth.currentUser?.id != userId)) {
        throw StateError('Account changed');
      }
      final total = result['total'];
      if (total is! num ||
          result['rows'] is! List ||
          result['summary'] is! Map) {
        throw const FormatException('Invalid account directory');
      }
      if (_page > 0 && _page * _pageSize >= total) {
        _page = total == 0 ? 0 : (total.toInt() - 1) ~/ _pageSize;
        await _load();
        return;
      }
      setState(() {
        _data = result;
        _loadedAt = DateTime.now();
        _loading = false;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        _data = null;
        _error =
            'Unable to load accounts. Check your Systems access and connection.';
        _loading = false;
      });
    }
  }

  void _applySearch() {
    _searchDebounce?.cancel();
    setState(() {
      _search = SearchQuery(_searchController.text).text;
      _page = 0;
    });
    unawaited(_load());
  }

  String _roleLabel(Map row) =>
      systemsAccountRoles[row['role']] ?? 'Other account';

  Future<void> _accountAction(String action, Map<String, dynamic> row) async {
    final live = widget.loadDirectory == null;
    if (action != 'details' && !live) return;
    final request = switch (action) {
      'details' => showDialog<bool>(
        context: context,
        builder: (_) =>
            SystemsAccountDetails(row: row, role: _roleLabel(row), live: live),
      ),
      'recovery' => sendSystemsAccountRecovery(context, row['email'] as String),
      _ => showSystemsAccountDecision(
        context,
        row: row,
        role: _roleLabel(row),
        action: action,
      ),
    };
    final changed = await request;
    if (mounted && changed == true && action != 'recovery') await _load();
  }

  Widget _rowActions(Map<String, dynamic> row) {
    final live = widget.loadDirectory == null;
    final ownAccount =
        live && row['id'] == Supabase.instance.client.auth.currentUser?.id;
    final available =
        live &&
        row['management_available'] == true &&
        !ownAccount &&
        row['status'] != 'archived';
    if (!available) {
      return Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton(
          onPressed: () => _accountAction('details', row),
          child: Text(ownAccount ? 'View only' : 'View Details'),
        ),
      );
    }
    return Align(
      alignment: Alignment.centerLeft,
      child: MenuAnchor(
        menuChildren: [
          MenuItemButton(
            onPressed: () => _accountAction('details', row),
            child: const Text('View Account Details'),
          ),
          if (row['status'] == 'suspended')
            MenuItemButton(
              onPressed: () => _accountAction('reactivate', row),
              child: const Text('Reactivate Account'),
            )
          else
            MenuItemButton(
              onPressed: () => _accountAction('suspend', row),
              child: const Text('Suspend Account'),
            ),
          if (row['status'] == 'enabled' && row['email'] is String)
            MenuItemButton(
              onPressed: () => _accountAction('recovery', row),
              child: const Text('Send Password Recovery'),
            ),
          MenuItemButton(
            onPressed: () => _accountAction('archive', row),
            child: const Text('Archive Account'),
          ),
        ],
        builder: (context, controller, _) => OutlinedButton.icon(
          onPressed: () =>
              controller.isOpen ? controller.close() : controller.open(),
          iconAlignment: IconAlignment.end,
          icon: const Icon(Icons.expand_more, size: 16),
          label: const Text('Actions'),
        ),
      ),
    );
  }

  Widget _filter(
    BuildContext context,
    String label,
    String? value,
    Map<String, String> options,
    ValueChanged<String?> onChanged,
  ) => DropdownButtonFormField<String>(
    key: ValueKey((label, value)),
    initialValue: value ?? '',
    decoration: const InputDecoration(),
    isExpanded: true,
    style: Theme.of(context).textTheme.bodySmall,
    items: [
      DropdownMenuItem(value: '', child: Text(label)),
      for (final entry in options.entries)
        DropdownMenuItem(
          value: entry.key,
          child: Text(entry.value, overflow: TextOverflow.ellipsis),
        ),
    ],
    onChanged: (value) {
      onChanged(value == '' ? null : value);
      _page = 0;
      unawaited(_load());
    },
  );

  Widget _toolbar(BuildContext context) {
    final search = TextField(
      controller: _searchController,
      maxLength: 120,
      style: Theme.of(context).textTheme.bodySmall,
      onChanged: (_) {
        _searchDebounce?.cancel();
        _request++;
        _searchDebounce = Timer(
          const Duration(milliseconds: 300),
          _applySearch,
        );
      },
      onSubmitted: (_) => _applySearch(),
      decoration: InputDecoration(
        hintText: 'Search by name or email',
        counterText: '',
        prefixIcon: IconButton(
          tooltip: 'Search',
          onPressed: _applySearch,
          icon: const Icon(Icons.search, size: 18),
        ),
        prefixIconConstraints: const BoxConstraints(
          minWidth: 36,
          minHeight: 36,
        ),
      ),
    );
    final filters = [
      SizedBox(
        width: 166,
        child: _filter(
          context,
          'All roles',
          _role,
          systemsAccountRoles,
          (v) => _role = v,
        ),
      ),
      SizedBox(
        width: 128,
        child: _filter(
          context,
          'All statuses',
          _status,
          _statuses,
          (v) => _status = v,
        ),
      ),
      OutlinedButton(
        onPressed: () {
          _searchController.clear();
          _role = null;
          _status = null;
          _applySearch();
        },
        child: const Text('Clear Filters'),
      ),
      _refreshButton(),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth >= 720) {
          return Row(
            children: [
              Expanded(child: search),
              for (final control in filters) ...[
                const SizedBox(width: 8),
                control,
              ],
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            search,
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: filters),
          ],
        );
      },
    );
  }

  Widget _refreshButton() => OutlinedButton.icon(
    onPressed: _loading ? null : _load,
    icon: const Icon(Icons.refresh, size: 16),
    label: const Text('Refresh'),
  );

  Widget _metrics(Map summary) {
    final total = summary['total'] as num?;
    final active = summary['enabled'] as num?;
    final share = total == null || total == 0 || active == null
        ? 'Accounts with enabled access'
        : '${(active / total * 100).toStringAsFixed(1)}% of registered accounts';
    final cards = [
      _AccountMetric(
        label: 'Registered Accounts',
        value: total,
        icon: Icons.group_outlined,
        tone: AccountTone.brand,
        description: 'All primary KAISA accounts',
      ),
      _AccountMetric(
        label: 'Active Accounts',
        value: active,
        icon: Icons.verified_user_outlined,
        tone: AccountTone.success,
        description: share,
      ),
      _AccountMetric(
        label: 'Suspended Accounts',
        value: summary['suspended'],
        icon: Icons.person_off_outlined,
        tone: AccountTone.warning,
        description: 'Temporarily restricted access',
      ),
      _AccountMetric(
        label: 'Archived Accounts',
        value: summary['archived'],
        icon: Icons.inventory_2_outlined,
        tone: AccountTone.neutral,
        description: 'Access restricted · Records kept',
      ),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final columns = box.maxWidth >= 690
            ? 4
            : box.maxWidth >= 360
            ? 2
            : 1;
        final width = (box.maxWidth - 16 * (columns - 1)) / columns;
        return Wrap(
          spacing: 16,
          runSpacing: 16,
          children: [
            for (var offset = 0; offset < cards.length; offset += columns)
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (
                      var index = offset;
                      index < offset + columns;
                      index++
                    ) ...[
                      if (index != offset) const SizedBox(width: 16),
                      SizedBox(width: width, child: cards[index]),
                    ],
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _table(BuildContext context, List<Map<String, dynamic>> rows) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    Widget cell(Widget child) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: child,
    );
    return Material(
      shape: RoundedRectangleBorder(
        side: BorderSide(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, box) {
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: box.maxWidth < 745 ? 745 : box.maxWidth,
              child: Table(
                defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                columnWidths: const {
                  0: FlexColumnWidth(1.1),
                  1: FlexColumnWidth(1.3),
                  2: FlexColumnWidth(1.12),
                  3: FlexColumnWidth(.88),
                  4: FlexColumnWidth(.9),
                  5: FlexColumnWidth(1.18),
                  6: FixedColumnWidth(116),
                },
                border: TableBorder(
                  horizontalInside: BorderSide(color: colors.outlineVariant),
                ),
                children: [
                  TableRow(
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerLow,
                    ),
                    children: [
                      for (final label in const [
                        'Full Name',
                        'Email Address',
                        'Assigned Role',
                        'Account Status',
                        'Date Registered',
                        'Last Successful Sign-in',
                        'Actions',
                      ])
                        cell(
                          Text(
                            label,
                            style: text.labelMedium?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
                  for (final row in rows)
                    TableRow(
                      children: [
                        cell(
                          Text(
                            '${row['display_name'] ?? 'Unavailable'}',
                            style: text.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        cell(
                          Text(
                            '${row['email'] ?? row['masked_email'] ?? 'Unavailable'}',
                            style: text.bodySmall,
                          ),
                        ),
                        cell(Text(_roleLabel(row), style: text.bodySmall)),
                        cell(
                          Align(
                            alignment: Alignment.centerLeft,
                            child: AccountStatusBadge(status: row['status']),
                          ),
                        ),
                        cell(
                          Text(
                            accountDate(row['created_at'], dateOnly: true),
                            style: text.bodySmall,
                          ),
                        ),
                        cell(
                          Text(
                            accountDate(row['last_sign_in_at']),
                            style: text.bodySmall,
                          ),
                        ),
                        cell(_rowActions(row)),
                      ],
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _directory(
    BuildContext context,
    List<Map<String, dynamic>> rows,
    int total,
  ) {
    final text = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;
    final canManage = rows.any((row) => row['management_available'] == true);
    return AccountSurface(
      padding: const EdgeInsets.all(20),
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
                  Text('Account directory', style: text.titleMedium),
                  Text(
                    canManage
                        ? 'Use the action menu to inspect details or manage account access.'
                        : 'Inspect authorized account records and access status.',
                    style: text.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              if (!_loading && _error == null)
                Text(
                  '${rows.length} shown of ${MaterialLocalizations.of(context).formatDecimal(total)} accounts',
                  style: text.bodySmall,
                ),
            ],
          ),
          const SizedBox(height: 16),
          _toolbar(context),
          const SizedBox(height: 16),
          if (_loading)
            const LinearProgressIndicator()
          else if (_error case final error?) ...[
            Text(error),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(onPressed: _load, child: const Text('Retry')),
            ),
          ] else if (rows.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: Text('No accounts match the selected filters.'),
              ),
            )
          else ...[
            if (!canManage && widget.loadDirectory == null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  'Account status changes are unavailable on this database.',
                  style: text.bodySmall,
                ),
              ),
            _table(context, rows),
            const SizedBox(height: 16),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                Text(
                  'Showing ${MaterialLocalizations.of(context).formatDecimal(_page * _pageSize + 1)}–${MaterialLocalizations.of(context).formatDecimal(_page * _pageSize + rows.length)} of ${MaterialLocalizations.of(context).formatDecimal(total)} accounts',
                  style: text.bodySmall,
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: _page == 0
                          ? null
                          : () {
                              _page--;
                              unawaited(_load());
                            },
                      child: const Text('Previous'),
                    ),
                    OutlinedButton(
                      onPressed: (_page + 1) * _pageSize >= total
                          ? null
                          : () {
                              _page++;
                              unawaited(_load());
                            },
                      child: const Text('Next'),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final summary = _data?['summary'] as Map?;
    final rows = (_data?['rows'] as List? ?? [])
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
    final total = (_data?['total'] as num?)?.toInt() ?? 0;
    final timestamp = _data?['as_of'] ?? _loadedAt?.toIso8601String();
    return AccountDesign(
      child: Builder(
        builder: (context) {
          final text = Theme.of(context).textTheme;
          final colors = Theme.of(context).colorScheme;
          return ColoredBox(
            color: colors.surface,
            child: LayoutBuilder(
              builder: (context, box) {
                return ListView(
                  padding: EdgeInsets.symmetric(
                    vertical: 24,
                    horizontal: box.maxWidth < 650 ? 12 : 24,
                  ),
                  children: [
                    LayoutBuilder(
                      builder: (context, box) {
                        final heading = Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'KAISA / ACCESS MANAGEMENT / DIRECTORY',
                              style: text.labelSmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Account Management',
                              style: text.headlineSmall,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Monitor and manage authorized access to KAISA. Your account and the last active Systems Administrator are protected.',
                              style: text.bodyMedium?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        );
                        final actions = Column(
                          crossAxisAlignment: box.maxWidth >= 570
                              ? CrossAxisAlignment.end
                              : CrossAxisAlignment.start,
                          children: [
                            _refreshButton(),
                            if (timestamp != null) ...[
                              const SizedBox(height: 4),
                              Text(
                                'Last updated: ${accountDate(timestamp)} PHT',
                                style: text.bodySmall,
                              ),
                            ],
                          ],
                        );
                        if (box.maxWidth >= 570) {
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Expanded(child: heading),
                              const SizedBox(width: 16),
                              actions,
                            ],
                          );
                        }
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            heading,
                            const SizedBox(height: 12),
                            actions,
                          ],
                        );
                      },
                    ),
                    if (summary != null) ...[
                      const SizedBox(height: 20),
                      _metrics(summary),
                    ],
                    const SizedBox(height: 20),
                    _directory(context, rows, total),
                  ],
                );
              },
            ),
          );
        },
      ),
    );
  }
}

class _AccountMetric extends StatelessWidget {
  const _AccountMetric({
    required this.label,
    required this.value,
    required this.icon,
    required this.tone,
    required this.description,
  });

  final String label, description;
  final num? value;
  final IconData icon;
  final AccountTone tone;

  @override
  Widget build(BuildContext context) {
    final count = value?.toInt();
    final text = Theme.of(context).textTheme;
    return AccountSurface(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AccountIcon(icon: icon, tone: tone, size: 32),
          const SizedBox(height: 12),
          Text(
            count == null
                ? '—'
                : MaterialLocalizations.of(context).formatDecimal(count),
            style: text.headlineSmall,
          ),
          const SizedBox(height: 4),
          Text(label, style: text.labelLarge),
          Text(
            description,
            style: text.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
