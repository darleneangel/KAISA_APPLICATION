import '../../../core/search/search_query.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/database_reconciler.dart';
import 'account_management_dialogs.dart';
import 'security_incident_widgets.dart';

class SecurityManagementPage extends StatefulWidget {
  const SecurityManagementPage({super.key, this.callRpc});

  final IncidentRpc? callRpc;

  @override
  State<SecurityManagementPage> createState() => _SecurityManagementPageState();
}

class _SecurityManagementPageState extends State<SecurityManagementPage> {
  static const _pageSize = 20;
  final _controller = TextEditingController();
  StreamSubscription<AuthState>? _auth;
  DatabaseReconciler? _sync;
  IncidentRecord? _data;
  bool _loading = true;
  String? _status, _category, _severity, _error;
  int? _days;
  bool _advanced = false;
  String _search = '';
  Timer? _searchDebounce;
  int _page = 0, _request = 0;

  @override
  void initState() {
    super.initState();
    if (widget.callRpc == null) {
      final client = Supabase.instance.client;
      _auth = client.auth.onAuthStateChange.listen((event) {
        if (mounted && event.event != AuthChangeEvent.initialSession) {
          unawaited(_load());
        }
      });
      _sync = DatabaseReconciler(
        client: client,
        tables: const {},
        refresh: () async {
          if (!_loading) await _load(background: true);
        },
        visible: () => mounted && ModalRoute.isCurrentOf(context) != false,
      );
    }
    unawaited(_load());
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _request++;
    _sync?.dispose();
    _auth?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<dynamic> _rpc(String name, Map<String, dynamic> params) async {
    final custom = widget.callRpc;
    if (custom != null) {
      return custom(name, params).timeout(const Duration(seconds: 30));
    }
    final client = Supabase.instance.client;
    final uid = client.auth.currentUser?.id;
    if (uid == null) throw StateError('No session');
    final result = await client
        .rpc<dynamic>(name, params: params)
        .timeout(const Duration(seconds: 30));
    if (client.auth.currentUser?.id != uid) throw StateError('Account changed');
    return result;
  }

  Future<void> _load({bool background = false}) async {
    if (!mounted) return;
    final request = ++_request;
    if (!background) {
      setState(() {
        _loading = true;
        _error = null;
        _data = null;
      });
    }
    try {
      final advanced = _category != null || _severity != null || _days != null;
      final result = await _rpc(
        advanced
            ? 'kaisa_systems_incident_list_filtered'
            : 'kaisa_systems_incident_list',
        {
          'p_status': _status,
          'p_search': _search.isEmpty ? null : _search,
          'p_limit': _pageSize,
          'p_offset': _page * _pageSize,
          if (advanced) ...{
            'p_category': _category,
            'p_severity': _severity,
            'p_days': _days,
          },
        },
      );
      if (!mounted || request != _request) return;
      final data = IncidentRecord.from(result as Map);
      if (data['summary'] is! Map ||
          data['rows'] is! List ||
          data['total'] is! num) {
        throw const FormatException('Invalid incident list');
      }
      final total = (data['total'] as num).toInt();
      if (_page > 0 && _page * _pageSize >= total) {
        _page = total == 0 ? 0 : (total - 1) ~/ _pageSize;
        await _load();
        return;
      }
      setState(() {
        _data = data;
        _advanced = data['advanced_filters'] == true;
        _error = null;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        _loading = false;
        _data = null;
        _error =
            'Unable to load incidents. Check your Systems access and connection.';
      });
    }
  }

  Future<void> _create() async {
    final changed = await showIncidentForm(context, rpc: _rpc);
    if (!mounted || changed != true) return;
    _reset();
  }

  Future<void> _details(IncidentRecord row) async {
    final changed = await showIncidentDetails(context, record: row, rpc: _rpc);
    if (mounted && changed == true) await _load();
  }

  void _searchNow() {
    _searchDebounce?.cancel();
    _search = SearchQuery(_controller.text).text;
    _page = 0;
    unawaited(_load());
  }

  void _reset() {
    _controller.clear();
    _status = null;
    _category = null;
    _severity = null;
    _days = null;
    _searchNow();
  }

  Widget _filter(
    String label,
    String? value,
    Map<String, String> options,
    ValueChanged<String?> change, {
    required double width,
  }) => SizedBox(
    width: width,
    child: DropdownButtonFormField<String>(
      key: ValueKey((label, value)),
      initialValue: value ?? '',
      isExpanded: true,
      decoration: const InputDecoration(),
      items: [
        DropdownMenuItem(value: '', child: Text(label)),
        for (final entry in options.entries)
          DropdownMenuItem(
            value: entry.key,
            child: Text(entry.value, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (value) {
        change(value == '' ? null : value);
        _page = 0;
        unawaited(_load());
      },
    ),
  );

  Widget _filters(BuildContext context) {
    final search = TextField(
      controller: _controller,
      maxLength: 120,
      onChanged: (_) {
        _searchDebounce?.cancel();
        _request++;
        _searchDebounce = Timer(const Duration(milliseconds: 300), _searchNow);
      },
      onSubmitted: (_) => _searchNow(),
      decoration: InputDecoration(
        hintText: 'Search incident title or reference',
        prefixIcon: IconButton(
          tooltip: 'Search',
          onPressed: _searchNow,
          icon: const Icon(Icons.search, size: 18),
        ),
        counterText: '',
      ),
    );
    final controls = [
      if (_advanced) ...[
        _filter(
          'All severities',
          _severity,
          incidentSeverities,
          (value) => _severity = value,
          width: 126,
        ),
        _filter(
          'All categories',
          _category,
          incidentCategories,
          (value) => _category = value,
          width: 154,
        ),
      ],
      _filter(
        'All statuses',
        _status,
        incidentStatuses,
        (value) => _status = value,
        width: 130,
      ),
      if (_advanced)
        _filter(
          'All dates',
          _days?.toString(),
          const {
            '7': 'Last 7 days',
            '30': 'Last 30 days',
            '90': 'Last 90 days',
          },
          (value) => _days = int.tryParse(value ?? ''),
          width: 122,
        ),
      OutlinedButton(onPressed: _reset, child: const Text('Clear Filters')),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth >= (_advanced ? 860 : 560)) {
          return Row(
            children: [
              Expanded(child: search),
              for (final control in controls) ...[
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
            Wrap(spacing: 8, runSpacing: 8, children: controls),
          ],
        );
      },
    );
  }

  Widget _table(BuildContext context, List<IncidentRecord> rows) {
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
            width: box.maxWidth < 780 ? 780 : box.maxWidth,
            child: Table(
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              columnWidths: const {
                0: FlexColumnWidth(.95),
                1: FlexColumnWidth(1.55),
                2: FlexColumnWidth(1.15),
                3: FlexColumnWidth(.75),
                4: FlexColumnWidth(1.05),
                5: FlexColumnWidth(1.1),
                6: FlexColumnWidth(1),
                7: FixedColumnWidth(94),
              },
              border: TableBorder(
                horizontalInside: BorderSide(color: colors.outlineVariant),
              ),
              children: [
                TableRow(
                  decoration: BoxDecoration(color: colors.surfaceContainerLow),
                  children: [
                    for (final label in const [
                      'Incident Reference',
                      'Incident Title',
                      'Category',
                      'Severity',
                      'Reported By',
                      'Date Reported',
                      'Status',
                      'Actions',
                    ])
                      cell(Text(label, style: theme.textTheme.labelMedium)),
                  ],
                ),
                for (final row in rows)
                  TableRow(
                    children: [
                      cell(
                        Tooltip(
                          message: incidentReference(row),
                          child: Text(
                            incidentReference(row),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      cell(
                        Text(
                          row['title']?.toString() ?? 'Unavailable',
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      cell(Text(incidentLabel(row['category']))),
                      cell(IncidentBadge(row['severity'])),
                      cell(
                        Text(
                          incidentActor(row, 'reported_by_name', 'created_by'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      cell(Text(accountDate(row['created_at']))),
                      cell(IncidentBadge(row['status'])),
                      cell(
                        OutlinedButton(
                          onPressed: () => _details(row),
                          child: const Text('Details'),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _directory(
    BuildContext context,
    List<IncidentRecord> rows,
    int total,
  ) {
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
                  Text(
                    'Security incidents',
                    style: theme.textTheme.titleMedium,
                  ),
                  Text(
                    'Review incident records and their current investigation status.',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
              if (!_loading && _error == null)
                Text('${rows.length} shown of $total incidents'),
            ],
          ),
          const SizedBox(height: 12),
          _filters(context),
          const SizedBox(height: 12),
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
                child: Text('No recorded incidents match these filters.'),
              ),
            )
          else ...[
            _table(context, rows),
            const SizedBox(height: 12),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                Text(
                  'Showing ${_page * _pageSize + 1}\u2013${_page * _pageSize + rows.length} of $total',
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
        .whereType<Map>()
        .map(IncidentRecord.from)
        .toList();
    final total = (_data?['total'] as num?)?.toInt() ?? 0;
    return AccountDesign(
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          return ColoredBox(
            color: theme.colorScheme.surface,
            child: LayoutBuilder(
              builder: (context, box) {
                final heading = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'KAISA / SYSTEM ADMINISTRATION / INCIDENTS',
                      style: theme.textTheme.labelSmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Security Management',
                      style: theme.textTheme.headlineSmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Record, investigate, and resolve system security incidents.',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ],
                );
                final actions = Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _loading ? null : _load,
                      icon: const Icon(Icons.refresh, size: 16),
                      label: const Text('Refresh'),
                    ),
                    FilledButton.icon(
                      onPressed: _loading || _error != null ? null : _create,
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text('Create Incident'),
                    ),
                  ],
                );
                return ListView(
                  padding: EdgeInsets.all(box.maxWidth < 650 ? 12 : 24),
                  children: [
                    if (box.maxWidth >= 590)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(child: heading),
                          const SizedBox(width: 12),
                          actions,
                        ],
                      )
                    else ...[
                      heading,
                      const SizedBox(height: 12),
                      actions,
                    ],
                    if (summary != null) ...[
                      const SizedBox(height: 18),
                      IncidentMetrics(summary: summary),
                    ],
                    const SizedBox(height: 18),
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
