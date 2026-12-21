import '../../../core/widgets/chart_details_dialog.dart';
import '../../../core/search/search_query.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/database_reconciler.dart';
import 'operations_moderation_model.dart';
import 'operations_moderation_service.dart';
import 'operations_participation_model.dart';
import 'operations_report_data.dart';

part 'operations_report_widgets.dart';
part 'operations_report_dialogs.dart';

const _green = Color(0xff00492c);
const _gold = Color(0xfffdbc19);
const _border = Color(0xffd4ded6);
const _blue = Color(0xff536782);
const _series = [
  _green,
  Color(0xff3b8160),
  _gold,
  _blue,
  Color(0xff806098),
  Color(0xff9b5638),
];
const _gap = SizedBox(height: 16);
const _statuses = {
  'pending': 'Pending Review',
  'investigating': 'Under Review',
  'resolved': 'Resolved',
  'dismissed': 'Dismissed',
};

class LguReportsPage extends StatefulWidget {
  const LguReportsPage({
    super.key,
    this.reportLoader,
    this.reportExporter,
    this.moderationService,
  });
  final Future<OperationsReportData> Function(OperationsReportFilters)?
  reportLoader;
  final Future<void> Function(OperationsReportData, String, bool)?
  reportExporter;
  final OperationsModerationService? moderationService;

  @override
  State<LguReportsPage> createState() => _LguReportsPageState();
}

class _LguReportsPageState extends State<LguReportsPage> {
  final _search = TextEditingController();
  late Future<OperationsReportData> _operational;
  Future<List<ModerationReport>>? _private;
  DatabaseReconciler? _reconciler;
  OperationsReportFilters _filters = const OperationsReportFilters();
  OperationsReportFilters _caseFilters = const OperationsReportFilters();
  List<String> _hosts = [], _categories = [];
  String? _caseStatus, _previewTitle;
  int _tab = 0, _revision = 0;
  bool _exporting = false, _reading = false, _reviewing = false;
  String? _sessionId;

  Future<OperationsReportData> Function(OperationsReportFilters) get _fetch =>
      widget.reportLoader ?? OperationsReportData.load;
  OperationsModerationService get _moderation =>
      widget.moderationService ?? OperationsModerationService.instance;

  @override
  void initState() {
    super.initState();
    _operational = _read(_filters);
    if (widget.reportLoader != null) return;
    final db = Supabase.instance.client;
    _sessionId = db.auth.currentUser?.id;
    _reconciler = DatabaseReconciler(
      client: db,
      tables: const {
        'kaisa_events': null,
        'kaisa_event_registrations': null,
        'kaisa_event_attendance': null,
        'kaisa_event_private_reports': null,
      },
      visible: () => mounted && (ModalRoute.isCurrentOf(context) ?? false),
      refresh: () async {
        if (!_reading && !_exporting && !_reviewing && _tab != 2) {
          await _refresh();
        }
      },
    );
  }

  @override
  void dispose() {
    _reconciler?.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<OperationsReportData> _read(OperationsReportFilters filters) async {
    final request = ++_revision;
    _reading = true;
    try {
      final data = await _fetch(filters);
      final activity = data.activity;
      if (mounted && request == _revision && activity != null) {
        _hosts = activity.hosts;
        _categories = activity.categoryOptions;
      }
      return data;
    } finally {
      if (mounted && request == _revision) {
        setState(() => _reading = false);
      }
    }
  }

  void _change(OperationsReportFilters filters) => setState(() {
    _filters = filters;
    _previewTitle = null;
    _operational = _read(filters);
  });

  Future<List<ModerationReport>> _readCases() async {
    final rows = await _moderation.fetchReports();
    return [
      for (final row in rows)
        ModerationReport.fromJson(
          Map<String, dynamic>.of(row.data)
            ..remove('explanation')
            ..remove('latest_reason')
            ..remove('event_description'),
        ),
    ];
  }

  Future<void> _refresh() async {
    if (_tab == 2) return;
    if (_tab == 0) {
      final pending = _read(_filters);
      setState(() {
        _operational = pending;
      });
      try {
        await pending;
      } catch (_) {
        /* FutureBuilder displays retrieval errors. */
      }
    } else {
      final pending = _readCases();
      setState(() {
        _private = pending;
      });
      try {
        await pending;
      } catch (_) {
        /* FutureBuilder displays retrieval errors. */
      }
    }
  }

  Future<void> _export(
    OperationsReportData data,
    String title,
    bool asPdf,
  ) async {
    if (widget.reportExporter case final export?) {
      await export(data, title, asPdf);
      return;
    }
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null ||
        user.id != _sessionId ||
        user.appMetadata['is_super_admin'] != true ||
        user.appMetadata['kaisa_lgu_role'] != 'lgu_operations_admin') {
      throw StateError('Operations administrator session required.');
    }
    final now = DateTime.now();
    final administrator = moderationText(
      user.userMetadata?['full_name'],
      user.email ?? 'Operations Administrator',
    );
    final bytes = await operationalReportBytes(
      data,
      asPdf: asPdf,
      title: title,
      administrator: administrator,
      generated: now,
    );
    if (!mounted || Supabase.instance.client.auth.currentUser?.id != user.id) {
      throw StateError('Session changed.');
    }
    await saveOperationalReport(bytes, asPdf, now);
  }

  Future<void> _exportPreview(OperationsReportData data, bool asPdf) async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      await _export(data, _previewTitle ?? data.filters.type.label, asPdf);
      _message('Report export completed.');
    } catch (_) {
      _message('Could not export the report.');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  void _message(String message) {
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _generate() async {
    final result = await showDialog<_PreviewResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _GenerateReportDialog(
        filters: _filters,
        hosts: _hosts,
        categories: _categories,
        load: _fetch,
        export: _export,
      ),
    );
    if (!mounted || result == null) return;
    if (result.generated) {
      _message('Report export completed.');
      return;
    }
    setState(() {
      _revision++;
      _reading = false;
      _tab = 0;
      _filters = result.data.filters;
      _previewTitle = result.title;
      _operational = Future.value(result.data);
    });
  }

  Future<void> _details(String id) async {
    if (_reviewing) return;
    _reviewing = true;
    try {
      final changed = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _PrivateReportDialog(id: id, service: _moderation),
      );
      if (mounted && changed == true) {
        _message('Review decision recorded.');
        await _refresh();
      }
    } finally {
      _reviewing = false;
    }
  }

  void _selectTab(int i) {
    setState(() => _tab = i);
    if (i == 1) _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ColoredBox(
      color: theme.brightness == Brightness.light
          ? const Color(0xfff6f6fc)
          : theme.colorScheme.surface,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Across(
              heading: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'KAISA / Governance / Reports & Analytics',
                    style: theme.textTheme.labelMedium,
                  ),
                  const SizedBox(height: 5),
                  Text(
                    'Reports & Analytics',
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Text(
                    'Generate operational reports and review community activity across Cavite City.',
                  ),
                ],
              ),
              actions: [
                OutlinedButton.icon(
                  onPressed: _tab == 2 || _exporting ? null : _refresh,
                  icon: const Icon(Icons.refresh, size: 17),
                  label: const Text('Refresh'),
                ),
                FilledButton.icon(
                  onPressed: _exporting || _reading ? null : _generate,
                  style: FilledButton.styleFrom(
                    backgroundColor: _green,
                    foregroundColor: Colors.white,
                  ),
                  icon: const Icon(Icons.description_outlined, size: 17),
                  label: const Text('Generate Report'),
                ),
              ],
            ),
            _gap,
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final (i, title, icon) in const [
                    (0, 'Operational Reports', Icons.assessment_outlined),
                    (1, 'Private Event Reports', Icons.lock_outline),
                    (2, 'Report History', Icons.history),
                  ])
                    DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            color: _tab == i ? _green : Colors.transparent,
                            width: 2,
                          ),
                        ),
                      ),
                      child: TextButton.icon(
                        onPressed: () => _selectTab(i),
                        icon: Icon(icon, size: 17),
                        label: Text(title),
                        style: TextButton.styleFrom(
                          foregroundColor: _tab == i
                              ? theme.colorScheme.primary
                              : theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const Divider(height: 1),
            _gap,
            if (_tab == 0) _operationTab(),
            if (_tab == 1) _privateTab(),
            if (_tab == 2) _historyTab(),
          ],
        ),
      ),
    );
  }

  Widget _operationTab() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _Panel(
        child: _FilterForm(
          filters: _filters,
          hosts: _hosts,
          categories: _categories,
          onChanged: _change,
          onClear: () => _change(const OperationsReportFilters()),
        ),
      ),
      _gap,
      FutureBuilder<OperationsReportData>(
        future: _operational,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const LinearProgressIndicator();
          }
          final data = snapshot.data;
          if (data == null || snapshot.hasError) {
            return _LoadError(
              message: 'Could not load the operational report.',
              retry: _refresh,
            );
          }
          return _operationContent(data);
        },
      ),
    ],
  );

  Widget _operationContent(OperationsReportData data) {
    final rows = data.rows;
    final metrics = data.totals;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Metrics(
          values: metrics,
          icons: const [
            Icons.apartment,
            Icons.event_outlined,
            Icons.people_outline,
            Icons.qr_code_scanner,
          ],
        ),
        if (!data.filters.isAnnouncement) ...[
          _gap,
          _Charts(
            categoryTitle: 'Events by Category',
            breakdownTitle: 'Event Status Breakdown',
            monthTitle: 'Monthly Registrations & Attendance',
            categories: _tally(
              data.events.map((r) => OperationsReportData.label(r['category'])),
            ),
            statuses: _tally(data.events.map(data.eventStatus)),
            months: [
              for (final r in data.months)
                (
                  '${r['month']}',
                  OperationsReportData.count(r, 'registrations'),
                  OperationsReportData.count(r, 'check_ins'),
                ),
            ],
            firstLabel: 'Registrations',
            secondLabel: 'Attendance',
          ),
        ],
        _gap,
        _Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const _SectionTitle('Report Generator Configuration'),
              const SizedBox(height: 5),
              Text(
                data.filters.scope,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final type in OperationsReportType.values)
                    ChoiceChip(
                      label: Text(type.label),
                      selected: type == _filters.type,
                      showCheckmark: false,
                      onSelected: (_) => _change(
                        OperationsReportFilters(
                          type: type,
                          range: _filters.range,
                          host: type == OperationsReportType.announcements
                              ? null
                              : _filters.host,
                          category: type == OperationsReportType.announcements
                              ? null
                              : _filters.category,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        _gap,
        _Panel(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.all(14),
                child: _Across(
                  heading: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const _SectionTitle('Report Preview'),
                      Text(
                        '${_previewTitle ?? data.filters.type.label} · ${rows.length} matching records',
                      ),
                    ],
                  ),
                  actions: [
                    OutlinedButton.icon(
                      onPressed: _exporting || rows.isEmpty
                          ? null
                          : () => _exportPreview(data, true),
                      icon: const Icon(Icons.picture_as_pdf_outlined, size: 16),
                      label: const Text('Export PDF'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _exporting || rows.isEmpty
                          ? null
                          : () => _exportPreview(data, false),
                      icon: const Icon(Icons.table_view_outlined, size: 16),
                      label: const Text('Export CSV'),
                    ),
                  ],
                ),
              ),
              _ReportTable(
                key: ObjectKey(data),
                headers: data.headings,
                count: rows.length,
                cells: (i) => [
                  for (var j = 0; j < rows[i].length; j++)
                    if (data.headings[j].endsWith('Status'))
                      _StatusPill(rows[i][j])
                    else
                      Text(rows[i][j]),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _privateTab() => FutureBuilder<List<ModerationReport>>(
    future: _private,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const LinearProgressIndicator();
      }
      final all = snapshot.data;
      if (all == null || snapshot.hasError) {
        return _LoadError(
          message: 'Could not load confidential event reports.',
          retry: _refresh,
        );
      }
      final f = _caseFilters;
      final query = _search.text.trim().toLowerCase();
      final rows = all
          .where(
            (r) =>
                (f.host == null || f.host == r.host) &&
                (f.category == null || f.category == r.category) &&
                (_caseStatus == null || _caseStatus == r.status) &&
                f.contains(r.data['reported_at']) &&
                SearchQuery(query).matches(['${r.id} ${r.title} ${r.host}']),
          )
          .toList();
      int n(String status) => rows.where((r) => r.status == status).length;
      final byMonth = _tally(
        rows
            .map((r) {
              final date = DateTime.tryParse('${r.data['reported_at']}');
              return date == null
                  ? ''
                  : ParticipationReport.manila(date).substring(0, 7);
            })
            .where((m) => m.isNotEmpty),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Metrics(
            values: {
              'Total Reports': rows.length,
              'Pending Review': n('pending'),
              'Under Review': n('investigating'),
              'Resolved': n('resolved'),
            },
            icons: const [
              Icons.flag_outlined,
              Icons.pending_actions,
              Icons.manage_search,
              Icons.task_alt,
            ],
          ),
          _gap,
          _Charts(
            categoryTitle: 'Reports by Category',
            breakdownTitle: 'Resolution Status Breakdown',
            monthTitle: 'Monthly Report Submissions',
            categories: _tally(rows.map((r) => r.category)),
            statuses: _tally(rows.map((r) => _statuses[r.status]!)),
            months: [
              for (final m in byMonth.keys.toList()..sort())
                (m, byMonth[m]!, 0),
            ],
            firstLabel: 'Submissions',
          ),
          _gap,
          _Panel(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SizedBox(
                        width: 235,
                        child: TextField(
                          controller: _search,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            prefixIcon: Icon(Icons.search),
                            hintText: 'Search reference or event',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      _DateControl(
                        range: f.range,
                        onChanged: (range) => setState(() {
                          _caseFilters = OperationsReportFilters(
                            range: range,
                            host: f.host,
                            category: f.category,
                          );
                        }),
                      ),
                      _SelectBox(
                        label: 'All Organizations',
                        value: f.host,
                        options: _options(all.map((r) => r.host)),
                        onChanged: (host) => setState(
                          () => _caseFilters = OperationsReportFilters(
                            range: f.range,
                            host: host,
                            category: f.category,
                          ),
                        ),
                      ),
                      _SelectBox(
                        label: 'All Categories',
                        value: f.category,
                        options: _options(all.map((r) => r.category)),
                        onChanged: (category) => setState(
                          () => _caseFilters = OperationsReportFilters(
                            range: f.range,
                            host: f.host,
                            category: category,
                          ),
                        ),
                      ),
                      _SelectBox(
                        label: 'All Statuses',
                        value: _caseStatus,
                        options: _statuses.keys.toList(),
                        display: (s) => _statuses[s]!,
                        onChanged: (value) =>
                            setState(() => _caseStatus = value),
                      ),
                      OutlinedButton(
                        onPressed: () => setState(() {
                          _caseFilters = const OperationsReportFilters();
                          _caseStatus = null;
                          _search.clear();
                        }),
                        child: const Text('Clear Filters'),
                      ),
                    ],
                  ),
                ),
                _ReportTable(
                  key: ValueKey((query, f, _caseStatus)),
                  headers: const [
                    'Report Reference',
                    'Event',
                    'Host Organization',
                    'Report Category',
                    'Date Submitted',
                    'Status',
                    'Actions',
                  ],
                  count: rows.length,
                  cells: (i) {
                    final r = rows[i];
                    return [
                      Text(r.id),
                      Text(r.title),
                      Text(r.host),
                      Text(r.category),
                      Text(
                        OperationsReportData.timestamp(r.data['reported_at']),
                      ),
                      _StatusPill(_statuses[r.status]!),
                      OutlinedButton(
                        onPressed: () => _details(r.id),
                        child: const Text('View Details'),
                      ),
                    ];
                  },
                ),
              ],
            ),
          ),
        ],
      );
    },
  );

  Widget _historyTab() => const _Panel(
    padding: EdgeInsets.zero,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.all(16),
          child: _SectionTitle('Report History'),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(14, 0, 14, 14),
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              SizedBox(
                width: 278,
                child: TextField(
                  enabled: false,
                  decoration: InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Search report title or administrator',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              OutlinedButton(onPressed: null, child: Text('All Report Types')),
              OutlinedButton(onPressed: null, child: Text('Date Range')),
            ],
          ),
        ),
        _ReportTable(
          headers: [
            'Report Title',
            'Report Type',
            'Generated By',
            'Reporting Period',
            'Date and Time',
            'Format',
          ],
          count: 0,
          empty:
              'Persistent export history is unavailable. Generated files are delivered to your device.',
        ),
      ],
    ),
  );
}
