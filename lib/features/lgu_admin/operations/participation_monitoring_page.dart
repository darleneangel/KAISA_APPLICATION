import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:file_saver/file_saver.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'operations_participation_model.dart';
import 'operations_participation_service.dart';

const _green = Color(0xff237A50);
const _forest = Color(0xff00492C);
const _blue = Color(0xff477DB0);
const _paper = Color(0xffF6F8F5);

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
  static const _pageSize = 10;
  String get _scope =>
      '${_range == null ? 'All dates' : '${ParticipationReport.date(_range!.start)} to ${ParticipationReport.date(_range!.end)}'} | ${_host ?? 'All hosts'} | ${_category ?? 'All categories'}';
  @override
  void initState() {
    super.initState();
    _load();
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

  Widget _panel(Widget child) => Card(
    color: Colors.white,
    elevation: 0,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: const BorderSide(color: Color(0xffE2EBE4)),
    ),
    child: Padding(padding: const EdgeInsets.all(18), child: child),
  );
  Widget _metric(String label, int value) => _panel(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.insights_rounded, color: _green),
        const SizedBox(height: 10),
        Text(
          '$value',
          style: const TextStyle(
            fontSize: 29,
            fontWeight: FontWeight.bold,
            color: _forest,
          ),
        ),
        Text(label),
      ],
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
        const DropdownMenuItem<String>(value: null, child: Text('All')),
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
                : 'Green: registrations   Blue: recorded check-ins',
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

  List<List<String>> _eventRows(ParticipationReport r) => r.events
      .map(
        (e) => [
          ParticipationReport.label(e['title']),
          ParticipationReport.label(e['organization_name']),
          ParticipationReport.label(e['category']),
          ParticipationReport.manila(e['starts_at']),
          '${e['registrations']}',
          '${e['check_ins']}',
          '${e['check_outs']}',
          '${e['unique_attendees']}',
        ],
      )
      .toList();
  static const _headers = [
    'Event',
    'Host',
    'Category',
    'Start date (PH)',
    'Registrations',
    'Check-ins',
    'Check-outs',
    'Unique attendees',
  ];
  String _csvCell(String s) {
    final safe = RegExp(r'^\s*[=+\-@\t\r]').hasMatch(s) ? "'$s" : s;
    return '"${safe.replaceAll('"', '""')}"';
  }

  Future<void> _export(bool pdf) async {
    final r = _report;
    if (r == null || _loading || _exporting) return;
    setState(() => _exporting = true);
    try {
      final rows = _eventRows(r);
      final scope = _scope;
      final generated =
          '${r.generatedAt.toUtc().add(const Duration(hours: 8)).toIso8601String().replaceFirst('T', ' ').replaceFirst('Z', '')} PH';
      Uint8List bytes;
      if (pdf) {
        String safe(String s) => s.replaceAll(RegExp(r'[^\x20-\x7E]'), '?');
        final doc = pw.Document();
        doc.addPage(
          pw.MultiPage(
            pageFormat: PdfPageFormat.a4.landscape,
            build: (_) => [
              pw.Text(
                'KAISA | Participation Monitoring',
                style: pw.TextStyle(
                  fontSize: 20,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              pw.Text(safe(scope)),
              pw.Text(generated),
              pw.SizedBox(height: 12),
              ...ParticipationReport.metricLabels.entries.map(
                (e) => pw.Text('${e.value}: ${r.metrics[e.key]}'),
              ),
              pw.SizedBox(height: 12),
              pw.Text('Event participation breakdown'),
              pw.TableHelper.fromTextArray(
                headers: _headers,
                data: rows.map((row) => row.map(safe).toList()).toList(),
                cellStyle: const pw.TextStyle(fontSize: 8),
                headerStyle: pw.TextStyle(
                  fontSize: 8,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              pw.SizedBox(height: 10),
              pw.Text(
                'Activity dates in Philippine time. Counts are records, not conversion rates.',
              ),
            ],
          ),
        );
        bytes = await doc.save();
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
        name: 'KAISA_Participation_${ParticipationReport.date(DateTime.now())}',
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
          final columns = bounds.maxWidth >= 1150
              ? 4
              : bounds.maxWidth >= 650
              ? 3
              : 2;
          final width = (bounds.maxWidth - 48 - (columns - 1) * 10) / columns;
          return ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: _forest,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'KAISA / COMMUNITY OPERATIONS',
                      style: TextStyle(
                        color: Color(0xffFBBA16),
                        fontSize: 12,
                        letterSpacing: 1,
                      ),
                    ),
                    SizedBox(height: 8),
                    Text(
                      'Participation Monitoring',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 27,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    SizedBox(height: 6),
                    Text(
                      'Track resident engagement and community involvement.',
                      style: TextStyle(color: Colors.white70),
                    ),
                    SizedBox(height: 10),
                    Text(
                      'Live database | Read-only aggregate analytics',
                      style: TextStyle(color: Colors.white70),
                    ),
                  ],
                ),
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
                    OutlinedButton.icon(
                      onPressed: _loading || _exporting ? null : _load,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Refresh'),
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
                    'Last successful refresh: ${r.generatedAt.toUtc().add(const Duration(hours: 8)).toIso8601String().replaceFirst('T', ' ').replaceFirst('Z', '')} PH',
                  ),
                ),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: ParticipationReport.metricLabels.entries
                      .map(
                        (e) => SizedBox(
                          width: width,
                          child: _metric(
                            e.value,
                            ParticipationReport.count(r.metrics, e.key),
                          ),
                        ),
                      )
                      .toList(),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Date filters apply to registration and check-in timestamps independently. Check-outs are counted within the selected check-in records. Repeat attendees checked in to at least two distinct events. Host names are recorded labels, not verified organization IDs.',
                ),
                const SizedBox(height: 12),
                _chart(
                  'Monthly engagement (activity months)',
                  r.monthly,
                  'month',
                ),
                if (wide)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _chart(
                          'Organization engagement',
                          r.organizations,
                          'organization_name',
                        ),
                      ),
                      Expanded(
                        child: _chart(
                          'Category breakdown',
                          r.categories,
                          'category',
                        ),
                      ),
                    ],
                  )
                else ...[
                  _chart(
                    'Organization engagement',
                    r.organizations,
                    'organization_name',
                  ),
                  _chart('Category breakdown', r.categories, 'category'),
                ],
                _chart(
                  'Barangay engagement',
                  r.barangays,
                  'barangay',
                  geographic: true,
                ),
                const Text(
                  'Combined small groups reduce disclosure risk but do not guarantee anonymity. Current profile barangays may differ from residence at the time of attendance.',
                  style: TextStyle(fontSize: 12),
                ),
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
                          child: DataTable(
                            columns: _headers
                                .map((h) => DataColumn(label: Text(h)))
                                .toList(),
                            rows: _eventRows(r)
                                .skip(_page * _pageSize)
                                .take(_pageSize)
                                .map(
                                  (row) => DataRow(
                                    cells: row
                                        .map((v) => DataCell(Text(v)))
                                        .toList(),
                                  ),
                                )
                                .toList(),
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
