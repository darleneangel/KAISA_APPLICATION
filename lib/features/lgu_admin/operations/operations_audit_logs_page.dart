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
  OperationsAuditFeed? _feed;
  DatabaseReconciler? _sync;
  DateTimeRange? _range;
  String? _module, _action, _administrator;
  bool _newestFirst = true;
  bool _loading = false, _failed = false, _exporting = false;
  int _page = 0;
  DateTime? _lastChecked;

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
        _lastChecked = DateTime.now().toUtc();
        _failed = false;
        if (!quiet) _page = 0;
        if (!feed.records.any((r) => r.module == _module)) _module = null;
        if (!feed.records.any((r) => r.action == _action)) _action = null;
        if (!feed.records.any((r) => _actorFilter(r) == _administrator)) _administrator = null;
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

  // Keep the Operations service and its authorized data contract unchanged.
  // Use the same presentation hierarchy as Community Affairs.
  @override
  Widget build(BuildContext context) {
    final all = _feed?.records ?? <OperationsAuditRecord>[];
    final matched = all.where((row) =>
        (_administrator == null || _actorFilter(row) == _administrator) &&
        row.matches(
          query: _search.text,
          module: _module,
          action: _action,
          range: _range,
        )).toList();
    matched.sort((a, b) {
      final order = a.createdAt.compareTo(b.createdAt);
      return _newestFirst ? -order : order;
    });
    final colors = _AuditColors(context);

    return Material(
      color: colors.paper,
      child: LayoutBuilder(
        builder: (context, box) => ListView(
          padding: EdgeInsets.all(box.maxWidth < 650 ? 16 : 26),
          children: [
            Text(
              'KAISA  /  OPERATIONS  /  GOVERNANCE',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.1,
                color: colors.forest,
              ),
            ),
            const SizedBox(height: 10),
            _AuditAcross(
              heading: Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: colors.mint,
                      borderRadius: BorderRadius.circular(15),
                    ),
                    child: Icon(Icons.history_rounded,
                        color: colors.forest, size: 25),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Audit Logs', style: TextStyle(
                          fontFamily: 'Outfit',
                          fontSize: 30,
                          fontWeight: FontWeight.bold,
                          color: colors.forest,
                        )),
                        Text(
                          'Operational activity and administrative history',
                          style: TextStyle(color: colors.muted, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              actions: [
                OutlinedButton.icon(
                  onPressed: _loading ? null : () => _refresh(),
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Refresh'),
                ),
              ],
            ),
            if (_lastChecked != null) ...[
              const SizedBox(height: 6),
              Text(
                'Last checked ${_checkedTime(_lastChecked!)} PHT',
                style: TextStyle(color: colors.muted, fontSize: 11),
              ),
            ],
            const SizedBox(height: 18),
            _summary(matched),
            const SizedBox(height: 18),
            Container(
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: colors.line),
                boxShadow: colors.dark ? null : const [
                  BoxShadow(color: Color(0x0900492C),
                    blurRadius: 22, offset: Offset(0, 8)),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  Container(
                    height: 5,
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(colors: [
                        Color(0xFF00492C),
                        Color(0xFF2D8A5E),
                        Color(0xFFFDBC19),
                      ]),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.all(box.maxWidth < 650 ? 14 : 22),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _AuditAcross(
                          heading: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Administrative activity', style: TextStyle(
                                fontFamily: 'Outfit',
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                                color: colors.ink,
                              )),
                              const SizedBox(height: 3),
                              Text('Persistent, read-only operational records',
                                style: TextStyle(fontSize: 12, color: colors.muted)),
                            ],
                          ),
                          actions: [
                            OutlinedButton.icon(
                              onPressed: _exporting || _loading ||
                                  _failed || matched.isEmpty
                                  ? null : () => _export(matched),
                              icon: const Icon(Icons.download_outlined, size: 18),
                              label: Text(_exporting ? 'Exporting…' : 'Export CSV'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        _filters(all),
                        const SizedBox(height: 18),
                        if (_loading) const LinearProgressIndicator(),
                        if (_failed)
                          Container(
                            padding: const EdgeInsets.all(13),
                            decoration: BoxDecoration(
                              color: Theme.of(context).colorScheme.errorContainer,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: _AuditAcross(
                              heading: Text(
                                'Could not load audit records. Check your access and connection.',
                                style: TextStyle(color: Theme.of(context)
                                    .colorScheme.onErrorContainer),
                              ),
                              actions: [
                                TextButton(onPressed: _loading ? null : () => _refresh(),
                                  child: const Text('Retry')),
                              ],
                            ),
                          ),
                        if (_feed != null) ...[
                          _table(matched),
                          if (!_feed!.extended)
                            Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: Text(
                                'This feed includes announcement and confidential event-review history. Some administrator emails are unavailable.',
                                style: TextStyle(color: colors.muted, fontSize: 12),
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Icon(Icons.lock_outline_rounded, color: colors.muted, size: 15),
                const SizedBox(width: 6),
                Expanded(child: Text(
                  'The audit trail records supported administrative actions and is read-only.',
                  style: TextStyle(color: colors.muted, fontSize: 11),
                )),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _checkedTime(DateTime date) {
    final local = date.toUtc().add(const Duration(hours: 8));
    final calendar = MaterialLocalizations.of(context);
    return '${calendar.formatShortDate(local)} '
        '${calendar.formatTimeOfDay(TimeOfDay.fromDateTime(local), alwaysUse24HourFormat: false)}';
  }

  Widget _summary(List<OperationsAuditRecord> records) {
    final available = _feed != null && !_failed;
    String count(int value) => available ? '$value' : '—';
    final cards = [
      _SummaryCard(
        label: 'Matching records',
        value: count(records.length),
        icon: Icons.receipt_long_rounded,
      ),
      _SummaryCard(
        label: 'Event management actions',
        value: count(records.where((r) =>
            r.module.trim().toLowerCase() == 'event management').length),
        icon: Icons.event_available_rounded,
      ),
      _SummaryCard(
        label: 'Announcement actions',
        value: count(records.where((r) =>
            r.module.trim().toLowerCase() == 'official announcements').length),
        icon: Icons.campaign_outlined,
      ),
    ];
    return LayoutBuilder(builder: (context, box) {
      final columns = box.maxWidth >= 780 ? 3 : box.maxWidth >= 480 ? 2 : 1;
      final width = (box.maxWidth - 12 * (columns - 1)) / columns;
      return Wrap(spacing: 12, runSpacing: 12, children: [
        for (final card in cards) SizedBox(width: width, child: card),
      ]);
    });
  }

  Widget _filters(List<OperationsAuditRecord> all) {
    final colors = _AuditColors(context);
    final modules = all.map((r) => r.module).toSet().toList()..sort();
    final actions = all.map((r) => r.action).toSet().toList()..sort();
    final administrators = all.map(_actorFilter).whereType<String>().toSet().toList()..sort();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _search,
          onChanged: (_) => setState(() => _page = 0),
          decoration: colors.input(
            hint: 'Search administrator, action, subject or reference',
          ).copyWith(
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: _search.text.isEmpty ? null : IconButton(
              tooltip: 'Clear search',
              onPressed: () => _filter(_search.clear),
              icon: const Icon(Icons.close_rounded),
            ),
          ),
        ),
        const SizedBox(height: 18),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _AuditSelect(label: 'Module', allLabel: 'All modules',
              value: _module, options: modules,
              onChanged: (v) => _filter(() => _module = v)),
            _AuditSelect(label: 'Action', allLabel: 'All actions',
              value: _action, options: actions,
              onChanged: (v) => _filter(() => _action = v)),
            _AuditSelect(label: 'Administrator', allLabel: 'All administrators',
              value: _administrator, options: administrators,
              onChanged: (v) => _filter(() => _administrator = v)),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: _dates,
                child: InputDecorator(
                  decoration: colors.input(label: 'Period'),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.date_range_outlined, size: 17),
                      const SizedBox(width: 8),
                      Flexible(child: Text(_range == null ? 'All time' :
                          '${_shortDate(_range!.start)} – ${_shortDate(_range!.end)}')),
                      const SizedBox(width: 6),
                      const Icon(Icons.arrow_drop_down),
                    ],
                  ),
                ),
              ),
            ),
            _AuditSelect(label: 'Sort by date',
              value: _newestFirst ? 'Newest first' : 'Oldest first',
              options: const ['Newest first', 'Oldest first'],
              onChanged: (v) => _filter(() => _newestFirst = v != 'Oldest first')),
            TextButton(
              onPressed: () => _filter(() {
                _search.clear();
                _module = null;
                _action = null;
                _administrator = null;
                _range = null;
                _newestFirst = true;
              }),
              child: const Text('Clear Filters'),
            ),
          ],
        ),
      ],
    );
  }

  String _shortDate(DateTime date) =>
      MaterialLocalizations.of(context).formatShortDate(date);

  Widget _table(List<OperationsAuditRecord> records) {
    final last = records.isEmpty ? 0 : (records.length - 1) ~/ _pageSize;
    final page = _page.clamp(0, last).toInt();
    final start = page * _pageSize;
    final end = math.min(start + _pageSize, records.length);
    final colors = _AuditColors(context);
    final visible = records.skip(start).take(_pageSize);
    if (records.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          _feed!.records.isEmpty ? 'No recorded Operations audit activity.'
              : 'No audit records match these filters.',
          textAlign: TextAlign.center,
        ),
      );
    }
    Widget cell(Widget child) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      child: DefaultTextStyle(
        style: TextStyle(color: colors.ink, fontSize: 12),
        child: child,
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Showing ${start + 1}–$end of ${records.length} records',
          style: TextStyle(color: colors.muted, fontSize: 12,
            fontWeight: FontWeight.w600)),
        const SizedBox(height: 9),
        LayoutBuilder(builder: (context, box) {
          if (box.maxWidth < 850) {
            return Column(children: [
              for (final row in visible)
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  elevation: 0,
                  color: colors.field,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: colors.line),
                  ),
                  child: ListTile(
                    leading: Container(
                      width: 40, height: 40,
                      decoration: BoxDecoration(color: colors.mint,
                        borderRadius: BorderRadius.circular(12)),
                      child: Icon(Icons.history_rounded, color: colors.forest),
                    ),
                    title: Text(_actor(row) ?? 'Administrator unavailable',
                      style: TextStyle(color: colors.ink, fontWeight: FontWeight.w700)),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 4),
                        _ActionBadge(row.action),
                        const SizedBox(height: 4),
                        Text('${row.module}\n${row.subject ?? row.reference ?? 'Subject unavailable'}\n${row.formattedTime}'),
                      ],
                    ),
                    trailing: Icon(Icons.chevron_right_rounded, color: colors.muted),
                    onTap: () => _details(row),
                  ),
                ),
            ]);
          }
          return Table(
            defaultVerticalAlignment: TableCellVerticalAlignment.middle,
            columnWidths: const {
              0: FlexColumnWidth(1.45),
              1: FlexColumnWidth(1.05),
              2: FlexColumnWidth(1.15),
              3: FlexColumnWidth(1.65),
              4: FlexColumnWidth(1.25),
              5: FixedColumnWidth(135),
            },
            border: TableBorder(horizontalInside: BorderSide(color: colors.line)),
            children: [
              TableRow(
                decoration: BoxDecoration(color: colors.mint),
                children: [
                  for (final title in ['ADMINISTRATOR', 'MODULE', 'ACTION',
                      'SUBJECT', 'DATE & TIME', 'DETAILS'])
                    cell(Text(title, style: TextStyle(color: colors.forest,
                      fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: .5))),
                ],
              ),
              for (final row in visible)
                TableRow(children: [
                  cell(Tooltip(
                    message: [
                      if (row.administrator?.trim().isNotEmpty == true) row.administrator!,
                      if (row.email?.trim().isNotEmpty == true) row.email!,
                    ].join('\n'),
                    child: Text(_actor(row) ?? 'Administrator unavailable',
                      maxLines: 2, overflow: TextOverflow.ellipsis),
                  )),
                  cell(Text(row.module)),
                  cell(Align(alignment: Alignment.centerLeft, child: _ActionBadge(row.action))),
                  cell(Tooltip(
                    message: row.subject ?? row.reference ?? 'Subject unavailable',
                    child: Text(row.subject ?? row.reference ?? 'Subject unavailable',
                      maxLines: 2, overflow: TextOverflow.ellipsis),
                  )),
                  cell(Text(row.formattedTime)),
                  cell(TextButton.icon(
                    onPressed: () => _details(row),
                    icon: const Icon(Icons.visibility_outlined, size: 17),
                    label: const Text('View Details'),
                    style: TextButton.styleFrom(
                      foregroundColor: colors.forest,
                      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 8),
                      textStyle: const TextStyle(fontSize: 12),
                    ),
                  )),
                ]),
            ],
          );
        }),
        const SizedBox(height: 12),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: page > 0 ? () => setState(() => _page = page - 1) : null,
              icon: const Icon(Icons.chevron_left_rounded),
              label: const Text('Previous'),
            ),
            Text('${page + 1} / ${last + 1}',
              style: TextStyle(color: colors.muted, fontSize: 12)),
            OutlinedButton.icon(
              onPressed: page < last ? () => setState(() => _page = page + 1) : null,
              icon: const Icon(Icons.chevron_right_rounded),
              iconAlignment: IconAlignment.end,
              label: const Text('Next'),
            ),
          ],
        ),
      ],
    );
  }
}

String _displayValue(String? value) =>
    value == null || value.trim().isEmpty ? 'Unavailable' : value;

String? _actor(OperationsAuditRecord row) {
  final name = row.administrator?.trim();
  if (name != null && name.isNotEmpty &&
      name.toLowerCase() != 'name unavailable') return name;
  final email = row.email?.trim();
  return email == null || email.isEmpty ? null : email;
}

String? _actorFilter(OperationsAuditRecord row) {
  final name = _actor(row);
  final email = row.email?.trim();
  if (name != null && email != null && email.isNotEmpty && name != email) {
    return '$name ($email)';
  }
  return name;
}

class _AuditColors {
  _AuditColors(BuildContext context)
      : dark = Theme.of(context).brightness == Brightness.dark,
        scheme = Theme.of(context).colorScheme;
  final bool dark;
  final ColorScheme scheme;
  Color get forest => dark ? const Color(0xFF99DFBA) : const Color(0xFF00492C);
  Color get paper => dark ? scheme.surface : const Color(0xFFF6F8F5);
  Color get mint => dark ? const Color(0xFF204B37) : const Color(0xFFEAF5EE);
  Color get ink => dark ? scheme.onSurface : const Color(0xFF173D2B);
  Color get muted => dark ? scheme.onSurfaceVariant : const Color(0xFF687B70);
  Color get line => dark ? scheme.outlineVariant : const Color(0xFFE2EBE4);
  Color get surface => dark ? scheme.surfaceContainerLow : Colors.white;
  Color get field => dark ? scheme.surfaceContainer : const Color(0xFFFAFCFA);

  InputDecoration input({String? label, String? hint}) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: line),
    );
    return InputDecoration(
      labelText: label,
      hintText: hint,
      filled: true,
      fillColor: field,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
      border: border,
      enabledBorder: border,
    );
  }
}

class _AuditSelect extends StatelessWidget {
  const _AuditSelect({
    required this.label, required this.value, required this.options,
    required this.onChanged, this.allLabel,
  });
  final String label;
  final String? value, allLabel;
  final List<String> options;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 220),
    child: DropdownButtonFormField<String>(
      key: ValueKey((label, value)),
      initialValue: value ?? '',
      isExpanded: true,
      decoration: _AuditColors(context).input(label: label),
      items: [
        if (allLabel != null)
          DropdownMenuItem(value: '', child: Text(allLabel!)),
        for (final option in options)
          DropdownMenuItem(value: option,
            child: Text(option, overflow: TextOverflow.ellipsis)),
      ],
      onChanged: (selected) => onChanged(selected == '' ? null : selected),
    ),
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
        spacing: 8, runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: actions,
      );
      if (box.maxWidth < 560) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [heading, const SizedBox(height: 8), buttons],
        );
      }
      return Row(children: [
        Expanded(child: heading), const SizedBox(width: 12), buttons,
      ]);
    },
  );
}

class _ActionBadge extends StatelessWidget {
  const _ActionBadge(this.action);
  final String action;
  @override
  Widget build(BuildContext context) {
    final colors = _AuditColors(context);
    final normalized = action.toLowerCase();
    final negative = ['archiv', 'dismiss', 'reject', 'revoke', 'unpublish',
      'disapprov', 'remov', 'delet'].any(normalized.contains);
    final positive = ['publish', 'creat', 'resolv', 'approv', 'restor']
        .any(normalized.contains);
    final foreground = negative
        ? (colors.dark ? colors.scheme.onErrorContainer : const Color(0xFF9B342A))
        : positive ? colors.forest
        : (colors.dark ? const Color(0xFFFFD56F) : const Color(0xFF795813));
    final background = negative
        ? (colors.dark ? colors.scheme.errorContainer : const Color(0xFFFFF1F0))
        : positive ? colors.mint
        : (colors.dark ? const Color(0xFF51431C) : const Color(0xFFFFF6DC));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(20)),
      child: Text(action, style: TextStyle(fontSize: 11,
        color: foreground, fontWeight: FontWeight.w700)),
    );
  }
}

class _AuditDetails extends StatelessWidget {
  const _AuditDetails({required this.record});
  final OperationsAuditRecord record;
  @override
  Widget build(BuildContext context) {
    final colors = _AuditColors(context);
    final items = <(String, String)>[
      ('Administrator', _actor(record) ?? 'Unavailable'),
      if (record.email != null && record.email != _actor(record))
        ('Email', record.email!),
      ('Action performed', record.action),
      ('Subject', record.subject ?? 'Unavailable'),
      ('Date & time (Asia/Manila)', record.formattedTime),
      if (record.description != null) ('Action description', record.description!),
      if (record.previous.isNotEmpty) ('Previous state',
        record.previous.entries.map((e) => '${e.key}: ${e.value}').join('\n')),
      if (record.updated.isNotEmpty) ('Resulting state',
        record.updated.entries.map((e) => '${e.key}: ${e.value}').join('\n')),
      ('Module', record.module),
      if (record.reference != null) ('Reference ID', record.reference!),
      ('Audit record ID', _displayValue(record.id)),
    ];
    return AlertDialog(
      backgroundColor: colors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: [
          Expanded(
            child: Text(record.action, style: TextStyle(
              fontFamily: 'Outfit',
              color: colors.ink, fontWeight: FontWeight.w700,
            )),
          ),
          const SizedBox(width: 8),
          Flexible(child: _ActionBadge(record.action)),
        ],
      ),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (label, value) in items)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label, style: TextStyle(fontSize: 12,
                        color: colors.forest, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      SelectableText(value, style: TextStyle(fontSize: 13, color: colors.ink)),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context),
          child: const Text('Close')),
      ],
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.label, required this.value, required this.icon});
  final String label, value;
  final IconData icon;
  @override
  Widget build(BuildContext context) {
    final colors = _AuditColors(context);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.line),
        boxShadow: colors.dark ? null : const [
          BoxShadow(color: Color(0x0800492C), blurRadius: 18, offset: Offset(0, 6)),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 44, height: 44,
            decoration: BoxDecoration(color: colors.mint,
              borderRadius: BorderRadius.circular(13)),
            child: Icon(icon, color: colors.forest),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(value, style: TextStyle(fontFamily: 'Outfit', fontSize: 26,
                  fontWeight: FontWeight.bold, color: colors.forest)),
                Text(label, style: TextStyle(color: colors.muted, fontSize: 12)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
