import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../resident/widgets/kaisa_resident_design.dart';
import 'org_audit_repository.dart';

class KaisaOrgAuditPage extends StatefulWidget {
  const KaisaOrgAuditPage({
    super.key,
    this.repository = const OrgAuditRepository(),
  });

  final OrgAuditRepository repository;

  @override
  State<KaisaOrgAuditPage> createState() => _KaisaOrgAuditPageState();
}

class _KaisaOrgAuditPageState extends State<KaisaOrgAuditPage> {
  static const _pageSize = 8;
  final _search = TextEditingController();
  String? _organizationId, _actor, _action, _browser, _error;
  DateTimeRange? _range;
  OrgAuditBatch? _batch;
  int _offset = 0, _request = 0;
  bool _loading = false, _exporting = false;
  OrgAuditConnection _connection = OrgAuditConnection.connecting;
  VoidCallback? _unsubscribe;
  Timer? _debounce, _poll, _eventRefresh;

  OrgAuditFilters get _filters => (
    query: _search.text.trim(),
    actor: _actor,
    action: _action,
    browser: _browser,
    range: _range,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final id = GoRouterState.of(context).uri.queryParameters['organizationId'];
    if (_organizationId == id) return;
    _stopWatching();
    _request++;
    _organizationId = id;
    _batch = null;
    _offset = 0;
    _error = null;
    _actor = _action = _browser = null;
    _range = null;
    _search.clear();
    _connection = OrgAuditConnection.connecting;
    _exporting = false;
    _loading = id?.isNotEmpty == true;
    if (_loading) {
      Future.microtask(() {
        if (mounted && _organizationId == id) _load();
      });
    }
  }

  @override
  void dispose() {
    _stopWatching();
    _search.dispose();
    super.dispose();
  }

  void _stopWatching() {
    _debounce?.cancel();
    _poll?.cancel();
    _eventRefresh?.cancel();
    _unsubscribe?.call();
    _unsubscribe = null;
    _poll = null;
  }

  void _watch(String id, bool realtime) {
    _poll ??= Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted && _connection != OrgAuditConnection.live && !_loading) {
        _load(background: true);
      }
    });
    if (!realtime) {
      _connection = OrgAuditConnection.refreshing;
      return;
    }
    if (_unsubscribe != null) return;
    _unsubscribe = widget.repository.watch(
      id,
      onRecord: () => _queueRefresh(id),
      onConnection: (connection) {
        if (!mounted || _organizationId != id) return;
        setState(() => _connection = connection);
        if (connection == OrgAuditConnection.live) _queueRefresh(id);
      },
    );
  }

  void _queueRefresh(String id) {
    if (!mounted || _organizationId != id) return;
    _eventRefresh?.cancel();
    _eventRefresh = Timer(const Duration(milliseconds: 250), () {
      if (mounted && _organizationId == id) _load(background: true);
    });
  }

  Future<void> _load({bool background = false}) async {
    final id = _organizationId;
    if (id == null || id.isEmpty) return;
    final token = ++_request;
    final filters = _filters;
    final requestedOffset = _offset;
    if (!background) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final result = await widget.repository.read(
        id,
        filters,
        offset: requestedOffset,
        limit: _pageSize,
      );
      if (!mounted || token != _request) return;
      if (requestedOffset > 0 && result.records.isEmpty) {
        _offset = result.total == 0
            ? 0
            : ((result.total - 1) ~/ _pageSize) * _pageSize;
        await _load(background: background);
        return;
      }
      setState(() {
        _batch = result;
        _loading = false;
        _error = null;
      });
      _watch(id, result.realtime);
    } catch (error) {
      if (!mounted || token != _request) return;
      final denied =
          error is PostgrestException &&
          (error.code == '42501' || error.message == 'KAISA_ADMIN_REQUIRED');
      if (denied) _stopWatching();
      setState(() {
        _batch = null;
        _loading = false;
        _error = denied
            ? 'Organization administrator access is required.'
            : 'Unable to load audit records. Please try again.';
      });
    }
  }

  void _filter(VoidCallback change) {
    _debounce?.cancel();
    setState(() {
      change();
      _offset = 0;
    });
    _load();
  }

  void _searchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () => _filter(() {}));
  }

  Future<void> _dateRange() async {
    final now = DateTime.now().toUtc().add(const Duration(hours: 8));
    final date = DateTime(now.year, now.month, now.day);
    final chosen = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: date,
      initialDateRange: _range,
      builder: (context, child) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 590, maxHeight: 700),
          child: child!,
        ),
      ),
    );
    if (mounted && chosen != null) _filter(() => _range = chosen);
  }

  void _notice(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _export() async {
    final id = _organizationId;
    if (id == null || _batch == null || _exporting || _loading) return;
    final filters = _filters;
    setState(() => _exporting = true);
    try {
      const limit = 200;
      final records = <OrgAuditRecord>[];
      int? throughId;
      var total = 0;
      var native = false;
      do {
        final batch = await widget.repository.read(
          id,
          filters,
          offset: records.length,
          limit: limit,
          throughId: throughId,
          facets: false,
        );
        if (!mounted || _organizationId != id) return;
        throughId ??= batch.throughId;
        native = batch.realtime;
        total = batch.total;
        records.addAll(batch.records);
        if (batch.records.isEmpty) break;
      } while (records.length < total);
      if (records.isEmpty) {
        _notice('There are no matching records to export.');
        return;
      }
      await widget.repository.saveCsv(records);
      var recorded = true;
      if (native && mounted && _organizationId == id) {
        try {
          await widget.repository.recordExport(id);
        } catch (_) {
          recorded = false;
        }
      }
      if (_organizationId == id) {
        _notice(
          recorded
              ? 'Audit logs exported. Check your downloads.'
              : 'CSV exported. The download could not be recorded in the audit log.',
        );
      }
    } catch (_) {
      if (_organizationId == id) {
        _notice('Unable to export the audit log. Please try again.');
      }
    } finally {
      if (mounted && _organizationId == id) setState(() => _exporting = false);
    }
  }

  String _dateLabel(BuildContext context, OrgAuditRecord row) {
    final date = auditPhilippineTime(row.date);
    if (date == null) return 'Not recorded';
    final format = MaterialLocalizations.of(context);
    return '${format.formatMediumDate(date)} · ${format.formatTimeOfDay(TimeOfDay.fromDateTime(date))}';
  }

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
              final narrow = bounds.maxWidth < 660;
              return ListView(
                padding: EdgeInsets.fromLTRB(
                  narrow ? 14 : 28,
                  24,
                  narrow ? 14 : 28,
                  32,
                ),
                children: [
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1280),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 12,
                            runSpacing: 8,
                            children: [
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Audit Logs',
                                    style: narrow
                                        ? theme.textTheme.headlineMedium
                                        : theme.textTheme.headlineLarge,
                                  ),
                                  const SizedBox(height: 4),
                                  const Text(
                                    'Track recorded administrative actions for this organization.',
                                  ),
                                ],
                              ),
                              if (_batch != null) _connectionBadge(context),
                            ],
                          ),
                          const SizedBox(height: 18),
                          if (_organizationId?.isNotEmpty != true)
                            const _AuditPanel(
                              child: Text(
                                'Choose an organization to view its audit log.',
                              ),
                            )
                          else ...[
                            _toolbar(context),
                            const SizedBox(height: 14),
                            if (_batch?.realtime == false) ...[
                              const _AuditPanel(
                                child: Text(
                                  'Showing staff activity from the existing service. This list refreshes automatically.',
                                ),
                              ),
                              const SizedBox(height: 12),
                            ],
                            if (_error != null)
                              _AuditPanel(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(_error!),
                                    const SizedBox(height: 8),
                                    OutlinedButton(
                                      onPressed: _load,
                                      child: const Text('Retry'),
                                    ),
                                  ],
                                ),
                              )
                            else
                              _recordPanel(context),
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

  Widget _connectionBadge(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final live = _connection == OrgAuditConnection.live;
    final label = switch (_connection) {
      OrgAuditConnection.live => 'Live updates',
      OrgAuditConnection.connecting => 'Connecting',
      OrgAuditConnection.refreshing => 'Auto-refresh',
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          live ? Icons.circle : Icons.sync_rounded,
          size: live ? 10 : 17,
          color: colors.primary,
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: TextStyle(color: colors.primary, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }

  Widget _toolbar(BuildContext context) {
    final batch = _batch;
    final filtered =
        _actor != null ||
        _action != null ||
        _browser != null ||
        _range != null ||
        _search.text.isNotEmpty;
    return _AuditPanel(
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 13,
        runSpacing: 10,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _dropdown(
                'User',
                'All Users',
                _actor,
                batch?.actors ?? [],
                (value) => _filter(() => _actor = value),
              ),
              _dropdown(
                'Action',
                'All Actions',
                _action,
                batch?.actions ?? [],
                (value) => _filter(() => _action = value),
              ),
              _dropdown(
                'Browser',
                'All Browsers',
                _browser,
                batch?.browsers ?? [],
                (value) => _filter(() => _browser = value),
              ),
              OutlinedButton.icon(
                onPressed: _dateRange,
                icon: const Icon(Icons.calendar_today_outlined, size: 17),
                label: Text(
                  _range == null
                      ? 'Date Range'
                      : '${auditDay(_range!.start)} – ${auditDay(_range!.end)}',
                ),
              ),
              if (filtered)
                TextButton(
                  onPressed: () => _filter(() {
                    _actor = _action = _browser = null;
                    _range = null;
                    _search.clear();
                  }),
                  child: const Text('Clear filters'),
                ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 234,
                child: TextField(
                  controller: _search,
                  onChanged: _searchChanged,
                  maxLength: 160,
                  decoration: const InputDecoration(
                    hintText: 'Search audit logs',
                    prefixIcon: Icon(Icons.search, size: 18),
                    isDense: true,
                    counterText: '',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              FilledButton.icon(
                onPressed: _loading || _exporting || (batch?.total ?? 0) == 0
                    ? null
                    : _export,
                icon: const Icon(Icons.download_outlined, size: 18),
                label: Text(_exporting ? 'Exporting…' : 'Export Logs'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _dropdown(
    String label,
    String all,
    String? value,
    List<String> options,
    ValueChanged<String?> onChanged,
  ) {
    return SizedBox(
      width: 154,
      child: DropdownButtonFormField<String>(
        key: ValueKey('$label:$value'),
        initialValue: value ?? '',
        isExpanded: true,
        decoration: InputDecoration(
          labelText: label,
          isDense: true,
          border: const OutlineInputBorder(),
        ),
        items: [
          DropdownMenuItem(value: '', child: Text(all)),
          for (final option in {...options, ?value})
            DropdownMenuItem(
              value: option,
              child: Text(
                label == 'Action' ? _attendanceActionLabel(option) : option,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: _batch == null
            ? null
            : (value) => onChanged(value?.isEmpty == true ? null : value),
      ),
    );
  }

  Widget _recordPanel(BuildContext context) {
    final batch = _batch;
    final records = batch?.records ?? [];
    final total = batch?.total ?? 0;
    return _AuditPanel(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_loading) const LinearProgressIndicator(),
          if (records.isEmpty && !_loading)
            const Padding(
              padding: EdgeInsets.all(26),
              child: Center(child: Text('No matching audit records.')),
            ),
          if (records.isNotEmpty)
            LayoutBuilder(
              builder: (context, box) {
                if (box.maxWidth < 785) {
                  return Column(
                    children: [
                      for (final row in records)
                        ListTile(
                          leading: _avatar(context, row.actor),
                          title: Text(row.actor),
                          subtitle: Text(
                            '${_attendanceActionLabel(row.action)} · ${row.subject}\n${_dateLabel(context, row)} (PHT)',
                          ),
                          trailing: _detailsAction(row),
                        ),
                    ],
                  );
                }
                return _desktopTable(context, records);
              },
            ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 6),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  records.isEmpty
                      ? '0 audit records'
                      : 'Showing ${_offset + 1}–${_offset + records.length} of $total audit records',
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Previous audit page',
                      onPressed: _loading || _offset == 0
                          ? null
                          : () {
                              _offset -= _pageSize;
                              _load();
                            },
                      icon: const Icon(Icons.chevron_left),
                    ),
                    Text('Page ${_offset ~/ _pageSize + 1}'),
                    IconButton(
                      tooltip: 'Next audit page',
                      onPressed: _loading || _offset + _pageSize >= total
                          ? null
                          : () {
                              _offset += _pageSize;
                              _load();
                            },
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _desktopTable(BuildContext context, List<OrgAuditRecord> records) {
    final theme = Theme.of(context);
    Widget cell(Widget child) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 9),
      child: child,
    );
    const headings = [
      'USER',
      'ROLE',
      'ACTION',
      'DATE & TIME (PHT)',
      'SUBJECT',
      'BROWSER / DEVICE',
      'ACTIONS',
    ];
    return Table(
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      columnWidths: const {
        0: FlexColumnWidth(1.4),
        1: FlexColumnWidth(1),
        2: FlexColumnWidth(1.05),
        3: FlexColumnWidth(1.2),
        4: FlexColumnWidth(1.85),
        5: FlexColumnWidth(1.1),
        6: FixedColumnWidth(80),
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
            for (final label in headings)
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
        for (final row in records)
          TableRow(
            children: [
              cell(
                Row(
                  children: [
                    _avatar(context, row.actor),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(row.actor, style: theme.textTheme.titleSmall),
                    ),
                  ],
                ),
              ),
              cell(
                Text(
                  row.role ?? 'Not recorded',
                  style: theme.textTheme.bodySmall,
                ),
              ),
              cell(_actionBadge(context, row.action)),
              cell(
                Text(
                  _dateLabel(context, row),
                  style: theme.textTheme.bodySmall,
                ),
              ),
              cell(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      row.subject,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      row.module,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              cell(
                Text(
                  [
                        row.browser,
                        row.device,
                      ].whereType<String>().join(' · ').isEmpty
                      ? 'Not recorded'
                      : [
                          row.browser,
                          row.device,
                        ].whereType<String>().join(' · '),
                  style: theme.textTheme.bodySmall,
                ),
              ),
              cell(_detailsAction(row)),
            ],
          ),
      ],
    );
  }

  Widget _avatar(BuildContext context, String value) {
    final colors = Theme.of(context).colorScheme;
    final initials = value
        .trim()
        .split(RegExp(r'\s+'))
        .where((piece) => piece.isNotEmpty)
        .take(2)
        .map((piece) => piece.characters.first.toUpperCase())
        .join();
    return CircleAvatar(
      radius: 15,
      backgroundColor: colors.primaryContainer,
      foregroundColor: colors.onPrimaryContainer,
      child: Text(
        initials.isEmpty ? '—' : initials,
        style: const TextStyle(fontSize: 10),
      ),
    );
  }

  String _attendanceActionLabel(String action) =>
      switch (action.trim().toLowerCase().replaceAll(RegExp(r'[-_ ]'), '')) {
        'checkin' => 'Attendance recorded',
        'checkout' => 'Legacy attendance exit',
        _ => action,
      };

  Widget _actionBadge(BuildContext context, String text) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final (background, foreground) = switch (text.toLowerCase()) {
      'deleted' ||
      'cancelled' ||
      'rejected' ||
      'revoked' => (colors.errorContainer, colors.onErrorContainer),
      'updated' ||
      'exported' => (colors.secondaryContainer, colors.onSecondaryContainer),
      _ => (colors.primaryContainer, colors.onPrimaryContainer),
    };
    return Align(
      alignment: Alignment.centerLeft,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Text(
            _attendanceActionLabel(text),
            style: theme.textTheme.labelSmall?.copyWith(color: foreground),
          ),
        ),
      ),
    );
  }

  Widget _detailsAction(OrgAuditRecord row) => IconButton(
    tooltip: 'View audit record',
    onPressed: () => _details(row),
    icon: const Icon(Icons.visibility_outlined, size: 19),
  );

  void _details(OrgAuditRecord record) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Theme(
        data: KaisaTypography.homeTheme(ctx),
        child: AlertDialog(
          title: const Text('Audit Record Details'),
          scrollable: true,
          content: SizedBox(
            width: 490,
            child: Builder(
              builder: (context) {
                final theme = Theme.of(context);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final (label, value) in [
                      ('User', record.actor),
                      ('Actor user ID', record.actorUserId ?? 'Not recorded'),
                      ('Role', record.role ?? 'Not recorded'),
                      (
                        'Permissions at time of action',
                        record.permissionsLabel,
                      ),
                      ('Action', _attendanceActionLabel(record.action)),
                      ('Date & time (PHT)', _dateLabel(context, record)),
                      ('Subject', record.subject),
                      ('Module', record.module),
                      ('Browser', record.browser ?? 'Not recorded'),
                      ('Device', record.device ?? 'Not recorded'),
                    ]) ...[
                      Text(
                        label,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      SelectableText(value),
                      const Divider(height: 14),
                    ],
                  ],
                );
              },
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
    );
  }
}

class _AuditPanel extends StatelessWidget {
  const _AuditPanel({
    required this.child,
    this.padding = const EdgeInsets.all(14),
  });
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(9),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: padding, child: child),
    );
  }
}
