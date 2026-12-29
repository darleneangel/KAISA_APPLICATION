import '../../../core/widgets/audit_details.dart';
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
  final _horizontal = ScrollController();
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
    _horizontal.dispose();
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
          color: theme.brightness == Brightness.light
              ? const Color(0xfff6f6fc)
              : theme.colorScheme.surface,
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
                      constraints: const BoxConstraints(maxWidth: 1600),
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
                                    style: theme.textTheme.headlineMedium?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  const Text(
                                    'Track recorded administrative actions for this organization.',
                                  ),
                                ],
                              ),
                              if (_organizationId?.isNotEmpty == true)
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    if (_batch != null) _connectionBadge(context),
                                    OutlinedButton.icon(
                                      onPressed: _loading ? null : () => _load(),
                                      icon: const Icon(Icons.refresh, size: 18),
                                      label: const Text('Refresh'),
                                    ),
                                    OutlinedButton.icon(
                                      onPressed: _loading ||
                                              _exporting ||
                                              (_batch?.total ?? 0) == 0
                                          ? null
                                          : _export,
                                      icon: const Icon(
                                        Icons.download_outlined,
                                        size: 18,
                                      ),
                                      label: Text(
                                        _exporting ? 'Exporting…' : 'Export CSV',
                                      ),
                                    ),
                                  ],
                                ),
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
    final search = TextField(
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
    );
    final controls = Wrap(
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
          icon: const Icon(Icons.date_range_outlined, size: 17),
          label: Text(
            _range == null
                ? 'All Dates'
                : '${auditDay(_range!.start)} – ${auditDay(_range!.end)}',
          ),
        ),
        OutlinedButton(
          onPressed: filtered
              ? () => _filter(() {
                  _actor = _action = _browser = null;
                  _range = null;
                  _search.clear();
                })
              : null,
          child: const Text('Clear Filters'),
        ),
      ],
    );
    return _AuditPanel(
      padding: const EdgeInsets.all(12),
      child: LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth >= 1200) {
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
                return Scrollbar(
                  controller: _horizontal,
                  thumbVisibility: box.maxWidth < 1060,
                  child: SingleChildScrollView(
                    controller: _horizontal,
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: box.maxWidth < 1060 ? 1060.0 : box.maxWidth,
                      child: _desktopTable(context, records),
                    ),
                  ),
                );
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
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    OutlinedButton(
                      onPressed: _loading || _offset == 0
                          ? null
                          : () {
                              _offset -= _pageSize;
                              _load();
                            },
                      child: const Text('Previous'),
                    ),
                    Text('Page ${_offset ~/ _pageSize + 1}'),
                    OutlinedButton(
                      onPressed: _loading || _offset + _pageSize >= total
                          ? null
                          : () {
                              _offset += _pageSize;
                              _load();
                            },
                      child: const Text('Next'),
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
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
      child: DefaultTextStyle(
        style: theme.textTheme.bodySmall!,
        child: child,
      ),
    );
    const headings = [
      'Administrator',
      'Module',
      'Action',
      'Subject',
      'Date and Time (PHT)',
      'Browser / Device',
      'Details',
    ];
    return Table(
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      columnWidths: const {
        0: FlexColumnWidth(1.55),
        1: FlexColumnWidth(1.15),
        2: FlexColumnWidth(1.05),
        3: FlexColumnWidth(1.7),
        4: FlexColumnWidth(1.3),
        5: FlexColumnWidth(1.1),
        6: FixedColumnWidth(150),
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
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w700,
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
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      row.actor,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      row.role ?? 'Not recorded',
                      style: TextStyle(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              cell(Text(row.module)),
              cell(_actionText(context, row.action)),
              cell(Text(row.subject)),
              cell(Text(_dateLabel(context, row))),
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

  Widget _actionText(BuildContext context, String action) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final color = switch (action.toLowerCase()) {
      'created' || 'published' || 'report resolved' || 'checkin' ||
      'attendance recorded' =>
        dark ? const Color(0xff99dfba) : const Color(0xff226949),
      'updated' || 'review started' =>
        dark ? const Color(0xffffd56f) : const Color(0xff805800),
      'archived' || 'report dismissed' || 'deleted' || 'cancelled' ||
      'rejected' || 'revoked' => colors.error,
      _ => colors.onSurfaceVariant,
    };
    return Text(
      _attendanceActionLabel(action),
      style: TextStyle(color: color, fontWeight: FontWeight.w700),
    );
  }

  Widget _detailsAction(OrgAuditRecord row) {
    final theme = Theme.of(context);
    return TextButton.icon(
      onPressed: () => _details(row),
      icon: const Icon(Icons.visibility_outlined, size: 16),
      label: const Text('View Details', maxLines: 1, softWrap: false),
      style: TextButton.styleFrom(
        foregroundColor: theme.colorScheme.primary,
        textStyle: theme.textTheme.bodySmall?.copyWith(
          fontWeight: FontWeight.w600,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
      ),
    );
  }

  void _details(OrgAuditRecord record) {
    showDialog<void>(
      context: context,
      builder: (_) => AuditDetails([
        ('Administrator', record.actor),
        ('Assigned role', record.role),
        ('Module', record.module),
        ('Action', _attendanceActionLabel(record.action)),
        ('Subject', record.subject),
        ('Date and time', _dateLabel(context, record)),
        ('Actor user ID', record.actorUserId),
        ('Permissions at time of action', record.permissionsLabel),
        ('Browser', record.browser),
        ('Device', record.device),
      ]),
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
