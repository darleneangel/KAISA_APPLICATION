import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:file_saver/file_saver.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/services/database_reconciler.dart';
import 'operations_reports_model.dart';
import 'operations_reports_service.dart';
import 'operations_participation_model.dart';
import 'operations_moderation_model.dart';

class LguReportsPage extends StatefulWidget {
  const LguReportsPage({super.key});
  @override
  State<LguReportsPage> createState() => _LguReportsPageState();
}

class _LguReportsPageState extends State<LguReportsPage> {
  final service = OperationsReportsService.instance;
  late final DatabaseReconciler _sync;
  OperationsReport? _report;
  DateTimeRange? _range;
  String? _host, _category;
  bool _loading = true, _saving = false, _failed = false, _picking = false;
  int _request = 0, _tab = 0;
  List<String> _hosts = [], _categories = [];
  @override
  void initState() {
    super.initState();
    _sync = DatabaseReconciler(
      client: Supabase.instance.client,
      tables: const {
        'kaisa_events': null,
        'kaisa_event_registrations': null,
        'kaisa_event_attendance': null,
        'kaisa_organizations': null,
      },
      refresh: () async {
        if (!_loading && !_saving && !_picking) await _load(background: true);
      },
      visible: () => mounted && ModalRoute.isCurrentOf(context) != false,
    );
    _load();
  }

  @override
  void dispose() {
    _sync.dispose();
    super.dispose();
  }

  Future<void> _load({bool background = false}) async {
    if (!mounted) return;
    final token = ++_request;
    setState(() {
      _loading = true;
      _failed = false;
      if (!background) _report = null;
    });
    try {
      final report = await service.fetch(
        from: _range?.start,
        to: _range?.end,
        host: _host,
        category: _category,
      );
      if (!mounted || token != _request) return;
      setState(() {
        _report = report;
        _hosts = report.participation.hosts;
        _categories = report.participation.categoryOptions;
      });
    } catch (_) {
      if (mounted && token == _request)
        setState(() {
          _report = null;
          _failed = true;
        });
    } finally {
      if (mounted && token == _request) setState(() => _loading = false);
    }
  }

  Future<void> _dates() async {
    setState(() => _picking = true);
    try {
      final now = DateTime.now().toUtc().add(const Duration(hours: 8));
      final range = await showDateRangePicker(
        context: context,
        firstDate: DateTime(2000),
        lastDate: DateTime(now.year, now.month, now.day),
        initialDateRange: _range,
      );
      if (!mounted || range == null) return;
      setState(() => _range = range);
      await _load();
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  bool get _locked => _loading || _saving || _picking;
  String _csvCell(String value) {
    final safe = RegExp(r'^\s*[=+\-@\t\r\n]').hasMatch(value)
        ? "'$value"
        : value;
    return '"${safe.replaceAll('"', '""')}"';
  }

  Future<void> _export(bool pdf) async {
    final r = _report;
    if (r == null || _locked) return;
    setState(() => _saving = true);
    try {
      final id = service.requireAccess();
      final rows = r.exportRows();
      Uint8List bytes;
      if (pdf) {
        // Use the project's existing Unicode font asset via Flutter bundle.
        final document = pw.Document();
        final font = await _font();
        document.addPage(
          pw.MultiPage(
            pageFormat: PdfPageFormat.a4,
            maxPages: 200,
            theme: pw.ThemeData.withFont(base: font, bold: font),
            build: (_) => [
              pw.Text(
                'KAISA | Operations reports',
                style: pw.TextStyle(fontSize: 22, color: PdfColors.green900),
              ),
              pw.SizedBox(height: 12),
              for (final row in rows)
                pw.Padding(
                  padding: const pw.EdgeInsets.symmetric(vertical: 4),
                  child: pw.Text(
                    row.join('  |  '),
                    style: const pw.TextStyle(fontSize: 10),
                  ),
                ),
            ],
          ),
        );
        bytes = await document.save();
      } else {
        bytes = Uint8List.fromList(
          utf8.encode(
            '\ufeff${rows.map((r) => r.map(_csvCell).join(',')).join('\r\n')}',
          ),
        );
      }
      if (!mounted || service.requireAccess() != id) return;
      await FileSaver.instance.saveFile(
        name: 'KAISA-operations-report',
        bytes: bytes,
        fileExtension: pdf ? 'pdf' : 'csv',
        mimeType: pdf ? MimeType.pdf : MimeType.csv,
      );
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Report export failed. Please retry.')),
        );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<pw.Font> _font() async => pw.Font.ttf(
    await DefaultAssetBundle.of(
      context,
    ).load('assets/fonts/Inter-Variable.ttf'),
  );
  Widget _panel(String title, Widget child) => Card(
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 16),
          child,
        ],
      ),
    ),
  );
  Widget _metrics(Map<String, int> values) => Wrap(
    spacing: 12,
    runSpacing: 12,
    children: [
      for (final e in values.entries)
        SizedBox(
          width: 190,
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${e.value}',
                    style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                  Text(e.key),
                ],
              ),
            ),
          ),
        ),
    ],
  );
  Widget _bars(Map<String, int> values) {
    final max = values.values.fold<int>(1, (a, b) => a > b ? a : b);
    return Column(
      children: [
        if (values.isEmpty) const Text('No records in scope.'),
        for (final e in values.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${e.key} (${e.value})'),
                const SizedBox(height: 5),
                LinearProgressIndicator(value: e.value / max),
              ],
            ),
          ),
      ],
    );
  }

  Widget _activity(String key, List<Map<String, dynamic>> rows) {
    final peak = rows.fold<int>(1, (m, r) {
      final a = ParticipationReport.count(r, 'registrations');
      final b = ParticipationReport.count(r, 'check_ins');
      return [m, a, b].reduce((x, y) => x > y ? x : y);
    });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (rows.isEmpty) const Text('No activity records in scope.'),
        for (final r in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  ParticipationReport.label(r[key]),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                Text('Registrations: ${r['registrations']}'),
                LinearProgressIndicator(
                  value: ParticipationReport.count(r, 'registrations') / peak,
                ),
                Text('Check-ins: ${r['check_ins']}'),
                LinearProgressIndicator(
                  value: ParticipationReport.count(r, 'check_ins') / peak,
                  color: Colors.amber.shade800,
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _filter(
    String label,
    List<String> options,
    String? selected,
    ValueChanged<String?> change,
  ) => SizedBox(
    width: 245,
    child: DropdownButtonFormField<String>(
      key: ValueKey('$label-$selected'),
      initialValue: selected ?? '',
      isExpanded: true,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
      items: [
        const DropdownMenuItem(value: '', child: Text('All')),
        for (final s in {
          ...options,
          if (selected != null) selected,
        }.where((s) => s.isNotEmpty))
          DropdownMenuItem(
            value: s,
            child: Text(s, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: _locked
          ? null
          : (v) {
              setState(() => change(v == '' ? null : v));
              _load();
            },
    ),
  );
  @override
  Widget build(BuildContext context) {
    final r = _report;
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(
            'KAISA / COMMUNITY OPERATIONS',
            style: TextStyle(
              color: Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.bold,
            ),
          ),
          Text(
            'Reports & Analytics',
            style: Theme.of(context).textTheme.headlineLarge,
          ),
          const Text(
            'Consolidated community activity and operational governance.',
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _filter('Event host', _hosts, _host, (v) => _host = v),
              _filter(
                'Event category',
                _categories,
                _category,
                (v) => _category = v,
              ),
              OutlinedButton.icon(
                onPressed: _locked ? null : _dates,
                icon: const Icon(Icons.date_range),
                label: Text(
                  _range == null
                      ? 'All activity dates'
                      : '${ParticipationReport.date(_range!.start)} to ${ParticipationReport.date(_range!.end)}',
                ),
              ),
              TextButton(
                onPressed: _locked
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
                onPressed: _locked ? null : () => _load(),
                icon: const Icon(Icons.refresh),
                label: const Text('Refresh'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Text(OperationsReport.scopeNote),
          if (_loading) const LinearProgressIndicator(),
          if (_failed)
            _panel(
              'Report unavailable',
              Column(
                children: [
                  const Text(
                    'Unable to retrieve authorized live data. No partial or sample report is displayed.',
                  ),
                  TextButton(
                    onPressed: () => _load(),
                    child: const Text('Retry'),
                  ),
                ],
              ),
            ),
          if (r != null) ...[
            Text(
              'Last retrieved: ${moderationDate(r.loadedAt.toIso8601String())}',
            ),
            Text(r.scope),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (i, label) in [
                  'Overview',
                  'Performance',
                  'Governance',
                  'Export',
                ].indexed)
                  ChoiceChip(
                    label: Text(label),
                    selected: _tab == i,
                    onSelected: (_) => setState(() => _tab = i),
                  ),
              ],
            ),
            if (_tab == 0) ...[
              _panel('Current citywide directory', _metrics(r.snapshot)),
              _panel('Filtered participation', _metrics(r.engagement)),
              _panel(
                'Monthly activity',
                _activity('month', r.participation.monthly),
              ),
              _panel(
                'Event publication status (citywide)',
                _bars(r.eventStatuses),
              ),
              _panel('Event categories (citywide)', _bars(r.eventCategories)),
            ],
            if (_tab == 1) ...[
              _panel(
                'Activity by event host (name)',
                _activity('organization_name', r.participation.organizations),
              ),
              _panel(
                'Activity by event category',
                _activity('category', r.participation.categories),
              ),
              TextButton(
                onPressed: () =>
                    context.go('/lgu-admin/operations/participation'),
                child: const Text('Open detailed Participation Monitoring'),
              ),
            ],
            if (_tab == 2) ...[
              _panel('Current citywide governance', _metrics(r.governance)),
              Wrap(
                spacing: 12,
                children: [
                  TextButton(
                    onPressed: () =>
                        context.go('/lgu-admin/operations/moderation'),
                    child: const Text('Open moderation queue'),
                  ),
                  TextButton(
                    onPressed: () =>
                        context.go('/lgu-admin/operations/announcements'),
                    child: const Text('Open announcements'),
                  ),
                ],
              ),
            ],
            if (_tab == 3)
              _panel(
                'Consolidated report export',
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(r.scope),
                    const Text(
                      'Exports include aggregate metrics and activity breakdowns only. No private report explanations or announcement content.',
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 12,
                      children: [
                        FilledButton.icon(
                          onPressed: _locked ? null : () => _export(true),
                          icon: const Icon(Icons.picture_as_pdf),
                          label: const Text('Export PDF'),
                        ),
                        OutlinedButton.icon(
                          onPressed: _locked ? null : () => _export(false),
                          icon: const Icon(Icons.download),
                          label: const Text('Export CSV'),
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
}
