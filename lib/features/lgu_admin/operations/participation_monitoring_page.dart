import '../../../core/widgets/chart_details_dialog.dart';
import '../../../core/services/kaisa_pdf_report.dart';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:file_saver/file_saver.dart';
import '../../../core/services/database_reconciler.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'operations_participation_model.dart';
import 'operations_participation_service.dart';

const Color _yellow = Color(0xFFFFC107);
const Color _green = Color(0xff237A50);
const Color _forest = Color(0xff00492C);
const Color _blue = Color(0xff477DB0);
const Color _paper = Color(0xffF6F8F5);

class ParticipationMonitoringPage extends StatefulWidget {
  const ParticipationMonitoringPage({super.key});
  @override
  State<ParticipationMonitoringPage> createState() =>
      _ParticipationMonitoringPageState();
}

class _ParticipationMonitoringPageState
    extends State<ParticipationMonitoringPage> {
  ParticipationReport? _report;
  bool _loading = true, _failed = false, _exporting = false;
  DateTimeRange? _range;
  String? _host, _category;
  int _page = 0;
  DatabaseReconciler? _reconciler;
  static const _pageSize = 10;
  String get _scope =>
      '${_range == null ? 'All dates' : '${ParticipationReport.date(_range!.start)} to ${ParticipationReport.date(_range!.end)}'} | ${_host ?? 'All hosts'} | ${_category ?? 'All categories'}';
  @override
  void initState() {
    super.initState();
    _load();
    final client = Supabase.instance.client;
    _reconciler = DatabaseReconciler(
      client: client,
      tables: const {
        'kaisa_events': null,
        'kaisa_event_registrations': null,
        'kaisa_event_attendance': null,
      },
      refresh: () async {
        if (mounted && !_loading && !_exporting) await _load();
      },
      visible: () => mounted && ModalRoute.isCurrentOf(context) != false,
    );
  }

  @override
  void dispose() {
    _reconciler?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
      _page = 0;
    });
    try {
      final data = await OperationsParticipationService.instance.fetch(
        from: _range?.start,
        to: _range?.end,
        host: _host,
        category: _category,
      );
      if (mounted)
        setState(() {
          _report = data;
          _loading = false;
        });
    } catch (_) {
      if (mounted)
        setState(() {
          _report = null;
          _failed = true;
          _loading = false;
        });
    }
  }

  Future<void> _pickDates() async {
    final now = DateTime.now().toUtc().add(const Duration(hours: 8));
    final today = DateTime(now.year, now.month, now.day);
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      initialDateRange:
          _range ??
          DateTimeRange(
            start: today.subtract(const Duration(days: 29)),
            end: today,
          ),
    );
    if (!mounted || range == null) return;
    setState(() => _range = range);
    await _load();
  }

  Widget _panel(
    Widget child, {
    EdgeInsets padding = const EdgeInsets.all(14),
  }) => Card(
    color: Colors.white,
    elevation: 0,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: const BorderSide(color: Color(0xffE2EBE4)),
    ),
    child: Padding(padding: padding, child: child),
  );
  Widget _metric(String label, int value, IconData icon) => _panel(
    chartDrilldown(
      onTap: () => showChartBreakdown(context, label, value),
      child: SizedBox(
        height: 92,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Icon(icon, color: _green, size: 18),
              ],
            ),
            const Spacer(),
            Text(
              '$value',
              style: const TextStyle(
                fontSize: 25,
                fontWeight: FontWeight.bold,
                color: _forest,
              ),
            ),
          ],
        ),
      ),
    ),
  );
  Widget _filter(
    String label,
    String? value,
    List<String> values,
    ValueChanged<String?> onChanged,
  ) => SizedBox(
    width: 230,
    child: DropdownButtonFormField<String>(
      key: ValueKey('$label:$value'),
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        isDense: true,
      ),
      items: [
        DropdownMenuItem<String>(
          value: null,
          child: Text(
            label == 'Organization' ? 'All organizations' : 'All categories',
          ),
        ),
        ...values.map(
          (v) => DropdownMenuItem(
            value: v,
            child: Text(v, overflow: TextOverflow.ellipsis),
          ),
        ),
      ],
      onChanged: _loading || _exporting ? null : onChanged,
    ),
  );
  Widget _bar(int value, int max, Color color) => Row(
    children: [
      Expanded(
        child: LinearProgressIndicator(
          value: max == 0 ? 0 : value / max,
          minHeight: 10,
          borderRadius: BorderRadius.circular(5),
          color: color,
          backgroundColor: const Color(0xffEDF1EF),
        ),
      ),
      const SizedBox(width: 10),
      SizedBox(width: 34, child: Text('$value', textAlign: TextAlign.end)),
    ],
  );
  Widget _chart(
    String title,
    List<Map<String, dynamic>> rows,
    String labelKey, {
    bool geographic = false,
  }) {
    int max = 0;
    for (final row in rows) {
      final a = ParticipationReport.count(
        row,
        geographic ? 'unique_attendees' : 'registrations',
      );
      final b = geographic ? 0 : ParticipationReport.count(row, 'check_ins');
      if (a > max) max = a;
      if (b > max) max = b;
    }
    return _panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: _forest,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            geographic
                ? 'Distinct attendees by current profile; small groups combined.'
                : 'Green: registrations   Blue: recorded attendance',
            style: const TextStyle(fontSize: 12),
          ),
          const SizedBox(height: 14),
          if (rows.isEmpty) const Text('No records in this selection.'),
          ...rows.map(
            (r) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(ParticipationReport.label(r[labelKey])),
                  const SizedBox(height: 6),
                  _bar(
                    ParticipationReport.count(
                      r,
                      geographic ? 'unique_attendees' : 'registrations',
                    ),
                    max,
                    _green,
                  ),
                  if (!geographic) ...[
                    const SizedBox(height: 5),
                    _bar(ParticipationReport.count(r, 'check_ins'), max, _blue),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _analyticsCard({
    required String title,
    required String subtitle,
    required Widget child,
  }) => _panel(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: _forest,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          subtitle,
          style: const TextStyle(fontSize: 12, color: Color(0xff66736c)),
        ),
        const SizedBox(height: 14),
        SizedBox(height: 210, width: double.infinity, child: child),
      ],
    ),
  );

  Widget _trendChart(List<Map<String, dynamic>> rows) {
    final values = rows
        .map((r) => ParticipationReport.count(r, 'registrations'))
        .toList();
    final checks = rows
        .map((r) => ParticipationReport.count(r, 'check_ins'))
        .toList();
    final labels = rows
        .map((r) => ParticipationReport.label(r['month']))
        .toList();
    return Column(
      children: [
        const Row(
          children: [
            SizedBox(width: 9, height: 9, child: ColoredBox(color: _forest)),
            SizedBox(width: 5),
            Text('Registrations', style: TextStyle(fontSize: 10)),
            SizedBox(width: 12),
            SizedBox(width: 9, height: 9, child: ColoredBox(color: _yellow)),
            SizedBox(width: 5),
            Text('Attendance', style: TextStyle(fontSize: 10)),
          ],
        ),
        const SizedBox(height: 6),
        Expanded(
          child: LayoutBuilder(
            builder: (context, bounds) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: labels.isEmpty
                  ? null
                  : (event) {
                      final index = labels.length == 1 || bounds.maxWidth == 0
                          ? 0
                          : (event.localPosition.dx /
                                    bounds.maxWidth *
                                    (labels.length - 1))
                                .round()
                                .clamp(0, labels.length - 1);
                      showChartDetails(
                        context,
                        title: labels[index],
                        subtitle:
                            'Participation totals in the selected month and filters.',
                        rows: [
                          (
                            title: 'Registrations',
                            value: '${values[index]}',
                            subtitle: null,
                          ),
                          (
                            title: 'Attendance',
                            value: '${checks[index]}',
                            subtitle: null,
                          ),
                        ],
                      );
                    },
              child: CustomPaint(
                painter: _TrendPainter(values, checks, labels),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _organizationChart(List<Map<String, dynamic>> rows) {
    final sorted = [...rows]
      ..sort(
        (a, b) => ParticipationReport.count(
          b,
          'registrations',
        ).compareTo(ParticipationReport.count(a, 'registrations')),
      );
    return Column(
      children: [
        const Row(
          children: [
            SizedBox(width: 9, height: 9, child: ColoredBox(color: _green)),
            SizedBox(width: 5),
            Text('Registrations', style: TextStyle(fontSize: 10)),
            SizedBox(width: 12),
            SizedBox(width: 9, height: 9, child: ColoredBox(color: _yellow)),
            SizedBox(width: 5),
            Text('Attendance', style: TextStyle(fontSize: 10)),
          ],
        ),
        const SizedBox(height: 10),
        for (final row in sorted.take(5)) ...[
          chartDrilldown(
            onTap: () => showChartDetails(
              context,
              title: ParticipationReport.label(row['organization_name']),
              subtitle:
                  'Organization totals in the current participation filters.',
              rows: [
                (
                  title: 'Registrations',
                  value: '${ParticipationReport.count(row, 'registrations')}',
                  subtitle: null,
                ),
                (
                  title: 'Attendance',
                  value: '${ParticipationReport.count(row, 'check_ins')}',
                  subtitle: null,
                ),
              ],
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    ParticipationReport.label(row['organization_name']),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 110,
                  child: Column(
                    children: [
                      _thinBar(
                        ParticipationReport.count(row, 'registrations'),
                        sorted.isEmpty
                            ? 1
                            : ParticipationReport.count(
                                sorted.first,
                                'registrations',
                              ),
                        _green,
                      ),
                      const SizedBox(height: 4),
                      _thinBar(
                        ParticipationReport.count(row, 'check_ins'),
                        sorted.isEmpty
                            ? 1
                            : ParticipationReport.count(
                                sorted.first,
                                'registrations',
                              ),
                        _yellow,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 24,
                  child: Text(
                    '${ParticipationReport.count(row, 'registrations')}',
                    textAlign: TextAlign.end,
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (sorted.isEmpty)
          const Text('No organization records in this selection.'),
      ],
    );
  }

  Widget _thinBar(int value, int max, Color color) => ClipRRect(
    borderRadius: BorderRadius.circular(4),
    child: LinearProgressIndicator(
      value: max == 0 ? 0 : value / max,
      minHeight: 8,
      color: color,
      backgroundColor: const Color(0xffe7eefe),
    ),
  );

  Widget _categoryChart(List<Map<String, dynamic>> rows) {
    final values = rows
        .map((row) => ParticipationReport.count(row, 'registrations'))
        .toList();
    final total = values.fold<int>(0, (sum, value) => sum + value);
    void open(int index) => showChartBreakdown(
      context,
      ParticipationReport.label(rows[index]['category']),
      values[index],
      total: total,
      unit: 'registrations',
    );
    return Row(
      children: [
        SizedBox(
          width: 150,
          child: AspectRatio(
            aspectRatio: 1,
            child: chartRingDrilldown(
              counts: values,
              onSelect: open,
              child: CustomPaint(
                painter: _DonutPainter(values),
                child: Center(
                  child: Text(
                    '$total\nRecords',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < rows.length && i < 5; i++)
                chartDrilldown(
                  onTap: () => open(i),
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        Container(
                          width: 9,
                          height: 9,
                          decoration: BoxDecoration(
                            color: _chartColors[i % _chartColors.length],
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            ParticipationReport.label(rows[i]['category']),
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                        Text(
                          total == 0
                              ? '0%'
                              : '${(values[i] * 100 / total).round()}%',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (rows.isEmpty) const Text('No category records.'),
            ],
          ),
        ),
      ],
    );
  }

  static const _chartColors = [
    _forest,
    Color(0xfffdbc19),
    Color(0xff8fcfb1),
    Color(0xff394554),
    Color(0xffb9c7d9),
  ];

  Future<void> _showEventDetails(Map<String, dynamic> event) async {
    final registrations = ParticipationReport.count(event, 'registrations');
    final checkIns = ParticipationReport.count(event, 'check_ins');
    final unique = ParticipationReport.count(event, 'unique_attendees');
    final turnout = registrations == 0 ? 0 : checkIns / registrations;
    final completed = _eventStatus(event) == 'Completed';
    final pendingOrNoShows = completed
        ? (registrations - checkIns).clamp(0, registrations).toInt()
        : registrations;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 6,
              children: [
                Chip(
                  label: Text(
                    ParticipationReport.label(event['category']),
                    style: const TextStyle(fontSize: 10),
                  ),
                  visualDensity: VisualDensity.compact,
                ),
                Chip(
                  label: Text(
                    _eventStatus(event),
                    style: const TextStyle(fontSize: 10),
                  ),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            Text(ParticipationReport.label(event['title'])),
          ],
        ),
        content: SizedBox(
          width: 620,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '${ParticipationReport.label(event['organization_name'])} • ${ParticipationReport.label(event['category'])}',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Start date (PHT): ${ParticipationReport.manilaDateTime(event['starts_at'])}',
                ),
                if ('${event['location'] ?? ''}'.trim().isNotEmpty)
                  Text('Location: ${event['location']}'),
                const SizedBox(height: 18),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    _detailMetric('Registrations', registrations),
                    _detailMetric('Attendance', checkIns),
                    _detailMetric(
                      completed ? 'No-shows' : 'Pending',
                      pendingOrNoShows,
                    ),
                    _detailMetric('Unique attendees', unique),
                  ],
                ),
                const SizedBox(height: 18),
                Text('Verified turnout ${(turnout * 100).toStringAsFixed(1)}%'),
                const SizedBox(height: 8),
                LinearProgressIndicator(value: turnout.clamp(0, 1).toDouble()),
                const SizedBox(height: 12),
                const Text(
                  'Read-only participation record. Resident-level identity details are not exposed in this operations view.',
                ),
              ],
            ),
          ),
        ),
        actions: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: _exporting
                        ? null
                        : () {
                            Navigator.pop(context);
                            _export(true, event: event);
                          },
                    icon: const Icon(Icons.picture_as_pdf_outlined),
                    label: const Text('Export Event PDF'),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: _exporting
                        ? null
                        : () {
                            Navigator.pop(context);
                            _export(false, event: event);
                          },
                    icon: const Icon(Icons.download_outlined),
                    label: const Text('Export CSV'),
                  ),
                ],
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Close'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _detailMetric(String label, int value) => SizedBox(
    width: 132,
    child: Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(fontSize: 11)),
            const SizedBox(height: 4),
            Text(
              '$value',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    ),
  );

  String _eventStatus(Map<String, dynamic> event) {
    final starts = DateTime.tryParse('${event['starts_at']}');
    final ends = DateTime.tryParse('${event['ends_at']}');
    final now = DateTime.now().toUtc();
    if (ends != null && ends.isBefore(now)) return 'Completed';
    if (starts != null && starts.isBefore(now)) return 'In progress';
    return 'Upcoming';
  }

  List<List<String>> _eventRows(ParticipationReport r) => r.events
      .map(
        (e) => [
          ParticipationReport.label(e['title']),
          ParticipationReport.label(e['organization_name']),
          ParticipationReport.label(e['category']),
          ParticipationReport.manila(e['starts_at']),
          '${e['registrations']}',
          '${e['check_ins']}',
          '${e['unique_attendees']}',
        ],
      )
      .toList();
  List<String> _eventRow(Map<String, dynamic> e) => [
    ParticipationReport.label(e['title']),
    ParticipationReport.label(e['organization_name']),
    ParticipationReport.label(e['category']),
    ParticipationReport.manila(e['starts_at']),
    '${e['registrations']}',
    '${e['check_ins']}',
    '${e['unique_attendees']}',
  ];
  static const _headers = [
    'Event',
    'Host',
    'Category',
    'Start date (PH)',
    'Registrations',
    'Attendance',
    'Unique attendees',
  ];
  static const _displayHeaders = [
    'Event',
    'Host organization',
    'Category',
    'Registrations',
    'Attendance',
    'Turnout',
  ];
  String _csvCell(String s) {
    final safe = RegExp(r'^\s*[=+\-@\t\r]').hasMatch(s) ? "'$s" : s;
    return '"${safe.replaceAll('"', '""')}"';
  }

  Future<void> _export(bool pdf, {Map<String, dynamic>? event}) async {
    final r = _report;
    if (r == null || _loading || _exporting) return;
    setState(() => _exporting = true);
    try {
      final rows = event == null ? _eventRows(r) : [_eventRow(event)];
      final scope = _scope;
      final generated =
          '${r.generatedAt.toUtc().add(const Duration(hours: 8)).toIso8601String().replaceFirst('T', ' ').replaceFirst('Z', '')} PH';
      Uint8List bytes;
      if (pdf) {
        final results = event == null ? r.events : [event];
        bytes = await KaisaPdfReport.build(
          category: 'LGU Operations Administration',
          title: event == null
              ? 'Participation Monitoring'
              : 'Event Participation',
          preparedBy: KaisaPdfReport.preparedBy(
            Supabase.instance.client.auth.currentUser,
            'Operations Administrator',
          ),
          scope: event == null
              ? '${_range == null ? 'All dates' : KaisaPdfReport.period(_range!.start, _range!.end)} | ${_host ?? 'All hosts'} | ${_category ?? 'All categories'}'
              : ParticipationReport.label(event['title']),
          headings: _headers,
          rows: [
            for (final row in results)
              _eventRow(row)..[3] = KaisaPdfReport.date(row['starts_at']),
          ],
          summary: event == null
              ? {
                  for (final metric in ParticipationReport.metricLabels.entries)
                    metric.value: '${r.metrics[metric.key]}',
                }
              : const {},
          dataTitle: 'Event participation breakdown',
          notes: const [
            'Activity dates use Philippine time. Counts represent recorded activity.',
          ],
        );
      } else {
        final lines = <List<String>>[
          ['KAISA Participation Monitoring'],
          ['Filters', scope],
          ['Generated', generated],
          ['Metric', 'Count'],
          ...ParticipationReport.metricLabels.entries.map(
            (e) => [e.value, '${r.metrics[e.key]}'],
          ),
          [],
          _headers,
          ...rows,
        ];
        bytes = Uint8List.fromList(
          utf8.encode(
            '\uFEFF${lines.map((row) => row.map(_csvCell).join(',')).join('\r\n')}',
          ),
        );
      }
      if (!mounted) return;
      await FileSaver.instance.saveFile(
        name: event == null
            ? 'KAISA_Participation_${ParticipationReport.date(DateTime.now())}'
            : 'KAISA_Event_Participation_${ParticipationReport.date(DateTime.now())}',
        bytes: bytes,
        fileExtension: pdf ? 'pdf' : 'csv',
        mimeType: pdf ? MimeType.pdf : MimeType.csv,
      );
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Export completed.')));
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Unable to export report.')),
        );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _report;
    return Material(
      color: _paper,
      child: LayoutBuilder(
        builder: (context, bounds) {
          final wide = bounds.maxWidth >= 850;
          final columns = bounds.maxWidth >= 1200
              ? 6
              : bounds.maxWidth >= 850
              ? 3
              : bounds.maxWidth >= 560
              ? 2
              : 2;
          final width = (bounds.maxWidth - 48 - (columns - 1) * 10) / columns;
          return ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Participation Monitoring',
                          style: TextStyle(
                            color: _forest,
                            fontSize: 28,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        SizedBox(height: 5),
                        Text(
                          'Track resident engagement and community involvement across Cavite City.',
                        ),
                      ],
                    ),
                  ),
                  if (wide) ...[
                    OutlinedButton.icon(
                      onPressed: _loading || _exporting ? null : _load,
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('Refresh'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      onPressed: _loading || _exporting
                          ? null
                          : () => _export(true),
                      icon: const Icon(Icons.picture_as_pdf_outlined),
                      label: const Text('Export summary PDF'),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 14),
              _panel(
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _loading || _exporting ? null : _pickDates,
                      icon: const Icon(Icons.date_range),
                      label: Text(
                        _range == null
                            ? 'All dates'
                            : '${ParticipationReport.date(_range!.start)} - ${ParticipationReport.date(_range!.end)}',
                      ),
                    ),
                    _filter(
                      'Organization',
                      _host,
                      r?.hosts ?? (_host == null ? [] : [_host!]),
                      (v) {
                        setState(() => _host = v);
                        _load();
                      },
                    ),
                    _filter(
                      'Category',
                      _category,
                      r?.categoryOptions ??
                          (_category == null ? [] : [_category!]),
                      (v) {
                        setState(() => _category = v);
                        _load();
                      },
                    ),
                    TextButton(
                      onPressed: _loading || _exporting
                          ? null
                          : () {
                              setState(() {
                                _range = null;
                                _host = null;
                                _category = null;
                              });
                              _load();
                            },
                      child: const Text('Clear filters'),
                    ),
                  ],
                ),
              ),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(40),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_failed || r == null)
                _panel(
                  Column(
                    children: [
                      const Text(
                        'Participation data could not be loaded. Check your Operations session and connection.',
                      ),
                      TextButton(onPressed: _load, child: const Text('Retry')),
                    ],
                  ),
                )
              else ...[
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    'Last refreshed ${ParticipationReport.manilaDateTime(r.generatedAt)}',
                  ),
                ),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children:
                      const <MapEntry<String, IconData>>[
                            MapEntry(
                              'registrations',
                              Icons.assignment_outlined,
                            ),
                            MapEntry(
                              'unique_registrants',
                              Icons.person_add_alt_outlined,
                            ),
                            MapEntry('check_ins', Icons.how_to_reg_outlined),
                            MapEntry('unique_attendees', Icons.groups_outlined),
                            MapEntry(
                              'repeat_attendees',
                              Icons.sync_alt_rounded,
                            ),
                            MapEntry(
                              'events_with_check_ins',
                              Icons.event_available_outlined,
                            ),
                          ]
                          .map(
                            (entry) => SizedBox(
                              width: width,
                              child: _metric(
                                ParticipationReport.metricLabels[entry.key]!,
                                ParticipationReport.count(r.metrics, entry.key),
                                entry.value,
                              ),
                            ),
                          )
                          .toList(),
                ),
                const SizedBox(height: 18),
                if (wide)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 5,
                        child: _analyticsCard(
                          title: 'Monthly Engagement Trend',
                          subtitle:
                              'Registrations and verified attendance by activity month',
                          child: _trendChart(r.monthly),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        flex: 4,
                        child: _analyticsCard(
                          title: 'Organization Engagement',
                          subtitle: 'Top active organizations',
                          child: _organizationChart(r.organizations),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        flex: 3,
                        child: _analyticsCard(
                          title: 'Category Breakdown',
                          subtitle: 'Participation distribution',
                          child: _categoryChart(r.categories),
                        ),
                      ),
                    ],
                  )
                else ...[
                  _analyticsCard(
                    title: 'Monthly Engagement Trend',
                    subtitle:
                        'Registrations and verified attendance by activity month',
                    child: _trendChart(r.monthly),
                  ),
                  _analyticsCard(
                    title: 'Organization Engagement',
                    subtitle: 'Top active organizations',
                    child: _organizationChart(r.organizations),
                  ),
                  _analyticsCard(
                    title: 'Category Breakdown',
                    subtitle: 'Participation distribution',
                    child: _categoryChart(r.categories),
                  ),
                ],
                _panel(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          const Text(
                            'Event participation breakdown',
                            style: TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.bold,
                              color: _forest,
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: _exporting ? null : () => _export(true),
                            icon: const Icon(Icons.picture_as_pdf),
                            label: const Text('PDF'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _exporting ? null : () => _export(false),
                            icon: const Icon(Icons.download),
                            label: const Text('CSV'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '${r.events.length} matching events | Exports include all filtered event rows',
                      ),
                      if (r.events.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(16),
                          child: Text('No matching event activity.'),
                        )
                      else
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: SizedBox(
                            width: (bounds.maxWidth - 48).clamp(
                              760.0,
                              double.infinity,
                            ),
                            child: DataTable(
                              showCheckboxColumn: false,
                              horizontalMargin: 8,
                              columnSpacing: 22,
                              dataTextStyle: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Color(0xff151c27),
                              ),
                              headingTextStyle: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: Color(0xff404942),
                              ),
                              columns: _displayHeaders
                                  .map((h) => DataColumn(label: Text(h)))
                                  .toList(),
                              rows: r.events
                                  .skip(_page * _pageSize)
                                  .take(_pageSize)
                                  .map(
                                    (event) => DataRow(
                                      onSelectChanged: (_) =>
                                          _showEventDetails(event),
                                      cells:
                                          [
                                                event['title'],
                                                event['organization_name'],
                                                event['category'],
                                                event['registrations'],
                                                event['check_ins'],
                                                '${ParticipationReport.count(event, 'registrations') == 0 ? '0.0' : (ParticipationReport.count(event, 'check_ins') * 100 / ParticipationReport.count(event, 'registrations')).toStringAsFixed(1)}%',
                                              ]
                                              .map(
                                                (v) => DataCell(
                                                  Text(
                                                    v is num
                                                        ? '$v'
                                                        : ParticipationReport.label(
                                                            v,
                                                          ),
                                                  ),
                                                ),
                                              )
                                              .toList(),
                                    ),
                                  )
                                  .toList(),
                            ),
                          ),
                        ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          IconButton(
                            onPressed: _page > 0
                                ? () => setState(() => _page--)
                                : null,
                            icon: const Icon(Icons.chevron_left),
                          ),
                          Text(
                            'Page ${_page + 1} of ${r.events.isEmpty ? 1 : (r.events.length / _pageSize).ceil()}',
                          ),
                          IconButton(
                            onPressed: (_page + 1) * _pageSize < r.events.length
                                ? () => setState(() => _page++)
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
          );
        },
      ),
    );
  }
}

class _TrendPainter extends CustomPainter {
  const _TrendPainter(this.registrations, this.checkIns, this.labels);
  final List<int> registrations;
  final List<int> checkIns;
  final List<String> labels;
  @override
  void paint(Canvas canvas, Size size) {
    final axis = Paint()
      ..color = const Color(0xffd3daea)
      ..strokeWidth = 1;
    for (var i = 0; i < 4; i++) {
      final y = 10 + i * (size.height - 28) / 3;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), axis);
    }
    canvas.drawLine(
      Offset(0, size.height - 12),
      Offset(size.width, size.height - 12),
      axis,
    );
    if (registrations.isEmpty) return;
    final max = [
      ...registrations,
      ...checkIns,
    ].fold<int>(1, (m, v) => v > m ? v : m);
    void line(List<int> values, Color color) {
      final paint = Paint()
        ..color = color
        ..strokeWidth = 3
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;
      final path = Path();
      for (var i = 0; i < values.length; i++) {
        final x = values.length == 1
            ? size.width / 2
            : i * size.width / (values.length - 1);
        final y = size.height - 18 - (values[i] / max) * (size.height - 34);
        if (i == 0)
          path.moveTo(x, y);
        else
          path.lineTo(x, y);
        canvas.drawCircle(Offset(x, y), 3.5, Paint()..color = color);
      }
      canvas.drawPath(path, paint);
    }

    line(registrations, _ParticipationMonitoringPageState._chartColors[0]);
    line(checkIns, _ParticipationMonitoringPageState._chartColors[1]);
    final painter = TextPainter(textDirection: TextDirection.ltr);
    for (var i = 0; i < labels.length; i++) {
      final x = labels.length == 1 ? 0.0 : i * size.width / (labels.length - 1);
      painter.text = TextSpan(
        text: labels[i],
        style: const TextStyle(fontSize: 9, color: Color(0xff66736c)),
      );
      painter.layout(maxWidth: 80);
      painter.paint(
        canvas,
        Offset(
          (x - painter.width / 2).clamp(0, size.width - painter.width),
          size.height - 11,
        ),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _TrendPainter oldDelegate) =>
      oldDelegate.registrations != registrations ||
      oldDelegate.checkIns != checkIns ||
      oldDelegate.labels != labels;
}

class _DonutPainter extends CustomPainter {
  const _DonutPainter(this.values);
  final List<int> values;
  @override
  void paint(Canvas canvas, Size size) {
    final total = values.fold<int>(0, (sum, value) => sum + value);
    final rect = Offset.zero & size;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 22
      ..strokeCap = StrokeCap.butt;
    if (total == 0) {
      stroke.color = const Color(0xffdce2f3);
      canvas.drawArc(rect.deflate(14), 0, 6.28, false, stroke);
      return;
    }
    var start = -1.5708;
    for (var i = 0; i < values.length; i++) {
      stroke.color =
          _ParticipationMonitoringPageState._chartColors[i %
              _ParticipationMonitoringPageState._chartColors.length];
      final sweep = values[i] / total * 6.2832;
      canvas.drawArc(rect.deflate(14), start, sweep, false, stroke);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter oldDelegate) =>
      oldDelegate.values != values;
}
