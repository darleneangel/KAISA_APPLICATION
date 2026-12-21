import '../../../core/services/kaisa_pdf_report.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/database_reconciler.dart';
import '../../resident/widgets/kaisa_resident_design.dart';
import 'community_analytics_charts.dart';
import 'community_analytics_export.dart';
import 'community_report_visuals.dart';
import 'verification_review_design.dart';

typedef _Row = Map<String, dynamic>;

String _day(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';
DateTime? _pht(Object? value) => DateTime.tryParse(
  value?.toString() ?? '',
)?.toUtc().add(const Duration(hours: 8));
String _dateTime(Object? value) {
  final date = _pht(value);
  if (date == null) return 'Unavailable';
  return '${_day(date)} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')} (PHT)';
}

List<_Row> _records(Object? raw) =>
    (raw as List? ?? []).map((entry) => _Row.from(entry as Map)).toList();

class CommunityReportsData {
  const CommunityReportsData();

  SupabaseClient get _client => Supabase.instance.client;

  Future<Map<String, dynamic>> summary(
    DateTimeRange range,
    String? organizationId,
    String? category,
  ) => _client.rpc<Map<String, dynamic>>(
    'kaisa_community_report_scope',
    params: {
      'p_from': _day(range.start),
      'p_to': _day(range.end),
      'p_organization_id': organizationId,
      'p_category': category,
    },
  );

  Future<List<Map<String, dynamic>>> activity(DateTimeRange range) async {
    final start = _day(range.start);
    final end = _day(range.end);
    final matches = <_Row>[];
    final seen = <String>{};
    var offset = 0;
    while (true) {
      final response = await _client.rpc<Map<String, dynamic>>(
        'kaisa_community_audit_logs',
        params: {
          'p_offset': offset,
          'p_module': 'All',
          'p_query': '',
          'p_days': 0,
        },
      );
      final page = _records(response['rows']);
      var reachedStart = false;
      for (final row in page) {
        final date = _pht(row['created_at']);
        if (date == null) continue;
        final day = _day(date);
        if (day.compareTo(start) < 0) {
          reachedStart = true;
          break;
        }
        if (day.compareTo(end) > 0) continue;
        if (seen.add("${row['category']}:${row['id']}")) matches.add(row);
      }
      offset += page.length;
      if (reachedStart ||
          page.isEmpty ||
          offset >= (response['total'] as num).toInt()) {
        return matches;
      }
    }
  }

  Future<List<Map<String, dynamic>>> registry() async =>
      _records(await _client.rpc('kaisa_community_organization_registry'));

  Future<String?> save(
    String name,
    List<List<String>> rows, {
    required bool pdf,
    required String title,
    String? appliedScope,
  }) => CommunityReportExport.saveRows(
    name,
    rows,
    pdf: pdf,
    title: title,
    appliedScope: appliedScope,
    preparedBy: KaisaPdfReport.preparedBy(
      _client.auth.currentUser,
      'Community Affairs Administrator',
    ),
  );
}

enum _Tab { overview, residents, organizations, activity }

enum _Export {
  full(
    'Full Governance Summary',
    'All aggregate sections',
    Icons.picture_as_pdf_outlined,
  ),
  residents(
    'Resident Distribution & Tiers',
    'Barangay and tier counts',
    Icons.groups_outlined,
  ),
  organizations(
    'Organization Registry & Admin Coverage',
    'Publication, category, and coverage counts',
    Icons.apartment_outlined,
  ),
  activity(
    'Administrative Activity Log',
    'Recorded actions in the selected dates',
    Icons.history,
  ),
  registry(
    'All Listed Organizations',
    'Registry directory and publication status',
    Icons.list_alt_outlined,
  ),
  roster(
    'Organization Members Roster',
    'Membership roster data is unavailable in this workspace',
    Icons.badge_outlined,
  );

  const _Export(this.title, this.description, this.icon);
  final String title;
  final String description;
  final IconData icon;
}

const _residentSections = {
  'Resident tiers',
  'Barangay distribution',
  'New resident profiles by month',
};
const _participationMetrics = [
  'Approved memberships',
  'Events in period',
  'Active registrations in period',
  'Attendance records in period',
  'Unique attendees in period',
  'Certificates issued in period',
];
const _organizationSections = {
  'Representative coverage',
  'Publication status',
  'Organization categories',
  'New organizations by month',
  'Event status in period',
};

class VerificationReportsPage extends StatefulWidget {
  const VerificationReportsPage({
    super.key,
    this.data = const CommunityReportsData(),
  });

  final CommunityReportsData data;

  @override
  State<VerificationReportsPage> createState() =>
      _VerificationReportsPageState();
}

class _VerificationReportsPageState extends State<VerificationReportsPage> {
  static DateTime get _today {
    final now = DateTime.now().toUtc().add(const Duration(hours: 8));
    return DateTime(now.year, now.month, now.day);
  }

  static DateTimeRange _lastDays(int days) {
    final today = _today;
    return DateTimeRange(
      start: DateTime(today.year, today.month, today.day - days + 1),
      end: today,
    );
  }

  DateTimeRange _range = _lastDays(90);
  final _activitySearch = TextEditingController();
  String? _organizationId;
  DatabaseReconciler? _reconciler;
  String? _category;
  String _preset = '90';
  _Row? _report;
  List<_Row> _audit = [];
  List<_Row> _organizations = [];
  List<String> _categories = [];
  bool _loading = true;
  bool _auditLoading = true;
  bool _auditError = false;
  bool _exporting = false;
  String? _error;
  int _request = 0;
  int _activityPage = 0;
  _Tab _tab = _Tab.overview;

  @override
  void initState() {
    super.initState();
    if (identical(widget.data, const CommunityReportsData())) {
      _reconciler = DatabaseReconciler(
        client: Supabase.instance.client,
        tables: const {
          'kaisa_events': null,
          'kaisa_event_registrations': null,
          'kaisa_event_attendance': null,
          'kaisa_resident_certificates': null,
          'kaisa_organizations': null,
          'kaisa_organization_memberships': null,
        },
        refresh: () async {
          if (!_loading && !_exporting) await _load(background: true);
        },
        visible: () => mounted && ModalRoute.isCurrentOf(context) != false,
      );
    }
    _load();
  }

  @override
  void dispose() {
    _reconciler?.dispose();
    _activitySearch.dispose();
    super.dispose();
  }

  Future<void> _load({bool background = false}) async {
    final token = ++_request;
    final range = _range;
    final organizationId = _organizationId;
    final category = _category;
    if (!background)
      setState(() {
        _loading = true;
        _auditLoading = true;
        _auditError = false;
        _error = null;
        _report = null;
        _audit = [];
        _activityPage = 0;
      });
    try {
      final result = await widget.data.summary(range, organizationId, category);
      if (!mounted || token != _request) return;
      setState(() {
        _report = result;
        _error = null;
        _organizations = _records(result['organizations']);
        _categories = List<String>.from(result['categories'] as List? ?? []);
        _loading = false;
      });
      unawaited(_loadActivity(token, range));
    } catch (error) {
      if (!mounted || token != _request) return;
      setState(() {
        _report = null;
        _audit = [];
        _auditLoading = false;
        _error = error is PostgrestException && error.code == 'PGRST202'
            ? 'Organization analytics are awaiting the database migration.'
            : error is PostgrestException && error.code == '42501'
            ? 'Community Affairs administrator access is required.'
            : 'Unable to retrieve the report. Please try again.';
        _loading = false;
      });
    }
  }

  Future<void> _loadActivity(int token, DateTimeRange range) async {
    try {
      final result = await widget.data.activity(range);
      if (!mounted || token != _request) return;
      setState(() {
        final ids = (_report?['scope_ids'] as List? ?? const []).toSet();
        _audit = _organizationId != null || _category != null
            ? result.where((row) => ids.contains(row['reference'])).toList()
            : result;
        _auditLoading = false;
        _auditError = false;
      });
    } catch (_) {
      if (!mounted || token != _request) return;
      setState(() {
        _audit = [];
        _auditLoading = false;
        _auditError = true;
      });
    }
  }

  Future<void> _chooseDates() async {
    final selected = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: _today,
      initialDateRange: _range,
      builder: (context, child) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620, maxHeight: 720),
          child: child!,
        ),
      ),
    );
    if (!mounted || selected == null) return;
    final first = DateUtils.dateOnly(selected.start);
    final last = DateUtils.dateOnly(selected.end);
    final days = DateTime.utc(
      last.year,
      last.month,
      last.day,
    ).difference(DateTime.utc(first.year, first.month, first.day)).inDays;
    if (days > 366) {
      _message('Choose a range of at most 367 days.');
      return;
    }
    setState(() {
      _preset = 'custom';
      _range = selected;
    });
    await _load();
  }

  void _choosePreset(String? value) {
    if (value == null) return;
    if (value == 'custom') {
      _chooseDates();
      return;
    }
    setState(() {
      _preset = value;
      final today = _today;
      _range = value == 'ytd'
          ? DateTimeRange(start: DateTime(today.year), end: today)
          : _lastDays(int.parse(value));
    });
    _load();
  }

  void _reset() {
    setState(() {
      _range = _lastDays(90);
      _preset = '90';
      _organizationId = null;
      _category = null;
      _activitySearch.clear();
    });
    _load();
  }

  void _message(String message) {
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _export(
    _Export kind, {
    required bool pdf,
    _Row? activity,
  }) async {
    final report = _report;
    if (_exporting || _loading || report == null || kind == _Export.roster) {
      return;
    }
    if (kind == _Export.activity && (_auditLoading || _auditError)) return;
    setState(() => _exporting = true);
    try {
      final data = await _exportRows(kind, report, activity, pdf: pdf);
      if (!mounted) return;
      await widget.data.save(
        "kaisa_community_${kind.name}${activity == null ? '' : '_record'}_${report['to']}",
        data,
        pdf: pdf,
        title: kind.title,
        appliedScope: switch (kind) {
          _Export.activity =>
            '${KaisaPdfReport.date(report['from'])} – ${KaisaPdfReport.date(report['to'])} | Administrative activity',
          _Export.registry =>
            '${report['organization_name'] ?? 'All organizations'} | ${report['category'] ?? 'All categories'}',
          _ => null,
        },
      );
      _message('Export completed. Check your downloads.');
    } catch (_) {
      _message('Export failed. Please try again.');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<List<List<String>>> _exportRows(
    _Export kind,
    _Row report,
    _Row? activity, {
    required bool pdf,
  }) async {
    if (kind == _Export.registry) {
      final registry = await widget.data.registry();
      final category = report['category'];
      return [
        ['Organization', 'Category', 'Location', 'Status'],
        for (final row in registry)
          if ((report['organization_id'] == null ||
                  row['id'] == report['organization_id']) &&
              (category == null ||
                  (row['category']?.toString().trim().isNotEmpty == true
                          ? row['category'].toString().trim()
                          : 'Uncategorized') ==
                      category))
            [
              '${row['name'] ?? ''}',
              '${row['category'] ?? ''}',
              '${row['location'] ?? ''}',
              '${row['status'] ?? ''}',
            ],
      ];
    }
    if (kind == _Export.activity) {
      return [
        ['Date & time (PHT)', 'Module', 'Action', 'Target organization'],
        for (final row in activity == null ? _audit : [activity])
          [
            pdf
                ? KaisaPdfReport.date(row['created_at'], withTime: true)
                : _dateTime(row['created_at']),
            '${row['category'] ?? ''}',
            '${row['action'] ?? ''}',
            '${row['subject'] ?? ''}',
          ],
      ];
    }
    final full = CommunityReportExport.rows(report);
    if (kind == _Export.full) return full;
    final sections = kind == _Export.residents
        ? _residentSections
        : _organizationSections;
    final metricLabels = kind == _Export.residents
        ? {
            'Resident profiles',
            'Tier 2 residents',
            'New resident profiles in period',
          }
        : {
            'Registered organizations',
            'Organizations with assigned admin',
            'New organizations in period',
            ..._participationMetrics,
          };
    return [
      full.first,
      for (final row in full.skip(1))
        if (row.first == 'Scope' ||
            sections.contains(row.first) ||
            (row.first == 'Summary' && metricLabels.contains(row[1])))
          row,
    ];
  }

  List<ReportCount> _counts(String section, {bool largestFirst = false}) {
    final rows = [
      for (final row in _records(_report?['groups']))
        if (row['section'] == section)
          (label: '${row['label']}', count: (row['count'] as num).toInt()),
    ];
    if (largestFirst) rows.sort((a, b) => b.count.compareTo(a.count));
    return rows;
  }

  int? _metric(String key) =>
      ((_report?['metrics'] as Map?)?[key] as num?)?.toInt();

  @override
  Widget build(BuildContext context) => Theme(
    data: KaisaTypography.homeTheme(context),
    child: Builder(
      builder: (context) {
        final theme = Theme.of(context);
        return Material(
          color: theme.colorScheme.surfaceContainerLow,
          child: LayoutBuilder(
            builder: (context, bounds) {
              final narrow = bounds.maxWidth < 690;
              return ListView(
                padding: EdgeInsets.fromLTRB(
                  narrow ? 14 : 28,
                  24,
                  narrow ? 14 : 28,
                  36,
                ),
                children: [
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1280),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _header(context, narrow),
                          const SizedBox(height: 20),
                          _filters(context),
                          if (_exporting || _loading)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 8),
                              child: LinearProgressIndicator(),
                            ),
                          const SizedBox(height: 18),
                          if (_error != null)
                            VerificationPanel(
                              child: Column(
                                children: [
                                  Text(_error!, textAlign: TextAlign.center),
                                  const SizedBox(height: 8),
                                  OutlinedButton(
                                    onPressed: _load,
                                    child: const Text('Retry'),
                                  ),
                                ],
                              ),
                            )
                          else if (_report != null) ...[
                            _metrics(context),
                            const SizedBox(height: 18),
                            ..._charts(context),
                            _exportCenter(context),
                            if (_tab == _Tab.overview ||
                                _tab == _Tab.activity) ...[
                              const SizedBox(height: 18),
                              _activityTable(context),
                            ],
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    ),
  );

  Widget _header(BuildContext context, bool narrow) {
    final theme = Theme.of(context);
    final disabled = _loading || _exporting;
    final canExport = !disabled && _report != null;
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.end,
      spacing: 16,
      runSpacing: 12,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'KAISA / COMMUNITY AFFAIRS / GOVERNANCE',
              style: theme.textTheme.labelSmall?.copyWith(
                letterSpacing: 1,
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              'Reports & Analytics',
              style:
                  (narrow
                          ? theme.textTheme.headlineMedium
                          : theme.textTheme.headlineLarge)
                      ?.copyWith(color: theme.colorScheme.primary),
            ),
            const SizedBox(height: 5),
            const Text(
              'Resident profiles, organization registry, and recorded administrative activity.',
            ),
          ],
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: disabled ? null : _load,
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('Refresh'),
            ),
            OutlinedButton.icon(
              onPressed: canExport
                  ? () => _export(_Export.full, pdf: false)
                  : null,
              icon: const Icon(Icons.download_outlined, size: 18),
              label: const Text('Export CSV'),
            ),
            FilledButton.icon(
              onPressed: canExport
                  ? () => _export(_Export.full, pdf: true)
                  : null,
              icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
              label: const Text('Export Full PDF Report'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _select(
    String label,
    String? value,
    Map<String, String> choices,
    ValueChanged<String?> onChanged,
  ) => SizedBox(
    width: 185,
    child: DropdownButtonFormField<String>(
      key: ValueKey('$label:$value'),
      initialValue: choices.containsKey(value) ? value : '',
      isExpanded: true,
      decoration: InputDecoration(
        labelText: label,
        isDense: true,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
      ),
      items: [
        for (final entry in choices.entries)
          DropdownMenuItem(
            value: entry.key,
            child: Text(entry.value, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: _loading || _exporting ? null : onChanged,
    ),
  );

  Widget _filters(BuildContext context) {
    final theme = Theme.of(context);
    return VerificationPanel(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 11,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _select('Quick ranges', _preset, const {
                '90': 'Last 90 days',
                '30': 'Last 30 days',
                '7': 'Last 7 days',
                '365': 'Last 365 days',
                'ytd': 'Year to date',
                'custom': 'Custom range',
              }, _choosePreset),
              OutlinedButton.icon(
                onPressed: _loading || _exporting ? null : _chooseDates,
                icon: const Icon(Icons.calendar_today_outlined, size: 16),
                label: Text('${_day(_range.start)} – ${_day(_range.end)}'),
              ),
              _select(
                'Organization',
                _organizationId,
                {
                  '': 'All Organizations',
                  for (final row in _organizations)
                    '${row['id']}': '${row['name']}',
                  if (_organizationId != null &&
                      !_organizations.any(
                        (row) => row['id'] == _organizationId,
                      ))
                    _organizationId!: 'Organization unavailable',
                },
                (value) {
                  setState(() => _organizationId = value == '' ? null : value);
                  _load();
                },
              ),
              _select(
                'Organization category',
                _category,
                {
                  '': 'All categories',
                  for (final value in _categories) value: value,
                },
                (value) {
                  setState(() => _category = value == '' ? null : value);
                  _load();
                },
              ),
              TextButton(
                onPressed: _loading || _exporting ? null : _reset,
                child: const Text('Reset'),
              ),
            ],
          ),
          const Divider(height: 24),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 12,
            runSpacing: 5,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Wrap(
                spacing: 7,
                runSpacing: 6,
                children: [
                  for (final tab in _Tab.values)
                    ChoiceChip(
                      label: Text(
                        tab.name[0].toUpperCase() + tab.name.substring(1),
                      ),
                      selected: _tab == tab,
                      onSelected: (_) => setState(() => _tab = tab),
                    ),
                ],
              ),
              if (_report != null)
                Text(
                  'Updated ${_dateTime(_report?['generated_at'])}',
                  style: theme.textTheme.labelSmall,
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Dates filter new records and citywide activity in Philippine time. Barangay filters residents, and category filters organizations. Current totals are snapshots.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _grid(
    List<Widget> children, {
    int maxColumns = 2,
    double minimum = 365,
    double gap = 16,
  }) => LayoutBuilder(
    builder: (context, box) {
      final columns = (box.maxWidth / minimum).floor().clamp(1, maxColumns);
      final width = (box.maxWidth - (columns - 1) * gap) / columns;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final child in children) SizedBox(width: width, child: child),
        ],
      );
    },
  );

  Widget _metrics(BuildContext context) {
    final residentPeriod = _metric('New resident profiles in period');
    final orgPeriod = _metric('New organizations in period');
    final items = [
      if (_tab == _Tab.overview || _tab == _Tab.residents) ...[
        (
          'Resident profiles',
          _metric('Resident profiles'),
          residentPeriod == null
              ? 'Current snapshot'
              : '$residentPeriod new in period',
          Icons.groups_outlined,
        ),
        (
          'Tier 2 residents',
          _metric('Tier 2 residents'),
          'Current Tier 2 entitlements',
          Icons.verified_outlined,
        ),
      ],
      if (_tab == _Tab.overview || _tab == _Tab.organizations) ...[
        (
          'Registered organizations',
          _metric('Registered organizations'),
          orgPeriod == null ? 'Current snapshot' : '$orgPeriod new in period',
          Icons.apartment_outlined,
        ),
        (
          'Organizations with assigned admin',
          _metric('Organizations with assigned admin'),
          'Approved Admin membership',
          Icons.admin_panel_settings_outlined,
        ),
      ],
      if (_tab == _Tab.organizations)
        for (final label in _participationMetrics)
          if (_metric(label) != null)
            (
              label,
              _metric(label),
              label == 'Approved memberships'
                  ? 'Current approved memberships'
                  : 'Selected date range',
              Icons.insights_outlined,
            ),
      if (_tab == _Tab.activity)
        (
          'Recorded administrative actions',
          _counts(
            'Administrative activity',
          ).fold(0, (total, row) => total + row.count),
          'Selected scope and dates',
          Icons.history,
        ),
    ];
    final theme = Theme.of(context);
    return _grid(
      [
        for (final (index, (label, value, detail, icon)) in items.indexed)
          VerificationPanel(
            padding: EdgeInsets.zero,
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ColoredBox(
                    color: index.isOdd
                        ? const Color(0xfffdbc19)
                        : theme.colorScheme.primary,
                    child: const SizedBox(width: 4, height: 114),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(11, 12, 11, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Text(
                                  label.toUpperCase(),
                                  style: theme.textTheme.labelSmall,
                                ),
                              ),
                              const SizedBox(width: 5),
                              Icon(
                                icon,
                                size: 19,
                                color: theme.colorScheme.primary,
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            value?.toString() ?? '—',
                            style: KaisaTypography.metric(
                              theme.textTheme.headlineMedium!.copyWith(
                                color: theme.colorScheme.primary,
                              ),
                            ),
                          ),
                          const SizedBox(height: 5),
                          _chip(context, detail),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
      maxColumns: 4,
      minimum: 190,
      gap: 12,
    );
  }

  Widget _chip(BuildContext context, String label) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onPrimaryContainer,
          ),
        ),
      ),
    );
  }

  Widget _distribution(String title, String section, String caption) =>
      ReportChartPanel(
        title: title,
        subtitle: caption,
        child: ReportDistribution(counts: _counts(section)),
      );

  Widget _bars(String title, String section, String caption) =>
      ReportChartPanel(
        title: title,
        subtitle: caption,
        child: ReportRankedBars(counts: _counts(section, largestFirst: true)),
      );

  Widget _monthly(String section) => CommunityAggregateChart(
    title: section,
    rows: _records(
      _report?['groups'],
    ).where((row) => row['section'] == section).toList(),
    dashboardStyle: true,
  );

  List<Widget> _charts(BuildContext context) {
    final resident = _tab == _Tab.overview || _tab == _Tab.residents;
    final organizations = _tab == _Tab.overview || _tab == _Tab.organizations;
    const residentMonth = 'New resident profiles by month';
    const organizationMonth = 'New organizations by month';
    return [
      if (resident || organizations) ...[
        _grid([
          if (resident)
            _distribution(
              'Resident Tiers',
              'Resident tiers',
              'Current citywide resident entitlements',
            ),
          if (organizations)
            _distribution(
              'Admin Assignment Coverage',
              'Representative coverage',
              'Organizations with an approved Admin membership',
            ),
          if (resident) _monthly(residentMonth),
          if (organizations) _monthly(organizationMonth),
          if (_tab == _Tab.residents)
            _bars(
              'Barangay Distribution',
              'Barangay distribution',
              'Current resident profiles by barangay',
            ),
          if (_tab == _Tab.organizations) ...[
            _distribution(
              'Event Status',
              'Event status in period',
              'Events in the selected organizations and dates',
            ),
            _distribution(
              'Publication Status',
              'Publication status',
              'Current status of registered organizations',
            ),
            _distribution(
              'Organization Categories',
              'Organization categories',
              'Current registered organizations by category',
            ),
          ],
        ]),
        const SizedBox(height: 18),
      ],
      if (_tab == _Tab.overview) ...[
        ReportChartPanel(
          title: 'Cumulative Civic Growth',
          subtitle:
              'Running totals of new records from the start of the selected period',
          child: ReportCumulativeGrowth(
            residents: _counts(residentMonth),
            organizations: _counts(organizationMonth),
          ),
        ),
        const SizedBox(height: 20),
        Text(
          'Registry Changes & Coverage',
          style: Theme.of(context).textTheme.headlineMedium,
        ),
        const SizedBox(height: 4),
        const Text(
          'Current coverage and month-to-month changes in new registrations.',
        ),
        const SizedBox(height: 12),
        _grid([
          _coverage(),
          ReportChartPanel(
            title: 'Change in New Registrations',
            subtitle:
                'Change from the prior month within the selected period. The first and last months can be partial.',
            child: ReportRankedBars(counts: _monthlyChanges(), signed: true),
          ),
        ]),
        const SizedBox(height: 16),
        _distribution(
          'Organization Categories',
          'Organization categories',
          'Current registered organizations by category',
        ),
        const SizedBox(height: 18),
      ],
      if (_tab == _Tab.activity) ...[
        _bars(
          'Administrative Activity Breakdown',
          'Administrative activity',
          'Recorded administrative actions in the selected dates',
        ),
        const SizedBox(height: 18),
      ],
    ];
  }

  Widget _coverage() {
    final tier = _metric('Tier 2 residents');
    final residents = _metric('Resident profiles');
    final assignments = _metric('Organizations with assigned admin');
    final organizations = _metric('Registered organizations');
    return ReportChartPanel(
      title: 'Verification & Assignment Coverage',
      subtitle:
          'Share of current residents and organizations that meet each measure',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (tier != null && residents != null)
            _coverageBar('Residents with Tier 2 entitlement', tier, residents),
          if (assignments != null && organizations != null)
            _coverageBar(
              'Organizations with assigned admin',
              assignments,
              organizations,
            ),
          const Text(
            'Historical verification stages and accreditation outcomes are unavailable in this report.',
          ),
        ],
      ),
    );
  }

  Widget _coverageBar(String label, int current, int total) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(
      children: [
        Row(
          children: [
            Expanded(child: Text(label)),
            Text('$current of $total'),
          ],
        ),
        const SizedBox(height: 6),
        LinearProgressIndicator(
          value: total == 0 ? 0 : (current / total).clamp(0, 1).toDouble(),
          minHeight: 8,
          borderRadius: BorderRadius.circular(999),
        ),
      ],
    ),
  );

  List<ReportCount> _monthlyChanges() {
    final monthTotals = <String, int>{};
    for (final row in [
      ..._counts('New resident profiles by month'),
      ..._counts('New organizations by month'),
    ]) {
      monthTotals.update(
        row.label,
        (total) => total + row.count,
        ifAbsent: () => row.count,
      );
    }
    final months = monthTotals.keys.toList()..sort();
    return [
      for (var i = 1; i < months.length; i++)
        (
          label: months[i],
          count: monthTotals[months[i]]! - monthTotals[months[i - 1]]!,
        ),
    ];
  }

  Widget _exportCenter(BuildContext context) {
    final theme = Theme.of(context);
    return VerificationPanel(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Export Current Report',
            style: theme.textTheme.titleLarge?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'The full report exports aggregate counts for the selected filters across all tabs. The registry and activity exports use their listed records.',
          ),
          const SizedBox(height: 14),
          _grid(
            [for (final kind in _Export.values) _exportTile(context, kind)],
            maxColumns: 3,
            minimum: 260,
            gap: 11,
          ),
        ],
      ),
    );
  }

  Widget _exportTile(BuildContext context, _Export kind) {
    final theme = Theme.of(context);
    final disabled =
        _exporting ||
        kind == _Export.roster ||
        (kind == _Export.activity && (_auditLoading || _auditError));
    final formatChoice =
        kind == _Export.residents || kind == _Export.organizations;
    final hint = kind == _Export.roster
        ? kind.description
        : '${kind.description} · ${formatChoice ? 'CSV / PDF' : 'PDF'}';
    final child = Padding(
      padding: const EdgeInsets.all(11),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(kind.title, style: theme.textTheme.titleSmall),
                const SizedBox(height: 2),
                Text(
                  hint,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 7),
          Icon(
            kind.icon,
            size: 20,
            color: disabled
                ? theme.colorScheme.outline
                : theme.colorScheme.primary,
          ),
        ],
      ),
    );
    return VerificationPanel(
      padding: EdgeInsets.zero,
      tinted: kind == _Export.full,
      child: formatChoice
          ? PopupMenuButton<bool>(
              tooltip: 'Export ${kind.title}',
              enabled: !disabled,
              onSelected: (pdf) => _export(kind, pdf: pdf),
              itemBuilder: (_) => const [
                PopupMenuItem(value: false, child: Text('Download CSV')),
                PopupMenuItem(value: true, child: Text('Download PDF')),
              ],
              child: child,
            )
          : InkWell(
              onTap: disabled ? null : () => _export(kind, pdf: true),
              child: child,
            ),
    );
  }

  Widget _activityTable(BuildContext context) {
    final theme = Theme.of(context);
    final terms = _activitySearch.text.toLowerCase().trim().split(
      RegExp(r'\s+'),
    );
    final matching = _audit.where((row) {
      final search = [
        'action',
        'subject',
        'category',
        'reference',
      ].map((key) => '${row[key] ?? ''}').join(' ').toLowerCase();
      return terms.every(search.contains);
    }).toList();
    const pageSize = 8;
    final pages = (matching.length / pageSize).ceil();
    final visible = matching
        .skip(_activityPage * pageSize)
        .take(pageSize)
        .toList();
    return VerificationPanel(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(18),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 14,
              runSpacing: 9,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Recorded Administrative Activity & Breakdown',
                      style: theme.textTheme.titleLarge?.copyWith(
                        color: theme.colorScheme.primary,
                      ),
                    ),
                    Text(
                      'Administrative actions in the selected scope and dates.',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 275),
                  child: TextField(
                    controller: _activitySearch,
                    onChanged: (_) => setState(() => _activityPage = 0),
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search, size: 19),
                      labelText: 'Search target record or action',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          if (_auditLoading)
            const LinearProgressIndicator()
          else if (_auditError)
            Padding(
              padding: const EdgeInsets.all(14),
              child: Wrap(
                spacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text('Unable to retrieve administrative activity.'),
                  OutlinedButton(
                    onPressed: () {
                      setState(() {
                        _auditLoading = true;
                        _auditError = false;
                      });
                      _loadActivity(_request, _range);
                    },
                    child: const Text('Retry activity'),
                  ),
                ],
              ),
            )
          else if (visible.isEmpty)
            Padding(
              padding: const EdgeInsets.all(18),
              child: Text(
                matching.length == _audit.length
                    ? 'No recorded actions in this period.'
                    : 'No matching actions.',
              ),
            )
          else ...[
            LayoutBuilder(
              builder: (context, box) {
                if (box.maxWidth < 770) {
                  return Column(
                    children: [
                      for (final row in visible)
                        ListTile(
                          title: Text(
                            '${row['action'] ?? ''} · ${row['subject'] ?? ''}',
                          ),
                          subtitle: Text(
                            '${_dateTime(row['created_at'])}\n${row['category'] ?? ''}',
                          ),
                          trailing: _activityExport(row),
                        ),
                    ],
                  );
                }
                return _desktopActivity(context, visible);
              },
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '${matching.length} recorded actions',
                    style: theme.textTheme.labelMedium,
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Previous activity page',
                        onPressed: _activityPage > 0
                            ? () => setState(() => _activityPage--)
                            : null,
                        icon: const Icon(Icons.chevron_left),
                      ),
                      Text('Page ${_activityPage + 1} of $pages'),
                      IconButton(
                        tooltip: 'Next activity page',
                        onPressed: _activityPage + 1 < pages
                            ? () => setState(() => _activityPage++)
                            : null,
                        icon: const Icon(Icons.chevron_right),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _desktopActivity(BuildContext context, List<_Row> visible) {
    final theme = Theme.of(context);
    Widget cell(Widget child) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
      child: child,
    );
    return Table(
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      columnWidths: const {
        0: FlexColumnWidth(1.25),
        1: FlexColumnWidth(1.15),
        2: FlexColumnWidth(1.45),
        3: FlexColumnWidth(1.3),
        4: FixedColumnWidth(112),
      },
      border: TableBorder(
        horizontalInside: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      children: [
        TableRow(
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerLow,
          ),
          children: [
            for (final label in [
              'DATE & TIME',
              'ACTION TYPE',
              'TARGET RECORD',
              'PERFORMED BY',
              'EXPORT',
            ])
              cell(
                Semantics(
                  header: true,
                  child: Text(
                    label,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontFamily: 'Inter',
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
          ],
        ),
        for (final row in visible)
          TableRow(
            children: [
              cell(
                Text(
                  _dateTime(row['created_at']),
                  style: theme.textTheme.bodySmall,
                ),
              ),
              cell(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${row['action'] ?? ''}',
                      style: theme.textTheme.titleSmall,
                    ),
                    Text(
                      '${row['category'] ?? ''}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              cell(Text('${row['subject'] ?? ''}')),
              cell(
                Text(
                  '${row['actor'] ?? 'Unavailable'}',
                  style: theme.textTheme.bodySmall,
                ),
              ),
              cell(_activityExport(row, labeled: true)),
            ],
          ),
      ],
    );
  }

  Widget _activityExport(_Row row, {bool labeled = false}) {
    final VoidCallback? export = _exporting
        ? null
        : () => _export(_Export.activity, pdf: true, activity: row);
    if (labeled) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Tooltip(
          message: 'Export activity record as PDF',
          child: OutlinedButton(
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            onPressed: export,
            child: const Text('Export PDF'),
          ),
        ),
      );
    }
    return IconButton(
      tooltip: 'Export activity record as PDF',
      onPressed: export,
      icon: const Icon(Icons.picture_as_pdf_outlined, size: 19),
    );
  }
}
