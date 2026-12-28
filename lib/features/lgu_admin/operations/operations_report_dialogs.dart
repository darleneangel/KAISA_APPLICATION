import 'package:flutter/material.dart';

import '../../../core/widgets/action_reason.dart';
import 'operations_moderation_model.dart';
import 'operations_moderation_service.dart';
import 'operations_report_data.dart';
import 'operations_report_widgets.dart';

class ReportPreviewResult {
  const ReportPreviewResult(this.data, this.title, {required this.generated});
  final OperationsReportData data;
  final String title;
  final bool generated;
}

class GenerateReportDialog extends StatefulWidget {
  const GenerateReportDialog({
    super.key,
    required this.filters,
    required this.hosts,
    required this.categories,
    required this.load,
    required this.export,
  });
  final OperationsReportFilters filters;
  final List<String> hosts, categories;
  final Future<OperationsReportData> Function(OperationsReportFilters) load;
  final Future<void> Function(OperationsReportData, String, bool) export;

  @override
  State<GenerateReportDialog> createState() => _GenerateReportDialogState();
}

class _GenerateReportDialogState extends State<GenerateReportDialog> {
  final _form = GlobalKey<FormState>();
  late final _title = TextEditingController(text: widget.filters.type.label);
  late var _filters = widget.filters;
  bool _pdf = true, _working = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  void _change(OperationsReportFilters filters) {
    if (_working) return;
    if (_title.text == _filters.type.label) _title.text = filters.type.label;
    setState(() => _filters = filters);
  }

  Future<void> _run({required bool generate}) async {
    if (_working || _form.currentState?.validate() != true) return;
    final title = _title.text.trim();
    final filters = _filters;
    final asPdf = _pdf;
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      final data = await widget.load(filters);
      if (!mounted) return;
      if (generate) await widget.export(data, title, asPdf);
      if (mounted) {
        Navigator.of(
          context,
        ).pop(ReportPreviewResult(data, title, generated: generate));
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = generate
              ? 'Could not generate the report. Check your connection and access.'
              : 'Could not load the report preview.',
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_working,
    child: _ReportsDialog(
      width: 672,
      title: _DialogTitle('Generate Operational Report', busy: _working),
      content: SizedBox(
        width: 620,
        child: SingleChildScrollView(
          child: Form(
            key: _form,
            child: AbsorbPointer(
              absorbing: _working,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Configure report parameters and export format.'),
                  const Divider(height: 24),
                  ReportFieldLabel(
                    'Report Type',
                    ReportTypeSelect(
                      type: _filters.type,
                      width: double.infinity,
                      onChanged: (type) => _change(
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
                  ),
                  reportGap,
                  ReportFieldLabel(
                    'Report Title',
                    TextFormField(
                      controller: _title,
                      maxLength: 160,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      validator: (value) =>
                          value == null || value.trim().isEmpty
                          ? 'Enter a report title.'
                          : null,
                    ),
                  ),
                  ReportFilterForm(
                    filters: _filters,
                    hosts: widget.hosts,
                    categories: widget.categories,
                    showType: false,
                    onChanged: _change,
                  ),
                  reportGap,
                  const ReportSectionTitle('Export Format'),
                  const SizedBox(height: 8),
                  ReportGrid(
                    columns: 2,
                    minWidth: 210,
                    children: [
                      _format(
                        true,
                        Icons.picture_as_pdf_outlined,
                        'PDF Document (.pdf)',
                        'Branded report with summary and data tables.',
                      ),
                      _format(
                        false,
                        Icons.table_view_outlined,
                        'CSV Spreadsheet (.csv)',
                        'Complete filtered data for spreadsheet analysis.',
                      ),
                    ],
                  ),
                  reportGap,
                  ReportPanel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const ReportSectionTitle('Reporting Scope Summary'),
                        Text('${_filters.type.label}\n${_filters.scope}'),
                      ],
                    ),
                  ),
                  if (_working) const LinearProgressIndicator(),
                  if (_error case final error?)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        error,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
      actions: [
        SizedBox(
          width: 620,
          child: ReportAcross(
            breakpoint: 460,
            heading: Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: _working ? null : () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
            ),
            actions: [
              OutlinedButton(
                onPressed: _working ? null : () => _run(generate: false),
                child: const Text('Preview Report'),
              ),
              FilledButton(
                onPressed: _working ? null : () => _run(generate: true),
                child: const Text('Generate Report'),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _format(bool value, IconData icon, String title, String description) {
    final selected = _pdf == value;
    return Semantics(
      selected: selected,
      child: OutlinedButton(
        onPressed: () => setState(() => _pdf = value),
        style: OutlinedButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          side: BorderSide(
            color: selected ? reportGreen : reportBorder,
            width: selected ? 2 : 1,
          ),
          backgroundColor: selected ? reportGreen.withValues(alpha: .07) : null,
          padding: const EdgeInsets.all(12),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 19),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    description,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DialogTitle extends StatelessWidget {
  const _DialogTitle(this.title, {required this.busy, this.changed = false});
  final String title;
  final bool busy, changed;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: Text(title)),
      IconButton(
        tooltip: 'Close',
        onPressed: busy
            ? null
            : () => Navigator.pop(context, changed ? true : null),
        icon: const Icon(Icons.close),
      ),
    ],
  );
}

class _ReportsDialog extends StatelessWidget {
  const _ReportsDialog({
    required this.width,
    required this.title,
    required this.content,
    required this.actions,
  });
  final double width;
  final Widget title, content;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: reportBorder),
      ),
      child: SizedBox(
        width: width,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
              child: DefaultTextStyle(
                style: theme.textTheme.titleLarge!,
                child: title,
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: Padding(padding: const EdgeInsets.all(20), child: content),
            ),
            const Divider(height: 1),
            ColoredBox(
              color: theme.colorScheme.surfaceContainerLow,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 12,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: actions,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class PrivateReportDialog extends StatefulWidget {
  const PrivateReportDialog({
    super.key,
    required this.id,
    required this.service,
  });
  final String id;
  final OperationsModerationService service;
  @override
  State<PrivateReportDialog> createState() => _PrivateReportDialogState();
}

class _PrivateReportDialogState extends State<PrivateReportDialog> {
  OperationsModerationService get _service => widget.service;
  String? _code;
  final _remarks = TextEditingController();
  late Future<(ModerationReport, List<ModerationAction>)> _details = _read();
  bool _saving = false, _changed = false;
  String? _error;

  Future<(ModerationReport, List<ModerationAction>)> _read() async {
    final (records, history) = await (
      _service.fetchReports(),
      _service.fetchHistory(),
    ).wait;
    return (
      records.singleWhere((r) => r.id == widget.id),
      history.where((r) => r.reportId == widget.id).toList(),
    );
  }

  @override
  void dispose() {
    _remarks.dispose();
    super.dispose();
  }

  Future<void> _review(ModerationReport report, String next) async {
    if (_saving) return;
    if (_code == null ||
        (_code != 'R10' &&
            !(switch (next) {
              'resolved' => const ['R09'],
              'dismissed' => const ['R06'],
              _ => const ['R05', 'R06'],
            }).contains(_code))) {
      setState(() => _error = 'Select a reason.');
      return;
    }
    final remarks = _remarks.text.trim();
    if (_code == 'R10' && remarks.length < 5) {
      setState(
        () => _error =
            'Enter resolution or review remarks of at least 5 characters.',
      );
      return;
    }
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Confirm ${reportStatuses[next]!.toLowerCase()}'),
        content: const Text(
          'This records a confidential administrative decision.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    if (!mounted || confirm != true || _saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await _service.review(report, next, decisionReason(_code!, remarks));
      if (!mounted) return;
      setState(() {
        _changed = true;
        _remarks.clear();
        _details = _read();
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _error =
              'The decision could not be confirmed. The current case status has been re-requested.';
          _details = _read();
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving && !_changed,
    child: FutureBuilder<(ModerationReport, List<ModerationAction>)>(
      future: _details,
      builder: (context, snapshot) {
        final data = snapshot.connectionState == ConnectionState.done
            ? snapshot.data
            : null;
        final report = data?.$1;
        return _ReportsDialog(
          width: 760,
          title: _DialogTitle(
            'Confidential Event Report',
            busy: _saving,
            changed: _changed,
          ),
          content: SizedBox(
            width: 690,
            child: SingleChildScrollView(
              child: snapshot.connectionState != ConnectionState.done
                  ? const LinearProgressIndicator()
                  : data == null
                  ? ReportLoadError(
                      message:
                          'This report is unavailable or access has changed.',
                      retry: () => setState(() {
                        _details = _read();
                      }),
                    )
                  : _body(data.$1, data.$2),
            ),
          ),
          actions: [
            SizedBox(
              width: 690,
              child: ReportAcross(
                breakpoint: 460,
                heading: Wrap(
                  spacing: 8,
                  children: [
                    if (report?.status == 'pending')
                      OutlinedButton(
                        onPressed:
                            _saving ||
                                _code == null ||
                                _code == 'R10' &&
                                    _remarks.text.trim().length < 5
                            ? null
                            : () => _review(report!, 'investigating'),
                        child: const Text('Start Review'),
                      ),
                    if (report?.status == 'investigating') ...[
                      OutlinedButton(
                        onPressed:
                            _saving ||
                                _code == null ||
                                _code == 'R10' &&
                                    _remarks.text.trim().length < 5
                            ? null
                            : () => _review(report!, 'resolved'),
                        child: const Text('Mark Resolved'),
                      ),
                      TextButton(
                        onPressed:
                            _saving ||
                                _code == null ||
                                _code == 'R10' &&
                                    _remarks.text.trim().length < 5
                            ? null
                            : () => _review(report!, 'dismissed'),
                        child: const Text('Dismiss Report'),
                      ),
                    ],
                  ],
                ),
                actions: [
                  FilledButton(
                    onPressed: _saving
                        ? null
                        : () => Navigator.pop(context, _changed),
                    child: const Text('Close'),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    ),
  );

  Widget _body(ModerationReport r, List<ModerationAction> history) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Wrap(
        spacing: 10,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SelectableText(r.id),
          ReportStatusPill(reportStatuses[r.status]!),
        ],
      ),
      const Text(
        'Authorized Operations Administrator view · Reporter identity protected',
      ),
      reportGap,
      ReportPanel(
        child: ReportGrid(
          columns: 2,
          minWidth: 225,
          children: [
            ReportFieldLabel('Related event', Text(r.title)),
            ReportFieldLabel('Host organization', Text(r.host)),
            ReportFieldLabel(
              'Event date',
              Text(OperationsReportData.timestamp(r.data['starts_at'])),
            ),
            ReportFieldLabel('Report category', Text(r.category)),
            ReportFieldLabel(
              'Date submitted',
              Text(OperationsReportData.timestamp(r.data['reported_at'])),
            ),
          ],
        ),
      ),
      reportGap,
      const ReportSectionTitle('Submitted Report Description'),
      const SizedBox(height: 7),
      ReportPanel(child: SelectableText(r.explanation)),
      reportGap,
      const ReportSectionTitle('Supporting Evidence'),
      const Text('No attachments are available for this report.'),
      reportGap,
      const ReportSectionTitle('Administrative Review History'),
      if (history.isEmpty) const Text('No reviews are recorded.'),
      for (final action in history)
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.history, size: 17),
          title: Text('${action.previous} → ${action.next} · ${action.actor}'),
          subtitle: Text(
            '${OperationsReportData.timestamp(action.data['created_at'])}\n${action.reason}',
          ),
        ),
      reportGap,
      if (r.data['latest_reason'] case final String reason)
        ReportFieldLabel('Recorded remarks', SelectableText(reason)),
      if (!r.closed)
        ReportFieldLabel(
          'Review or Resolution Remarks',
          Column(
            children: [
              ActionReason(
                codes: r.status == 'investigating'
                    ? const ['R06', 'R09']
                    : const ['R05', 'R06'],
                value: _code,
                onChanged: (v) => setState(() => _code = v),
              ),
              if (_code == 'R10')
                TextField(
                  controller: _remarks,
                  onChanged: (_) => setState(() {}),
                  enabled: !_saving,
                  minLines: 2,
                  maxLines: 4,
                  maxLength: 2000,
                  decoration: const InputDecoration(
                    labelText: 'Explanation required',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
            ],
          ),
        ),
      if (_saving) const LinearProgressIndicator(),
      if (_error case final error?)
        Text(
          error,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
    ],
  );
}
