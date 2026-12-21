import '../../../core/widgets/chart_details_dialog.dart';
import '../../../core/search/search_query.dart';
import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/database_reconciler.dart';
import '../../resident/widgets/kaisa_resident_design.dart';
import '../community_affairs/verification_review_design.dart';
import '../../resident/events/kaisa_events_repository.dart';
import '../../resident/events/resident_event_card.dart';
import '../../resident/organizations/kaisa_organizations_repository.dart';
import '../../resident/organizations/organization_details_page.dart';
import '../../resident/organizations/organization_profile_widgets.dart';
import 'operations_event_details_dialog.dart';
import 'operations_moderation_model.dart';
import 'operations_moderation_service.dart';

part 'organization_monitoring_details.dart';

typedef _Record = Map<String, dynamic>;
typedef OperationsDashboardLoader =
    Future<Map<String, dynamic>> Function(String? organizationId);

const _gold = Color(0xFFFDBC19);

Future<_Record> _loadDashboard(String? id) async {
  final client = Supabase.instance.client;
  return loadOperationsDashboard(id, (name, params) async {
    return await client
        .rpc(name, params: params)
        .timeout(const Duration(seconds: 30));
  });
}

@visibleForTesting
Future<Map<String, dynamic>> loadOperationsDashboard(
  String? id,
  Future<Object?> Function(String, Map<String, dynamic>?) read,
) async {
  try {
    return _Record.from(
      await read('kaisa_operations_dashboard', {'p_organization_id': id})
          as Map,
    );
  } on PostgrestException catch (error) {
    if (error.code != 'PGRST202' && error.code != '42883') rethrow;
  }

  final (registry, monitoring) = await (
    read('kaisa_operations_organization_monitoring', null),
    read('kaisa_operations_event_monitoring', null),
  ).wait;
  final published = _records(
    monitoring,
  ).where((event) => event['publication_status'] == 'published').toList();
  final byName = <String, List<_Record>>{};
  for (final event in published) {
    final name = event['organization_name'];
    if (event['organization_link_status'] != 'matched' || name is! String)
      continue;
    byName.putIfAbsent(name, () => []).add(event);
  }
  final organizations = _records(registry);
  _Record summary(_Record row) {
    final events = byName[_name(row)] ?? const <_Record>[];
    return {
      ...row,
      'event_count': events.length,
      'registrations': events.fold(
        0,
        (int n, e) => n + _count(e, 'registration_count'),
      ),
      'check_ins': events.fold(
        0,
        (int n, e) => n + _count(e, 'attendance_count'),
      ),
      'memberships': row['approved_members'],
      'average_rating': null,
      'rating_count': 0,
    };
  }

  if (id == null) {
    return {
      'organizations': organizations.map(summary).toList(),
      'refreshed_at': DateTime.now().toUtc().toIso8601String(),
      'unlinked_events':
          published.length -
          byName.values.fold<int>(0, (n, events) => n + events.length),
      'ratings_pending': true,
    };
  }
  final row = organizations.where((row) => row['id'] == id).firstOrNull;
  if (row == null) throw StateError('Organization unavailable');
  final events = [...?byName[_name(row)]]
    ..sort((a, b) => '${b['starts_at']}'.compareTo('${a['starts_at']}'));
  return {
    'organization': summary(row),
    'events': [
      for (final event in events.take(10))
        {
          ...event,
          'status': event['schedule_status'],
          'registrations': event['registration_count'],
          'check_ins': event['attendance_count'],
        },
    ],
    'ratings_pending': true,
  };
}

List<_Record> _records(Object? rows) =>
    (rows as List? ?? const []).map((row) => _Record.from(row as Map)).toList();
int _count(_Record row, String key) => (row[key] as num).toInt();
num? _rating(_Record row) => row['average_rating'] as num?;
String _name(_Record row) => row['name'] as String;
String _status(String? value) => switch (value) {
  'published' => 'Published',
  'unpublished' => 'Unpublished',
  'archived' => 'Archived',
  'draft' => 'Draft',
  _ => value ?? 'Unknown',
};
String _ratingLabel(_Record row) =>
    _rating(row)?.toStringAsFixed(2) ?? 'Unrated';

String _date(BuildContext context, Object? value, {bool time = false}) {
  final date = DateTime.tryParse(
    '$value',
  )?.toUtc().add(const Duration(hours: 8));
  if (date == null) return 'Unavailable';
  final local = MaterialLocalizations.of(context);
  final label = local.formatMediumDate(date);
  if (!time) return label;
  return '$label · ${local.formatTimeOfDay(TimeOfDay.fromDateTime(date))} PHT';
}

int _compareNames(_Record a, _Record b) {
  final byName = _name(a).toLowerCase().compareTo(_name(b).toLowerCase());
  return byName != 0 ? byName : '${a['id']}'.compareTo('${b['id']}');
}

int _compareRating(_Record a, _Record b) {
  final byRating = (_rating(b) ?? -1).compareTo(_rating(a) ?? -1);
  if (byRating != 0) return byRating;
  return _count(b, 'rating_count').compareTo(_count(a, 'rating_count'));
}

class LguAdminDashboardPage extends StatefulWidget {
  const LguAdminDashboardPage({
    super.key,
    this.load,
    this.organizationMonitoring = false,
    this.loadEventDetails,
    this.loadEventFeedback,
  });

  final bool organizationMonitoring;
  final OperationsEventDetailLoader? loadEventDetails;
  final OperationsEventFeedbackLoader? loadEventFeedback;

  final OperationsDashboardLoader? load;

  @override
  State<LguAdminDashboardPage> createState() => _LguAdminDashboardPageState();
}

class _LguAdminDashboardPageState extends State<LguAdminDashboardPage> {
  static const _pageSize = 6;
  final _search = TextEditingController();
  _Record? _snapshot, _selectedOrganization;
  DatabaseReconciler? _sync;
  bool _loading = true;
  String? _error, _category, _publication;
  String _sort = 'Name';
  bool _gridView = true;
  Map<String, _Record> _directoryProfiles = {};
  Map<String, String> _directoryDescriptions = {};
  int _page = 0, _request = 0;

  OperationsDashboardLoader get _loader => widget.load ?? _loadDashboard;

  @override
  void initState() {
    super.initState();
    _refresh();
    if (widget.load != null) return;
    _sync = DatabaseReconciler(
      client: Supabase.instance.client,
      tables: {
        'kaisa_organizations': null,
        if (widget.organizationMonitoring) 'kaisa_organization_profiles': null,
        'kaisa_organization_memberships': null,
        'kaisa_organization_follows': null,
        'kaisa_events': null,
        'kaisa_event_feedback': null,
        'kaisa_event_registrations': null,
        'kaisa_event_attendance': null,
      },
      refresh: () async {
        if (!_loading) await _refresh(background: true);
      },
      visible: () => mounted && ModalRoute.isCurrentOf(context) != false,
    );
  }

  @override
  void dispose() {
    _sync?.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _refresh({bool background = false}) async {
    final request = ++_request;
    if (!background) setState(() => _loading = true);
    try {
      final result = await _loader(null);
      if (mounted && request == _request) {
        setState(() {
          _snapshot = result;
          _error = null;
        });
        if (widget.organizationMonitoring && widget.load == null) {
          await _refreshDirectoryMetadata(request);
        }
      }
    } catch (error) {
      if (!mounted || request != _request) return;
      setState(() {
        _snapshot = null;
        _error = switch (error) {
          PostgrestException(code: '42501') =>
            'Operations administrator access is required.',
          PostgrestException(code: 'PGRST202') =>
            'The dashboard is waiting for its database migration.',
          _ =>
            'Unable to load the dashboard. Check your connection and try again.',
        };
      });
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  Future<void> _refreshDirectoryMetadata(int request) async {
    final repository = KaisaOrganizationsRepository.instance;
    Future<void> update<T>(Future<T> read, void Function(T) apply) async {
      try {
        final result = await read.timeout(const Duration(seconds: 12));
        if (mounted && request == _request) setState(() => apply(result));
      } catch (_) {
        // Optional profile fields can be unavailable under current access.
        // Keep the last successful metadata during a temporary outage.
      }
    }

    await Future.wait([
      update(
        repository.profiles(),
        (profiles) => _directoryProfiles = profiles,
      ),
      update(repository.getOrganizations(), (organizations) {
        _directoryDescriptions = {
          for (final organization in organizations)
            organization.id: organization.description,
        };
      }),
    ]);
  }

  Future<void> _open(_Record row) async {
    if (widget.organizationMonitoring) {
      setState(() => _selectedOrganization = row);
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) => _OrganizationDialog(
        organization: row,
        load: _loader,
        loadEventDetails: widget.loadEventDetails,
        loadEventFeedback: widget.loadEventFeedback,
      ),
    );
  }

  void _filter(VoidCallback update) => setState(() {
    update();
    _page = 0;
  });

  @override
  Widget build(BuildContext context) {
    if (_selectedOrganization case final organization?) {
      return _MonitoringDetails(
        key: ValueKey(organization['id']),
        organization: organization,
        load: _loader,
        loadExtras: widget.load == null,
        loadEventDetails: widget.loadEventDetails,
        loadEventFeedback: widget.loadEventFeedback,
        onBack: () => setState(() => _selectedOrganization = null),
      );
    }
    final theme = Theme.of(context);
    final data = _snapshot;
    final content = ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text(
          widget.organizationMonitoring
              ? 'Organization Monitoring'
              : 'Operations Dashboard',
          style: theme.textTheme.headlineLarge,
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 18,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              widget.organizationMonitoring
                  ? 'Monitor organization profiles, activities, and community engagement.'
                  : 'Citywide overview of organizations, events, and participation.',
            ),
            if (data != null)
              Text(
                'Last refreshed ${_date(context, data['refreshed_at'], time: true)}',
                style: theme.textTheme.bodySmall,
              ),
            FilledButton.icon(
              onPressed: _loading ? null : _refresh,
              icon: const Icon(Icons.refresh),
              label: const Text('Refresh data'),
            ),
          ],
        ),
        if (_loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: LinearProgressIndicator(),
          ),
        if (_error != null)
          _Panel(
            title: widget.organizationMonitoring
                ? 'Organization Monitoring unavailable'
                : 'Dashboard unavailable',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_error!),
                if (!widget.organizationMonitoring)
                  TextButton(
                    onPressed: () => context.go(
                      '/lgu-admin/operations/organization-monitoring',
                    ),
                    child: const Text('Open Organization Monitoring'),
                  ),
              ],
            ),
          ),
        if (data != null)
          if (widget.organizationMonitoring) ...[
            const SizedBox(height: 24),
            if (data['ratings_pending'] == true)
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: Text(
                  'Organization-ID matching and event ratings require the dashboard database update.',
                ),
              ),
            _directory(
              context,
              _records(data['organizations']),
              ratingsPending: data['ratings_pending'] == true,
            ),
          ] else
            ..._dashboard(context, data),
      ],
    );
    return widget.organizationMonitoring
        ? Material(color: theme.colorScheme.surfaceContainerLow, child: content)
        : content;
  }

  List<Widget> _dashboard(BuildContext context, _Record data) {
    final all = _records(data['organizations']);
    final byActivity =
        all.where((row) => _count(row, 'event_count') > 0).toList()
          ..sort((a, b) {
            final byEvents = _count(
              b,
              'event_count',
            ).compareTo(_count(a, 'event_count'));
            if (byEvents != 0) return byEvents;
            final byRating = _compareRating(a, b);
            return byRating != 0 ? byRating : _compareNames(a, b);
          });
    final byRating = all.where((row) => _rating(row) != null).toList()
      ..sort((a, b) {
        final byScore = _compareRating(a, b);
        return byScore != 0 ? byScore : _compareNames(a, b);
      });
    final leaders = byActivity.take(4).toList();
    final rated = byRating.take(4).toList();
    final published = all.where((row) => row['status'] == 'published').length;
    int sum(String key) =>
        all.fold(0, (total, row) => total + _count(row, key));

    return [
      const SizedBox(height: 24),
      if (data['ratings_pending'] == true)
        const Padding(
          padding: EdgeInsets.only(bottom: 12),
          child: Text(
            'Showing live Operations records matched by organization name. Rating rankings and organization-ID matching require the database update.',
          ),
        ),
      _ResponsiveGrid(
        columns: 4,
        minimum: 170,
        children: [
          _Metric(
            'Visible organizations',
            '${all.length}',
            '$published published · ${all.length - published} other',
            Icons.apartment_outlined,
          ),
          _Metric(
            'Linked events',
            '${sum('event_count')}',
            'Published events with an organization',
            Icons.event_outlined,
            gold: true,
          ),
          _Metric(
            'Registration records',
            '${sum('registrations')}',
            '${sum('memberships')} approved memberships · ${sum('followers')} follows',
            Icons.how_to_reg_outlined,
          ),
          _Metric(
            'Recorded attendance',
            '${sum('check_ins')}',
            'Confirmed event attendance',
            Icons.fact_check_outlined,
            gold: true,
          ),
        ],
      ),
      if (_count(data, 'unlinked_events') > 0)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            '${data['unlinked_events']} published events have no unique organization link.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      const SizedBox(height: 20),
      _ResponsiveGrid(
        columns: 2,
        minimum: 330,
        children: [
          _Panel(
            title: 'Organization Activity & Event Engagement',
            subtitle:
                'Events and registrations across the most active organizations',
            child: _ActivityChart(rows: leaders, onOpen: _open),
          ),
          _Panel(
            title: 'Organization Publication & Status Breakdown',
            subtitle: 'Current visibility across the organization directory',
            child: _PublicationChart(rows: all),
          ),
        ],
      ),
      const SizedBox(height: 20),
      _ResponsiveGrid(
        columns: 2,
        minimum: 330,
        children: [
          _Panel(
            title: 'Top Performing Organizations',
            subtitle: data['ratings_pending'] == true
                ? 'Most published events matched by organization name'
                : 'Most published events, with event rating as the tiebreaker',
            accent: Theme.of(context).colorScheme.primary,
            child: _Ranking(rows: leaders, rated: false, onOpen: _open),
          ),
          _Panel(
            title: 'Top Rated Organizations',
            subtitle: 'Average star rating from reviews of linked events',
            accent: _gold,
            child: data['ratings_pending'] == true
                ? const Text('Event ratings are awaiting the database update.')
                : _Ranking(rows: rated, rated: true, onOpen: _open),
          ),
        ],
      ),
      const SizedBox(height: 20),
      Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          onPressed: () =>
              context.go('/lgu-admin/operations/organization-monitoring'),
          icon: const Icon(Icons.apartment_outlined),
          label: const Text('Open Organization Monitoring'),
        ),
      ),
    ];
  }

  Widget _directory(
    BuildContext context,
    List<_Record> all, {
    bool ratingsPending = false,
  }) {
    final query = _search.text.trim().toLowerCase();
    final result =
        all.where((row) {
          return (_category == null || row['category'] == _category) &&
              (_publication == null || row['status'] == _publication) &&
              SearchQuery(query).matches([
                row['name'],
                row['category'],
                row['id'],
                row['location'],
              ]);
        }).toList()..sort((a, b) {
          if (_sort == 'Rating') {
            final order = _compareRating(a, b);
            return order == 0 ? _compareNames(a, b) : order;
          }
          final key = switch (_sort) {
            'Events' => 'event_count',
            'Memberships' => 'memberships',
            'Attendance' => 'check_ins',
            'Registrations' => 'registrations',
            _ => null,
          };
          final order = key == null
              ? 0
              : _count(b, key).compareTo(_count(a, key));
          return order == 0 ? _compareNames(a, b) : order;
        });
    final categories =
        all
            .map((row) => row['category'])
            .whereType<String>()
            .where((c) => c.isNotEmpty)
            .toSet()
            .toList()
          ..sort();
    final statuses =
        all
            .map((row) => row['status'])
            .whereType<String>()
            .where((s) => s.isNotEmpty)
            .toSet()
            .toList()
          ..sort();
    final page = math.min(_page, math.max(0, (result.length - 1) ~/ _pageSize));
    final first = page * _pageSize;
    final rows = result.skip(first).take(_pageSize).toList();
    final summary = rows.isEmpty
        ? '0 matching organizations'
        : 'Showing ${first + 1}–${first + rows.length} of ${result.length} organizations';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        _Panel(
          title: 'Organization Directory',
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 270,
                child: TextField(
                  controller: _search,
                  onChanged: (_) => _filter(() {}),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Search name, category, ID or location',
                    isDense: true,
                  ),
                ),
              ),
              _select(
                'All categories',
                _category,
                categories,
                (value) => _category = value,
              ),
              _select(
                'All statuses',
                _publication,
                statuses,
                (value) => _publication = value,
                label: _status,
              ),
              _select(
                'Sort by',
                _sort,
                const [
                  'Name',
                  'Events',
                  'Memberships',
                  'Registrations',
                  'Attendance',
                  'Rating',
                ],
                (value) => _sort = value ?? 'Name',
                label: (value) => 'Sort by $value',
              ),
              TextButton(
                onPressed: () => _filter(() {
                  _search.clear();
                  _category = _publication = null;
                  _sort = 'Name';
                }),
                child: const Text('Clear filters'),
              ),
              SegmentedButton<bool>(
                style: SegmentedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                segments: const [
                  ButtonSegment(
                    value: true,
                    icon: Icon(Icons.grid_view),
                    label: Text('Grid View'),
                  ),
                  ButtonSegment(
                    value: false,
                    icon: Icon(Icons.table_rows_outlined),
                    label: Text('Table View'),
                  ),
                ],
                selected: {_gridView},
                showSelectedIcon: false,
                onSelectionChanged: (selected) =>
                    setState(() => _gridView = selected.single),
              ),
            ],
          ),
        ),
        Text(summary),
        LayoutBuilder(
          builder: (context, constraints) {
            if (rows.isEmpty)
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Text('No organizations match the selected filters.'),
              );
            if (_gridView) {
              return _ResponsiveGrid(
                columns: 3,
                minimum: 260,
                children: [
                  for (final row in rows)
                    _organizationCard(context, row, ratingsPending),
                ],
              );
            }
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: constraints.maxWidth),
                child: DataTable(
                  columnSpacing: 16,
                  horizontalMargin: 12,
                  headingRowColor: WidgetStatePropertyAll(
                    Theme.of(context).colorScheme.surfaceContainerLow,
                  ),
                  headingRowHeight: 42,
                  dataRowMinHeight: 54,
                  dataRowMaxHeight: 74,
                  showCheckboxColumn: false,
                  columns: const [
                    DataColumn(label: Text('Organization')),
                    DataColumn(label: Text('Category')),
                    DataColumn(label: Text('Status')),
                    DataColumn(label: Text('Memberships'), numeric: true),
                    DataColumn(label: Text('Events'), numeric: true),
                    DataColumn(label: Text('Registrations'), numeric: true),
                    DataColumn(label: Text('Attendance'), numeric: true),
                    DataColumn(label: Text('Rating')),
                    DataColumn(label: Text('Details')),
                  ],
                  rows: [
                    for (final row in rows)
                      DataRow(
                        onSelectChanged: (_) => _open(row),
                        cells: [
                          DataCell(
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 295),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                spacing: 10,
                                children: [
                                  _directoryImage(row, cover: false, size: 40),
                                  Flexible(
                                    child: Text(
                                      _name(row),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          DataCell(
                            Text('${row['category'] ?? 'Uncategorized'}'),
                          ),
                          DataCell(
                            _StatusChip(_status(row['status'] as String?)),
                          ),
                          DataCell(Text('${row['memberships']}')),
                          DataCell(Text('${row['event_count']}')),
                          DataCell(Text('${row['registrations']}')),
                          DataCell(Text('${row['check_ins']}')),
                          DataCell(Text(_directoryRating(row, ratingsPending))),
                          DataCell(
                            IconButton(
                              tooltip: 'View ${_name(row)}',
                              icon: const Icon(Icons.chevron_right),
                              onPressed: () => _open(row),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            );
          },
        ),
        if (rows.isNotEmpty) ...[
          const Divider(),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            children: [
              Text(summary),
              Wrap(
                children: [
                  TextButton(
                    onPressed: page == 0
                        ? null
                        : () => setState(() => _page = page - 1),
                    child: const Text('Previous'),
                  ),
                  TextButton(
                    onPressed: first + rows.length >= result.length
                        ? null
                        : () => setState(() => _page = page + 1),
                    child: const Text('Next'),
                  ),
                ],
              ),
            ],
          ),
        ],
      ],
    );
  }

  String _directoryRating(_Record row, bool pending) =>
      pending && _rating(row) == null ? 'Unavailable' : _ratingLabel(row);

  Widget _directoryImage(
    _Record row, {
    required bool cover,
    required double size,
  }) {
    final field = cover ? 'cover_image' : 'logo_image';
    final organizationId = row['id']?.toString();
    final profile = organizationId == null
        ? null
        : _directoryProfiles[organizationId];
    final reference = profile?[field] ?? row[field];
    return ClipRRect(
      borderRadius: BorderRadius.circular(cover ? 0 : 8),
      child: SizedBox(
        width: cover ? double.infinity : size,
        height: size,
        child: OrganizationImage(
          reference: reference is String ? reference : null,
          icon: cover ? Icons.landscape_outlined : Icons.apartment_outlined,
          neutralFallback: true,
        ),
      ),
    );
  }

  Widget _organizationCard(
    BuildContext context,
    _Record row,
    bool ratingsPending,
  ) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final metrics = [
      (
        'Members',
        'Approved memberships',
        moderationText(row['memberships'], 'Unavailable'),
      ),
      (
        'Events',
        'Hosted published events',
        moderationText(row['event_count'], 'Unavailable'),
      ),
      (
        'Attendance',
        'Recorded attendance',
        moderationText(row['check_ins'], 'Unavailable'),
      ),
      ('Rating', 'Average event rating', _directoryRating(row, ratingsPending)),
    ];
    return Card(
      key: ValueKey(row['id']),
      margin: EdgeInsets.zero,
      elevation: 0,
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Stack(
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 26),
                child: _directoryImage(row, cover: true, size: 120),
              ),
              PositionedDirectional(
                top: 10,
                end: 10,
                child: _StatusChip(_status(row['status'] as String?)),
              ),
              PositionedDirectional(
                bottom: 0,
                start: 16,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(3),
                    child: _directoryImage(row, cover: false, size: 50),
                  ),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                Text(
                  moderationText(row['category'], 'Uncategorized'),
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.primary,
                  ),
                ),
                Text(
                  _name(row),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleLarge,
                ),
                Row(
                  spacing: 6,
                  children: [
                    Icon(
                      Icons.location_on_outlined,
                      size: 16,
                      color: colors.onSurfaceVariant,
                    ),
                    Expanded(
                      child: Text(
                        moderationText(row['location'], 'Location unavailable'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                Text(
                  moderationText(
                    row['description'] ?? _directoryDescriptions[row['id']],
                    'Description unavailable.',
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const Divider(),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final columns =
                        constraints.maxWidth >= 235 &&
                            MediaQuery.textScalerOf(context).scale(12) <= 15
                        ? 4
                        : 2;
                    const gap = 4.0;
                    final width =
                        (constraints.maxWidth - (columns - 1) * gap) / columns;
                    return Wrap(
                      spacing: gap,
                      runSpacing: 8,
                      children: [
                        for (final (label, fullLabel, value) in metrics)
                          SizedBox(
                            width: width,
                            child: Tooltip(
                              message: fullLabel,
                              child: Column(
                                children: [
                                  Text(
                                    value,
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.titleSmall,
                                  ),
                                  Text(
                                    label,
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.labelSmall,
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
                const Divider(),
                FilledButton.icon(
                  onPressed: () => _open(row),
                  iconAlignment: IconAlignment.end,
                  icon: const Icon(Icons.arrow_forward, size: 18),
                  label: const Text('View Organization'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _select(
    String fallback,
    String? current,
    List<String> options,
    ValueChanged<String?> change, {
    String Function(String)? label,
  }) {
    final values = {...options, ?current};
    return SizedBox(
      width: 151,
      child: DropdownButton<String>(
        isExpanded: true,
        value: current ?? '',
        items: [
          if (fallback != 'Sort by')
            DropdownMenuItem(value: '', child: Text(fallback)),
          for (final item in values)
            DropdownMenuItem(
              value: item,
              child: Text(
                label?.call(item) ?? item,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: (value) => _filter(() => change(value == '' ? null : value)),
      ),
    );
  }
}

class _ResponsiveGrid extends StatelessWidget {
  const _ResponsiveGrid({
    required this.columns,
    required this.minimum,
    required this.children,
  });
  final int columns;
  final double minimum;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const gap = 14.0;
      final count = math.max(
        1,
        math.min(columns, ((box.maxWidth + gap) / (minimum + gap)).floor()),
      );
      final width = (box.maxWidth - gap * (count - 1)) / count;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final child in children) SizedBox(width: width, child: child),
        ],
      );
    },
  );
}

class _Panel extends StatelessWidget {
  const _Panel({
    required this.title,
    required this.child,
    this.subtitle,
    this.accent,
  });
  final String title;
  final Widget child;
  final String? subtitle;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return VerificationPanel(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (accent != null)
            ColoredBox(color: accent!, child: const SizedBox(height: 3)),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 6,
              children: [
                Text(title, style: theme.textTheme.titleLarge),
                if (subtitle != null)
                  Text(subtitle!, style: theme.textTheme.bodySmall),
                const SizedBox(height: 3),
                SizedBox(width: double.infinity, child: child),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric(
    this.label,
    this.value,
    this.detail,
    this.icon, {
    this.gold = false,
  });
  final String label, value, detail;
  final IconData icon;
  final bool gold;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = gold ? _gold : theme.colorScheme.primary;
    return VerificationPanel(
      padding: EdgeInsets.zero,
      child: chartDrilldown(
        onTap: () => showChartDetails(
          context,
          title: label,
          subtitle: detail,
          result: value,
          icon: icon,
          rows: [(title: label, value: value, subtitle: null)],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ColoredBox(color: accent, child: const SizedBox(height: 3)),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    spacing: 4,
                    children: [
                      Expanded(child: Text(label)),
                      Icon(icon, size: 17),
                    ],
                  ),
                  Text(value, style: theme.textTheme.displaySmall),
                  const Divider(),
                  Text(detail, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip(this.value);
  final String value;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final active = const {'Published', 'Completed', 'Ongoing'}.contains(value);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: active ? colors.primaryContainer : colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        child: Text(
          value,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: active ? colors.onPrimaryContainer : colors.onSurface,
          ),
        ),
      ),
    );
  }
}

class _ActivityChart extends StatelessWidget {
  const _ActivityChart({required this.rows, required this.onOpen});
  final List<_Record> rows;
  final ValueChanged<_Record> onOpen;

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return const Text('No linked published events yet.');
    final colors = Theme.of(context).colorScheme;
    final maximum = rows.fold(
      1,
      (max, row) => math.max(
        max,
        _count(row, 'event_count') + _count(row, 'registrations'),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          children: [
            _Legend('Events', colors.primary),
            const _Legend('Registrations', _gold),
          ],
        ),
        for (final row in rows)
          InkWell(
            onTap: () => onOpen(row),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Text(
                    _name(row),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    '${row['event_count']} events · ${row['registrations']} registrations',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LayoutBuilder(
                      builder: (context, size) => Row(
                        children: [
                          SizedBox(
                            width:
                                size.maxWidth *
                                _count(row, 'event_count') /
                                maximum,
                            height: 8,
                            child: ColoredBox(color: colors.primary),
                          ),
                          SizedBox(
                            width:
                                size.maxWidth *
                                _count(row, 'registrations') /
                                maximum,
                            height: 8,
                            child: const ColoredBox(color: _gold),
                          ),
                          Expanded(
                            child: ColoredBox(
                              color: colors.surfaceContainerHigh,
                              child: const SizedBox(height: 8),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend(this.label, this.color);
  final String label;
  final Color color;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 6,
    children: [
      Icon(Icons.square_rounded, size: 12, color: color),
      Flexible(child: Text(label)),
    ],
  );
}

class _PublicationChart extends StatelessWidget {
  const _PublicationChart({required this.rows});
  final List<_Record> rows;
  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return const Text('No organizations in the directory.');
    final colors = Theme.of(context).colorScheme;
    final counts = <String, int>{};
    for (final row in rows) {
      final label = _status(row['status'] as String?);
      counts.update(label, (count) => count + 1, ifAbsent: () => 1);
    }
    final entries = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    Color color(String status) => switch (status) {
      'Published' => colors.primary,
      'Unpublished' => _gold,
      'Archived' => colors.tertiary,
      _ => colors.outline,
    };

    void open(String status) => showChartDetails(
      context,
      title: status,
      subtitle: 'Organizations in the current registry scope.',
      rows: [
        for (final row in rows)
          if (_status(row['status'] as String?) == status)
            (
              title: '${row['name'] ?? 'Organization'}',
              value: status,
              subtitle: row['category']?.toString(),
            ),
      ],
    );
    return Wrap(
      spacing: 16,
      runSpacing: 12,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(
          width: 145,
          height: 145,
          child: Stack(
            alignment: Alignment.center,
            children: [
              PieChart(
                PieChartData(
                  pieTouchData: PieTouchData(
                    touchCallback: (event, response) {
                      final index =
                          response?.touchedSection?.touchedSectionIndex;
                      if (event is FlTapUpEvent &&
                          index != null &&
                          index >= 0 &&
                          index < entries.length)
                        open(entries[index].key);
                    },
                  ),
                  centerSpaceRadius: 47,
                  sectionsSpace: 0,
                  sections: [
                    for (final entry in entries)
                      PieChartSectionData(
                        value: entry.value.toDouble(),
                        color: color(entry.key),
                        radius: 13,
                        showTitle: false,
                      ),
                  ],
                ),
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${rows.length}',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const Text('Total'),
                ],
              ),
            ],
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            for (final entry in entries)
              chartDrilldown(
                onTap: () => open(entry.key),
                child: _Legend(
                  '${entry.value} ${entry.key} · ${(100 * entry.value / rows.length).toStringAsFixed(1)}%',
                  color(entry.key),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _Ranking extends StatelessWidget {
  const _Ranking({
    required this.rows,
    required this.rated,
    required this.onOpen,
  });
  final List<_Record> rows;
  final bool rated;
  final ValueChanged<_Record> onOpen;

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty)
      return Text(
        rated
            ? 'No verified event ratings yet.'
            : 'No linked published events yet.',
      );
    final colors = Theme.of(context).colorScheme;
    final maximum = rated ? 5 : _count(rows.first, 'event_count');
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final row in rows)
          Expanded(
            child: Tooltip(
              message: _name(row),
              child: InkWell(
                onTap: () => onOpen(row),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 3,
                    vertical: 6,
                  ),
                  child: Column(
                    spacing: 6,
                    children: [
                      Text(
                        rated
                            ? '★ ${_ratingLabel(row)}'
                            : '${row['event_count']} events',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                      SizedBox(
                        height: 90,
                        width: 20,
                        child: Stack(
                          alignment: Alignment.bottomCenter,
                          children: [
                            Container(
                              decoration: BoxDecoration(
                                color: colors.surfaceContainerHigh,
                                borderRadius: BorderRadius.circular(5),
                              ),
                            ),
                            FractionallySizedBox(
                              heightFactor:
                                  (rated
                                      ? _rating(row)!
                                      : _count(row, 'event_count')) /
                                  maximum,
                              widthFactor: 1,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: rated ? _gold : colors.primary,
                                  borderRadius: BorderRadius.circular(5),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Text(
                        _name(row),
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      Text(
                        rated
                            ? '${row['rating_count']} reviews'
                            : _rating(row) == null
                            ? 'Unrated'
                            : '★ ${_ratingLabel(row)}',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _OrganizationDialog extends StatefulWidget {
  const _OrganizationDialog({
    required this.organization,
    required this.load,
    this.loadEventDetails,
    this.loadEventFeedback,
  });
  final OperationsEventDetailLoader? loadEventDetails;
  final OperationsEventFeedbackLoader? loadEventFeedback;
  final _Record organization;
  final OperationsDashboardLoader load;

  @override
  State<_OrganizationDialog> createState() => _OrganizationDialogState();
}

class _OrganizationDialogState extends State<_OrganizationDialog> {
  late Future<_Record> _details = _load();
  _Record get _organization => widget.organization;
  Future<_Record> _load() => widget.load(_organization['id'] as String);
  void _close() => Navigator.of(context).pop();

  @override
  Widget build(BuildContext context) => VerificationReviewDialog(
    title: _name(_organization),
    subtitle:
        '${_organization['category'] ?? 'Uncategorized'} · ${_status(_organization['status'] as String?)}',
    width: 980,
    icon: Icons.apartment_outlined,
    onClose: _close,
    actions: [FilledButton(onPressed: _close, child: const Text('Close'))],
    body: FutureBuilder<_Record>(
      future: _details,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final result = snapshot.data;
        if (result == null || snapshot.hasError)
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Unable to load organization details.'),
              TextButton(
                onPressed: () => setState(() => _details = _load()),
                child: const Text('Retry'),
              ),
            ],
          );
        final row = _Record.from(result['organization'] as Map);
        final events = _records(result['events']);
        final feedback = _records(result['feedback']);
        final theme = Theme.of(context);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [
            _ResponsiveGrid(
              columns: 6,
              minimum: 116,
              children: [
                for (final (label, value) in [
                  ('Organization ID', '${row['id']}'),
                  ('Location', '${row['location'] ?? 'Unavailable'}'),
                  ('Memberships', '${row['memberships']}'),
                  ('Linked events', '${row['event_count']}'),
                  ('Recorded attendance', '${row['check_ins']}'),
                  (
                    'Average rating',
                    _rating(row) == null
                        ? 'Unrated'
                        : '★ ${_ratingLabel(row)} · ${row['rating_count']} reviews',
                  ),
                ])
                  VerificationPanel(
                    tinted: true,
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 5,
                      children: [
                        Text(label, style: theme.textTheme.labelSmall),
                        SelectableText(
                          value,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('Organization profile'),
              expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _ResponsiveGrid(
                  columns: 3,
                  minimum: 180,
                  children: [
                    for (final (key, label) in [
                      ('description', 'Description'),
                      ('mission', 'Mission'),
                      ('contact_email', 'Contact email'),
                      ('website', 'Website'),
                      ('vision', 'Vision'),
                      ('pending_requests', 'Pending membership requests'),
                      ('administrators', 'Approved admin roles'),
                      ('followers', 'Followers'),
                      ('staff_designations', 'Staff designations'),
                      ('upcoming_events', 'Upcoming published events'),
                    ])
                      if (row[key] case final Object value
                          when value.toString().trim().isNotEmpty)
                        VerificationPanel(
                          tinted: true,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 4,
                            children: [
                              Text(label, style: theme.textTheme.labelSmall),
                              SelectableText(value.toString()),
                            ],
                          ),
                        ),
                  ],
                ),
              ],
            ),
            _Panel(
              title: 'Events Created',
              subtitle: events.isEmpty
                  ? null
                  : 'Showing ${events.length} recent published events',
              child: _events(context, events),
            ),
            _Panel(
              title: 'Ratings & Feedback',
              child: result['ratings_pending'] == true
                  ? const Text(
                      'Ratings and feedback are awaiting the database update.',
                    )
                  : _feedback(context, row, result, feedback),
            ),
          ],
        );
      },
    ),
  );

  Future<void> _openEvent(_Record event) async {
    final id = event['id'];
    if (id is! String || id.isEmpty) return;
    final close = await showDialog<bool>(
      context: context,
      builder: (_) => OperationsEventDetailsDialog(
        eventId: id,
        title: event['title'] as String,
        loadDetails: widget.loadEventDetails,
        loadFeedback: widget.loadEventFeedback,
      ),
    );
    if (mounted && close == true) _close();
  }

  Widget _events(BuildContext context, List<_Record> events) {
    if (events.isEmpty) return const Text('No linked published events yet.');
    final colors = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth < 610) {
          return Column(
            children: [
              for (final event in events)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('${event['title']}'),
                  subtitle: Text(
                    '${_date(context, event['starts_at'], time: true)} · '
                    '${event['status']}\n${event['registrations']} registered · ${event['check_ins']} attended',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _openEvent(event),
                ),
            ],
          );
        }
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: box.maxWidth),
            child: DataTable(
              columnSpacing: 18,
              horizontalMargin: 10,
              border: TableBorder(
                horizontalInside: BorderSide(color: colors.outlineVariant),
              ),
              headingRowColor: WidgetStatePropertyAll(
                colors.surfaceContainerLow,
              ),
              headingRowHeight: 42,
              showCheckboxColumn: false,
              columns: const [
                DataColumn(label: Text('Event name')),
                DataColumn(label: Text('Date & time (PHT)')),
                DataColumn(label: Text('Status')),
                DataColumn(label: Text('Registered'), numeric: true),
                DataColumn(label: Text('Attended'), numeric: true),
                DataColumn(label: Text(''), tooltip: 'View event'),
              ],
              rows: [
                for (final event in events)
                  DataRow(
                    onSelectChanged: (_) => _openEvent(event),
                    cells: [
                      DataCell(
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 255),
                          child: Text(
                            '${event['title']}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                      DataCell(
                        Text(_date(context, event['starts_at'], time: true)),
                      ),
                      DataCell(_StatusChip(event['status'] as String)),
                      DataCell(Text('${event['registrations']}')),
                      DataCell(Text('${event['check_ins']}')),
                      DataCell(
                        IconButton(
                          tooltip: 'View event ${event['title']}',
                          onPressed: () => _openEvent(event),
                          icon: const Icon(Icons.chevron_right),
                        ),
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

  Widget _feedback(
    BuildContext context,
    _Record row,
    _Record result,
    List<_Record> feedback,
  ) {
    final total = _count(row, 'rating_count');
    if (total == 0) return const Text('No verified event ratings yet.');
    final distribution = result['distribution'] as Map;
    final theme = Theme.of(context);
    return _ResponsiveGrid(
      columns: 3,
      minimum: 200,
      children: [
        VerificationPanel(
          tinted: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Text(
                '★ ${_ratingLabel(row)}',
                style: KaisaTypography.metric(const TextStyle(fontSize: 24)),
              ),
              Text('Based on $total event reviews'),
              for (var rating = 5; rating >= 1; rating--)
                Row(
                  spacing: 8,
                  children: [
                    Text('$rating ★'),
                    Expanded(
                      child: LinearProgressIndicator(
                        value: (distribution['$rating'] as num? ?? 0) / total,
                        color: _gold,
                        borderRadius: BorderRadius.circular(5),
                        semanticsLabel: '$rating-star reviews',
                      ),
                    ),
                    Text('${distribution['$rating'] ?? 0}'),
                  ],
                ),
            ],
          ),
        ),
        if (feedback.isEmpty) const Text('No written feedback yet.'),
        for (final review in feedback)
          VerificationPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 6,
              children: [
                Text(
                  '${review['event_title']}',
                  style: theme.textTheme.titleSmall,
                ),
                Text(
                  '★ ${review['rating']} / 5 · ${_date(context, review['created_at'])}',
                  style: theme.textTheme.labelSmall,
                ),
                SelectableText('${review['feedback']}'),
              ],
            ),
          ),
      ],
    );
  }
}
