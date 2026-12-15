import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/database_reconciler.dart';
import 'operations_audit_service.dart';

class LguAuditLogsPage extends StatefulWidget {
  const LguAuditLogsPage({super.key, this.load, this.export});
  final Future<OperationsAuditFeed> Function()? load;
  final Future<void> Function(List<OperationsAuditRecord>)? export;

  @override
  State<LguAuditLogsPage> createState() => _LguAuditLogsPageState();
}

class _LguAuditLogsPageState extends State<LguAuditLogsPage> {
  static const _service = OperationsAuditService();
  static const _pageSize = 6;
  final _search = TextEditingController();
  final _horizontal = ScrollController();
  OperationsAuditFeed? _feed;
  DatabaseReconciler? _sync;
  DateTimeRange? _range;
  String? _module, _action;
  bool _loading = false, _failed = false, _exporting = false;
  int _page = 0;

  @override
  void initState() {
    super.initState();
    _refresh();
    if (widget.load == null) {
      // The two history ledgers are private and are not in the publication.
      // Reconcile via their guarded reads on resume and while visible.
      _sync = DatabaseReconciler(
        client: Supabase.instance.client,
        tables: const {},
        refresh: () => _refresh(quiet: true),
        visible: () => mounted && (ModalRoute.isCurrentOf(context) ?? false),
      );
    }
  }

  @override
  void dispose() {
    _sync?.dispose();
    _search.dispose();
    _horizontal.dispose();
    super.dispose();
  }

  Future<void> _refresh({bool quiet = false}) async {
    if (_loading) return;
    setState(() => _loading = true);
    try {
      final feed = await (widget.load ?? _service.load)();
      if (!mounted) return;
      setState(() {
        _feed = feed;
        _failed = false;
        if (!quiet) _page = 0;
        if (!feed.records.any((r) => r.module == _module)) _module = null;
        if (!feed.records.any((r) => r.action == _action)) _action = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _feed = null;
        _failed = true;
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _export(List<OperationsAuditRecord> records) async {
    if (_exporting || records.isEmpty) return;
    setState(() => _exporting = true);
    try {
      await (widget.export ?? _service.export)(records);
      if (mounted) _message('Audit CSV export completed.');
    } catch (_) {
      if (mounted) _message('Could not export the audit records.');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  void _message(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));

  void _filter(VoidCallback change) => setState(() {
    change();
    _page = 0;
  });

  Future<void> _dates() async {
    final year = DateTime.now().toUtc().add(const Duration(hours: 8)).year;
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(year + 1),
      initialDateRange: _range,
    );
    if (mounted && picked != null) _filter(() => _range = picked);
  }

  Future<void> _details(OperationsAuditRecord record) => showDialog<void>(
    context: context,
    builder: (_) => _AuditDetails(record: record),
  );

  @override
  Widget build(BuildContext context) {
    final all = _feed?.records ?? [];
    final matched = all
        .where(
          (row) => row.matches(
            query: _search.text,
            module: _module,
            action: _action,
            range: _range,
          ),
        )
        .toList();
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: Theme.of(context).brightness == Brightness.light
          ? const Color(0xfff6f6fc)
          : scheme.surface,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _AuditAcross(
              heading: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'KAISA / GOVERNANCE / AUDIT LOGS',
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                  const SizedBox(height: 5),
                  Text(
                    'Audit Logs',
                    style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 5),
                  const Text(
                    'Review recorded Operations administrative activity.',
                  ),
                ],
              ),
              actions: [
                OutlinedButton.icon(
                  onPressed: _loading ? null : () => _refresh(),
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('Refresh'),
                ),
                OutlinedButton.icon(
                  onPressed: _exporting || _loading || matched.isEmpty
                      ? null
                      : () => _export(matched),
                  icon: const Icon(Icons.download_outlined, size: 18),
                  label: Text(_exporting ? 'Exporting…' : 'Export CSV'),
                ),
              ],
            ),
            const SizedBox(height: 18),
            _filters(all),
            const SizedBox(height: 16),
            if (_loading) const LinearProgressIndicator(),
            if (_failed)
              _AuditSurface(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: _AuditAcross(
                    heading: const Text(
                      'Could not load audit records. Check your access and connection.',
                    ),
                    actions: [
                      OutlinedButton(
                        onPressed: () => _refresh(),
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              ),
            if (_feed != null) ...[
              _table(matched),
              if (!_feed!.extended)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    'This feed includes announcement and confidential event-review history. Some administrator emails are unavailable.',
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _filters(List<OperationsAuditRecord> all) {
    final modules = all.map((r) => r.module).toSet().toList()..sort();
    final actions = all.map((r) => r.action).toSet().toList()..sort();
    final search = TextField(
      controller: _search,
      onChanged: (_) => setState(() => _page = 0),
      decoration: const InputDecoration(
        prefixIcon: Icon(Icons.search, size: 18),
        hintText: 'Search administrator, action, subject, or reference…',
        border: OutlineInputBorder(),
        isDense: true,
      ),
    );
    final controls = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _AuditSelect(
          label: 'Module',
          value: _module,
          options: modules,
          onChanged: (v) => _filter(() => _module = v),
        ),
        _AuditSelect(
          label: 'Action',
          value: _action,
          options: actions,
          onChanged: (v) => _filter(() => _action = v),
        ),
        OutlinedButton.icon(
          onPressed: _dates,
          icon: const Icon(Icons.date_range_outlined, size: 17),
          label: Text(
            _range == null
                ? 'All Dates'
                : '${_shortDate(_range!.start)} – ${_shortDate(_range!.end)}',
          ),
        ),
        OutlinedButton(
          onPressed: () => _filter(() {
            _search.clear();
            _module = null;
            _action = null;
            _range = null;
          }),
          child: const Text('Clear Filters'),
        ),
      ],
    );
    return _AuditSurface(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: LayoutBuilder(
          builder: (context, box) {
            if (box.maxWidth >= 905) {
              return Row(
                children: [
                  Expanded(child: search),
                  const SizedBox(width: 10),
                  controls,
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [search, const SizedBox(height: 8), controls],
            );
          },
        ),
      ),
    );
  }

  String _shortDate(DateTime date) =>
      MaterialLocalizations.of(context).formatShortDate(date);

  Widget _table(List<OperationsAuditRecord> records) {
    final last = records.isEmpty ? 0 : (records.length - 1) ~/ _pageSize;
    final page = _page.clamp(0, last);
    final start = page * _pageSize;
    final end = math.min(start + _pageSize, records.length);
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    Widget cell(Widget child) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
      child: DefaultTextStyle(style: text.bodySmall!, child: child),
    );
    return _AuditSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, box) => Scrollbar(
              controller: _horizontal,
              thumbVisibility: box.maxWidth < 720,
              child: SingleChildScrollView(
                controller: _horizontal,
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: math.max(720.0, box.maxWidth),
                  child: Table(
                    defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                    columnWidths: const {
                      0: FlexColumnWidth(1.55),
                      1: FlexColumnWidth(1.15),
                      2: FlexColumnWidth(.95),
                      3: FlexColumnWidth(1.7),
                      4: FlexColumnWidth(1.2),
                      5: FixedColumnWidth(111),
                    },
                    border: TableBorder(
                      horizontalInside: BorderSide(
                        color: scheme.outlineVariant,
                      ),
                    ),
                    children: [
                      TableRow(
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerLow,
                        ),
                        children: [
                          for (final label in [
                            'Administrator',
                            'Module',
                            'Action',
                            'Subject',
                            'Date and Time',
                            'Details',
                          ])
                            cell(
                              Text(
                                label,
                                style: text.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                        ],
                      ),
                      for (final row in records.skip(start).take(_pageSize))
                        TableRow(
                          children: [
                            cell(
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    row.administrator ?? 'Name unavailable',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    row.email ?? 'Email unavailable',
                                    style: TextStyle(
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            cell(Text(row.module)),
                            cell(_ActionText(row.action)),
                            cell(
                              Text(
                                row.subject ??
                                    row.reference ??
                                    'Subject unavailable',
                              ),
                            ),
                            cell(Text(row.formattedTime)),
                            cell(
                              OutlinedButton(
                                onPressed: () => _details(row),
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 8,
                                  ),
                                ),
                                child: const Text(
                                  'View Details',
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const Divider(height: 1),
          if (records.isEmpty)
            Padding(
              padding: const EdgeInsets.all(22),
              child: Text(
                _feed!.records.isEmpty
                    ? 'No recorded Operations audit activity.'
                    : 'No audit records match these filters.',
                textAlign: TextAlign.center,
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              child: _AuditAcross(
                heading: Text(
                  'Showing ${start + 1}–$end of ${records.length} records',
                ),
                actions: [
                  OutlinedButton(
                    onPressed: page > 0
                        ? () => setState(() => _page = page - 1)
                        : null,
                    child: const Text('Previous'),
                  ),
                  Text('${page + 1} / ${last + 1}', style: text.labelMedium),
                  OutlinedButton(
                    onPressed: page < last
                        ? () => setState(() => _page = page + 1)
                        : null,
                    child: const Text('Next'),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _AuditSelect extends StatelessWidget {
  const _AuditSelect({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
  });
  final String label;
  final String? value;
  final List<String> options;
  final ValueChanged<String?> onChanged;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: 154,
    child: InputDecorator(
      decoration: const InputDecoration(
        border: OutlineInputBorder(),
        isDense: true,
        contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 0),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: value ?? '',
          isExpanded: true,
          items: [
            DropdownMenuItem(value: '', child: Text('$label: All')),
            for (final option in options)
              DropdownMenuItem(
                value: option,
                child: Text(option, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (selected) => onChanged(selected == '' ? null : selected),
        ),
      ),
    ),
  );
}

class _AuditSurface extends StatelessWidget {
  const _AuditSurface({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Card(
    color: Theme.of(context).colorScheme.surface,
    elevation: 0,
    margin: EdgeInsets.zero,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
      side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
    ),
    child: child,
  );
}

class _AuditAcross extends StatelessWidget {
  const _AuditAcross({required this.heading, required this.actions});
  final Widget heading;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final buttons = Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: actions,
      );
      if (box.maxWidth < 560) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [heading, const SizedBox(height: 8), buttons],
        );
      }
      return Row(
        children: [
          Expanded(child: heading),
          const SizedBox(width: 12),
          buttons,
        ],
      );
    },
  );
}

class _ActionText extends StatelessWidget {
  const _ActionText(this.action);
  final String action;
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final color = switch (action.toLowerCase()) {
      'created' || 'published' || 'report resolved' =>
        dark ? const Color(0xff99dfba) : const Color(0xff226949),
      'updated' || 'review started' =>
        dark ? const Color(0xffffd56f) : const Color(0xff805800),
      'archived' || 'report dismissed' => Theme.of(context).colorScheme.error,
      _ => Theme.of(context).colorScheme.onSurfaceVariant,
    };
    return Text(
      action,
      style: TextStyle(color: color, fontWeight: FontWeight.w700),
    );
  }
}

class _AuditDetails extends StatelessWidget {
  const _AuditDetails({required this.record});
  final OperationsAuditRecord record;
  @override
  Widget build(BuildContext context) {
    Widget field(String label, String? value) => Padding(
      padding: const EdgeInsets.only(bottom: 11),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.labelMedium),
          const SizedBox(height: 4),
          SelectableText(value ?? 'Unavailable'),
        ],
      ),
    );
    return AlertDialog(
      title: Row(
        children: [
          const Expanded(child: Text('Audit Record Details')),
          IconButton(
            tooltip: 'Close details',
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.close),
          ),
        ],
      ),
      content: SizedBox(
        width: 580,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              field('Audit reference', record.id),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: field('Administrator', record.administrator)),
                  const SizedBox(width: 12),
                  Expanded(child: field('Email', record.email)),
                ],
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: field('Module', record.module)),
                  const SizedBox(width: 12),
                  Expanded(child: field('Action', record.action)),
                ],
              ),
              field('Subject', record.subject),
              if (record.reference != null)
                field('Subject reference', record.reference),
              field('Date and time', record.formattedTime),
              if (record.description != null)
                field('Description', record.description),
              if (record.previous.isNotEmpty || record.updated.isNotEmpty)
                const Divider(),
              if (record.previous.isNotEmpty)
                field(
                  'Previous values',
                  record.previous.entries
                      .map((e) => '${e.key}: ${e.value}')
                      .join('\n'),
                ),
              if (record.updated.isNotEmpty)
                field(
                  'Updated values',
                  record.updated.entries
                      .map((e) => '${e.key}: ${e.value}')
                      .join('\n'),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
