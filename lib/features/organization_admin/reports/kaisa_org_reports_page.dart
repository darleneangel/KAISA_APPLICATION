import '../../../core/search/search_query.dart';
import '../../../core/services/kaisa_pdf_report.dart';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:go_router/go_router.dart';
import 'package:printing/printing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:universal_html/html.dart' as html;

import '../../../core/services/database_reconciler.dart';
import '../../../core/widgets/chart_details_dialog.dart';
import '../invitations/kaisa_org_admin_gate.dart';
import 'org_feedback_reviews.dart';
import '../../resident/widgets/kaisa_resident_design.dart';

class KaisaOrgReportsPage extends StatefulWidget {
  const KaisaOrgReportsPage({super.key});

  @override
  State<KaisaOrgReportsPage> createState() => _KaisaOrgReportsPageState();
}

class _KaisaOrgReportsPageState extends State<KaisaOrgReportsPage> {
  ColorScheme get _colors => Theme.of(context).colorScheme;
  bool get _isDark => _colors.brightness == Brightness.dark;
  Color get _forest => _isDark ? _colors.primary : const Color(0xFF14532D);
  Color get _chartTrack =>
      _isDark ? _colors.outlineVariant : const Color(0xFFDCE2F3);
  static const _gold = Color(0xFFFDBC19);
  static const _eventFilterAll = '__all_events__';
  static const _pageSize = 25;

  final db = Supabase.instance.client;
  final _trendExportKey = GlobalKey();
  final _categoryExportKey = GlobalKey();
  final _attendanceScroll = ScrollController();
  String? orgId;
  String? selectedEventId;
  String attendanceStatus = 'all';
  String eventStatusFilter = 'all';
  String searchQuery = '';
  String? error;
  String? attendanceError;
  bool loading = true;
  bool attendanceLoading = false;
  bool exporting = false;
  bool canExport = false;
  int page = 0;
  int request = 0;
  DateTime fromDate = _dateOnly(
    DateTime.now().subtract(const Duration(days: 89)),
  );
  DateTime toDate = _dateOnly(DateTime.now());
  Map<String, dynamic> report = {};
  List<Map<String, dynamic>> events = [];
  List<Map<String, dynamic>> eventOptions = [];
  List<Map<String, dynamic>> attendanceRows = [];
  int attendanceTotal = 0;
  String? _routeOrgId;
  String? _routeEventId;
  DatabaseReconciler? _reconciler;

  @override
  void initState() {
    super.initState();
    _reconciler = DatabaseReconciler(
      client: db,
      tables: const {
        'kaisa_events': null,
        'kaisa_event_attendance': null,
        'kaisa_event_registrations': null,
      },
      refresh: () async {
        if (!loading && !attendanceLoading && !exporting) await _refresh();
      },
      visible: () => mounted && ModalRoute.isCurrentOf(context) != false,
    );
  }

  @override
  void dispose() {
    _reconciler?.dispose();
    _attendanceScroll.dispose();
    super.dispose();
  }

  static DateTime _dateOnly(DateTime value) =>
      DateTime(value.year, value.month, value.day);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final uri = GoRouterState.of(context).uri;
    final requestedOrgId = uri.queryParameters['organizationId'];
    final requestedEventId = uri.queryParameters['eventId'];
    final access = KaisaOrgAdminAccessScope.maybeOf(context);
    final nextCanExport =
        access == null ||
        access.isAdmin ||
        access.permissions.contains('reports.export');

    if (_routeOrgId != requestedOrgId) {
      _routeOrgId = requestedOrgId;
      _routeEventId = requestedEventId;
      orgId = requestedOrgId;
      selectedEventId = requestedEventId;
      report = {};
      events = [];
      eventOptions = [];
      attendanceRows = [];
      attendanceTotal = 0;
      final token = ++request;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && token == request) _refresh();
      });
    } else if (_routeEventId != requestedEventId) {
      _routeEventId = requestedEventId;
      selectedEventId = requestedEventId;
      final token = ++request;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && token == request) _refresh();
      });
    }

    if (canExport != nextCanExport) {
      canExport = nextCanExport;
      if (orgId != null) {
        final token = ++request;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && token == request) _refresh();
        });
      }
    }
  }

  List<Map<String, dynamic>> _rows(Object? raw) {
    if (raw is! List) return [];
    return raw.map((value) => Map<String, dynamic>.from(value as Map)).toList();
  }

  List<Map<String, dynamic>> _eventRows(Object? raw) {
    final eventsById = <String, Map<String, dynamic>>{};
    for (final event in _rows(raw)) {
      final id = event['event_id']?.toString();
      if (id != null && id.isNotEmpty) eventsById[id] = event;
    }
    return eventsById.values.toList();
  }

  Map<String, dynamic> _map(Object? raw) =>
      raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};

  int _int(Object? value) =>
      value is num ? value.round() : int.tryParse('$value') ?? 0;

  double _double(Object? value) =>
      value is num ? value.toDouble() : double.tryParse('$value') ?? 0;

  String _dateParam(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  Map<String, dynamic> _reportParams(String id) => {
    'p_organization_id': id,
    'p_from': _dateParam(fromDate),
    'p_to': _dateParam(toDate),
    'p_event_id': selectedEventId,
    'p_event_status': eventStatusFilter,
  };

  Future<void> _refresh() async {
    final id = orgId;
    if (id == null || id.isEmpty) {
      if (mounted) {
        setState(() {
          loading = false;
          error = 'Select an organization before viewing reports.';
        });
      }
      return;
    }

    final token = ++request;
    setState(() {
      loading = true;
      error = null;
      attendanceError = null;
      attendanceLoading = canExport;
      attendanceRows = [];
      attendanceTotal = 0;
    });

    try {
      if (selectedEventId != null && eventOptions.isEmpty) {
        final allEventsReport = _map(
          await db.rpc(
            'kaisa_admin_reports_v4',
            params: {..._reportParams(id), 'p_event_id': null},
          ),
        );
        if (!mounted || token != request) return;
        eventOptions = _eventRows(allEventsReport['event_summary']);
      }
      final result = await db.rpc(
        'kaisa_admin_reports_v4',
        params: _reportParams(id),
      );
      if (!mounted || token != request) return;
      final nextReport = _map(result);
      final nextEvents = _eventRows(nextReport['event_summary']);
      final selectedEventMissing =
          selectedEventId != null &&
          !nextEvents.any((event) => '${event['event_id']}' == selectedEventId);
      if (selectedEventMissing) {
        selectedEventId = null;
        await _refresh();
        return;
      }
      setState(() {
        report = nextReport;
        events = nextEvents;
        if (selectedEventId == null) eventOptions = nextEvents;
        loading = false;
      });
      if (canExport) await _loadAttendance(token);
    } catch (e) {
      if (!mounted || token != request) return;
      setState(() {
        error = e.toString();
        loading = false;
        attendanceLoading = false;
      });
    }
  }

  Future<void> _loadAttendance(int token) async {
    final id = orgId;
    if (id == null || !canExport) return;
    try {
      final result = await db.rpc(
        'kaisa_admin_report_attendance_v4',
        params: {
          ..._reportParams(id),
          'p_status': attendanceStatus,
          'p_offset': page * _pageSize,
          'p_limit': _pageSize,
        },
      );
      if (!mounted || token != request) return;
      final payload = _map(result);
      setState(() {
        attendanceRows = _rows(payload['rows']);
        attendanceTotal = _int(payload['total']);
        attendanceError = null;
      });
    } catch (e) {
      if (!mounted || token != request) return;
      setState(() {
        attendanceRows = [];
        attendanceTotal = 0;
        attendanceError = e.toString();
      });
    } finally {
      if (mounted && token == request) {
        setState(() => attendanceLoading = false);
      }
    }
  }

  Future<void> _applyFilters() async {
    page = 0;
    await _refresh();
  }

  Future<void> _chooseDates() async {
    final now = _dateOnly(DateTime.now());
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2010),
      lastDate: now,
      initialDateRange: DateTimeRange(start: fromDate, end: toDate),
      helpText: 'Choose report date range',
      builder: (context, child) =>
          Theme(data: Theme.of(context), child: child!),
    );
    if (picked == null || !mounted) return;
    final days = picked.end.difference(picked.start).inDays;
    if (days > 366) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Choose a range of 367 days or less.')),
      );
      return;
    }
    setState(() {
      fromDate = _dateOnly(picked.start);
      toDate = _dateOnly(picked.end);
    });
    await _applyFilters();
  }

  String _formatDate(Object? value, {bool withTime = false}) {
    final parsed = value == null
        ? null
        : DateTime.tryParse('$value')?.toLocal();
    if (parsed == null) return '—';
    final date =
        '${parsed.month.toString().padLeft(2, '0')}/'
        '${parsed.day.toString().padLeft(2, '0')}/'
        '${parsed.year}';
    if (!withTime) return date;
    final hour = parsed.hour % 12 == 0 ? 12 : parsed.hour % 12;
    final minute = parsed.minute.toString().padLeft(2, '0');
    return '$date · $hour:$minute ${parsed.hour < 12 ? 'AM' : 'PM'}';
  }

  String _rangeLabel() =>
      '${_formatDate(_dateParam(fromDate))} – ${_formatDate(_dateParam(toDate))}';

  String _csvCell(Object? value) {
    var text = (value ?? '').toString();
    if (RegExp(r'^\s*[=+@\-]').hasMatch(text)) text = "'$text";
    return '"${text.replaceAll('"', '""')}"';
  }

  Future<List<Map<String, dynamic>>> _getAllAttendance() async {
    final id = orgId;
    if (id == null) return [];
    const batchSize = 200;
    final rows = <Map<String, dynamic>>[];
    var offset = 0;
    var total = 0;
    do {
      final result = await db.rpc(
        'kaisa_admin_report_attendance_v4',
        params: {
          ..._reportParams(id),
          'p_status': attendanceStatus,
          'p_offset': offset,
          'p_limit': batchSize,
        },
      );
      final payload = _map(result);
      final batch = _rows(payload['rows']);
      total = _int(payload['total']);
      rows.addAll(batch);
      offset += batch.length;
      if (batch.isEmpty) break;
    } while (offset < total);
    return rows;
  }

  Future<void> _export({required bool pdf}) async {
    if (!canExport || exporting) return;
    setState(() => exporting = true);
    try {
      final rows = await _getAllAttendance();
      if (!mounted) return;
      final eventName = selectedEventId == null
          ? 'All events'
          : (events.cast<Map<String, dynamic>?>().firstWhere(
                  (event) => '${event?['event_id']}' == selectedEventId,
                  orElse: () => null,
                )?['event'] ??
                'Event');
      if (pdf) {
        final bytes = await KaisaPdfReport.build(
          category: 'Organization Administration',
          title: 'Attendance & Participation Report',
          preparedBy: KaisaPdfReport.preparedBy(
            Supabase.instance.client.auth.currentUser,
            KaisaOrgAdminAccessScope.maybeOf(context)?.isAdmin == false
                ? 'Organization Officer'
                : 'Organization Administrator',
          ),
          scope:
              '$eventName | ${KaisaPdfReport.period(fromDate, toDate)} | Status: ${_statusLabel(attendanceStatus)}',
          headings: const [
            'Resident',
            'Event',
            'Registration',
            'Attendance verification',
            'Attendance time',
            'Hours credited',
          ],
          rows: [
            for (final row in rows)
              [
                '${row['name'] ?? 'Resident'}',
                '${row['event'] ?? ''}',
                '${row['registration_status'] ?? ''}',
                '${row['verification'] ?? ''}',
                KaisaPdfReport.date(row['attendance_at'], withTime: true),
                '${row['hours_credited'] ?? 'Unavailable'}',
              ],
          ],
          summary: {'Matching records': '${rows.length}'},
        );
        await Printing.layoutPdf(onLayout: (_) async => bytes);
      } else {
        if (!kIsWeb) {
          throw UnsupportedError(
            'CSV download is available on web. Use PDF on mobile.',
          );
        }
        final lines = <String>[
          'Resident,Event,Registration,Attendance verification,Attendance time,Hours credited',
          for (final row in rows)
            [
              row['name'],
              row['event'],
              row['registration_status'],
              row['verification'],
              row['attendance_at'],
              row['hours_credited'],
            ].map(_csvCell).join(','),
        ];
        final blob = html.Blob([
          utf8.encode('\uFEFF${lines.join('\r\n')}'),
        ], 'text/csv;charset=utf-8');
        final url = html.Url.createObjectUrlFromBlob(blob);
        try {
          html.AnchorElement(href: url)
            ..setAttribute(
              'download',
              'kaisa_attendance_${_dateParam(fromDate)}_${_dateParam(toDate)}.csv',
            )
            ..click();
        } finally {
          html.Url.revokeObjectUrl(url);
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Report export failed: $e')));
      }
    } finally {
      if (mounted) setState(() => exporting = false);
    }
  }

  String _statusLabel(String status) => switch (status) {
    'attended' => 'Attended',
    'registered' => 'Registered only',
    _ => 'All records',
  };

  Future<void> _showExpandedChart({
    required String title,
    required String subtitle,
    required bool category,
    bool turnout = false,
  }) async {
    final key = category ? _categoryExportKey : _trendExportKey;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        insetPadding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1050, maxHeight: 750),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: Theme.of(dialogContext).textTheme.titleLarge
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 4),
                          Text(subtitle),
                        ],
                      ),
                    ),
                    if (kIsWeb)
                      IconButton(
                        tooltip: 'Download chart as PNG',
                        onPressed: () => _exportChartPng(key, title),
                        icon: const Icon(Icons.image_outlined),
                      ),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: () => Navigator.pop(dialogContext),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Expanded(
                  child: RepaintBoundary(
                    key: key,
                    child: ColoredBox(
                      color: Theme.of(dialogContext).colorScheme.surface,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: category
                            ? _categoryChart()
                            : turnout
                            ? _turnoutChart(expanded: true)
                            : _attendanceChart(expanded: true),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _exportChartPng(GlobalKey key, String title) async {
    try {
      await WidgetsBinding.instance.endOfFrame;
      final renderObject = key.currentContext?.findRenderObject();
      if (renderObject is! RenderRepaintBoundary) {
        throw StateError('Chart image is not ready.');
      }
      final image = await renderObject.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (data == null) throw StateError('Unable to encode chart image.');
      final blob = html.Blob([
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      ], 'image/png');
      final url = html.Url.createObjectUrlFromBlob(blob);
      try {
        final safeTitle = title.toLowerCase().replaceAll(
          RegExp(r'[^a-z0-9]+'),
          '_',
        );
        html.AnchorElement(href: url)
          ..setAttribute('download', 'kaisa_$safeTitle.png')
          ..click();
      } finally {
        html.Url.revokeObjectUrl(url);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Chart image export failed: $e')),
        );
      }
    }
  }

  Map<String, dynamic> get metrics =>
      report['metrics'] is Map ? _map(report['metrics']) : {};

  List<Map<String, dynamic>> get categories =>
      _rows(report['category_summary']);

  Color get _ink => Theme.of(context).colorScheme.onSurface;
  Color get _muted => Theme.of(context).colorScheme.onSurfaceVariant;
  Color get _line => Theme.of(context).colorScheme.outlineVariant;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Theme(
      data: KaisaTypography.homeTheme(context),
      child: DefaultTextStyle.merge(
        style: KaisaTypography.body(
          TextStyle(color: colors.onSurface, fontSize: 14),
        ),
        child: ColoredBox(
          color: Theme.of(context).scaffoldBackgroundColor,
          child: SingleChildScrollView(
            padding: EdgeInsets.all(
              KaisaResidentDesign.pagePadding(MediaQuery.sizeOf(context).width),
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1400),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _pageHeading(),
                    const SizedBox(height: 20),
                    _filters(),
                    if (loading) ...[
                      const SizedBox(height: 28),
                      const Center(child: CircularProgressIndicator()),
                    ],
                    if (error != null) _errorPanel(error!),
                    if (!loading && error == null) ...[
                      const SizedBox(height: 20),
                      _metricGrid(),
                      const SizedBox(height: 20),
                      _chartGrid(),
                      const SizedBox(height: 20),
                      _eventSummary(),
                      const SizedBox(height: 20),
                      _feedbackSection(
                        title: 'Feedback & Reviews',
                        subtitle:
                            'Resident ratings and comments from events and organization feedback.',
                        icon: Icons.rate_review_outlined,
                      ),
                      const SizedBox(height: 20),
                      _attendanceSection(),
                    ],
                    const SizedBox(height: 20),
                    Text(
                      'Report data is scoped to this organization and date range. Generic community-feed comments are not included because they are not linked to an event or organization.',
                      style: TextStyle(
                        color: _muted,
                        fontSize: 12,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _pageHeading() => LayoutBuilder(
    builder: (context, constraints) {
      final compact = constraints.maxWidth < 900;
      final actions = Wrap(
        spacing: 10,
        runSpacing: 8,
        children: [
          OutlinedButton.icon(
            onPressed: !canExport || exporting || !kIsWeb
                ? null
                : () => _export(pdf: false),
            icon: const Icon(Icons.table_view_outlined),
            label: const Text('Export CSV'),
          ),
          FilledButton.icon(
            onPressed: !canExport || exporting
                ? null
                : () => _export(pdf: true),
            icon: const Icon(Icons.picture_as_pdf_outlined),
            label: Text(exporting ? 'Preparing…' : 'Export PDF Report'),
          ),
          IconButton.outlined(
            tooltip: 'Refresh data',
            onPressed: loading || exporting ? null : _refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      );
      final heading = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'INSIGHTS & GOVERNANCE',
            style: TextStyle(
              color: Theme.of(context).colorScheme.primary,
              fontSize: 11,
              letterSpacing: 1.2,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Reports & Exports',
            style: KaisaTypography.heading(
              TextStyle(fontSize: 32, fontWeight: FontWeight.w800, color: _ink),
            ),
          ),
          const SizedBox(height: 5),
          Text(
            'Analyze event participation, attendance trends, and export verified governance records.',
            style: TextStyle(color: _muted, fontSize: 14),
          ),
        ],
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (compact) ...[
            heading,
            const SizedBox(height: 14),
            actions,
          ] else
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(child: heading),
                const SizedBox(width: 20),
                actions,
              ],
            ),
        ],
      );
    },
  );

  Widget _filters() {
    final filteredEvents = <String, Map<String, dynamic>>{};
    for (final event in eventOptions.where(_matchesSearch)) {
      filteredEvents.putIfAbsent('${event['event_id']}', () => event);
    }
    final selectedEvent = eventOptions.cast<Map<String, dynamic>?>().firstWhere(
      (event) => '${event?['event_id']}' == selectedEventId,
      orElse: () => null,
    );
    final eventLabel = selectedEventId == null
        ? 'All Events (${eventOptions.length})'
        : '${selectedEvent?['event'] ?? 'Event'}';
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(KaisaResidentDesign.cardRadius),
        border: Border.all(color: _line),
        boxShadow: [
          BoxShadow(
            color: _forest.withValues(alpha: .05),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 950;
              final search = SizedBox(
                width: compact ? double.infinity : 320,
                child: TextField(
                  onChanged: (value) => setState(() => searchQuery = value),
                  decoration: const InputDecoration(
                    hintText: 'Search events, attendees, or report IDs...',
                    prefixIcon: Icon(Icons.search),
                    border: OutlineInputBorder(),
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 12,
                    ),
                  ),
                ),
              );
              final filters = Wrap(
                spacing: 10,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: compact ? 260 : 300,
                    child: PopupMenuButton<String>(
                      tooltip: 'Filter by event',
                      enabled: !loading,
                      onSelected: (value) {
                        setState(() {
                          selectedEventId = value == _eventFilterAll
                              ? null
                              : value;
                        });
                        _applyFilters();
                      },
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: _eventFilterAll,
                          child: Text('All Events (${eventOptions.length})'),
                        ),
                        for (final event in filteredEvents.values)
                          PopupMenuItem(
                            value: '${event['event_id']}',
                            child: Text('${event['event'] ?? 'Event'}'),
                          ),
                      ],
                      child: Container(
                        height: 56,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          border: Border.all(color: _line),
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.event_outlined, color: _muted),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Event',
                                    style: TextStyle(
                                      color: _muted,
                                      fontSize: 10,
                                    ),
                                  ),
                                  Text(
                                    eventLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: _ink, fontSize: 14),
                                  ),
                                ],
                              ),
                            ),
                            const Icon(Icons.arrow_drop_down),
                          ],
                        ),
                      ),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: loading ? null : _chooseDates,
                    icon: const Icon(Icons.calendar_month_outlined),
                    label: Text(_rangeLabel()),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 16,
                      ),
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Filter event status',
                    onSelected: (value) {
                      setState(() => eventStatusFilter = value);
                      _applyFilters();
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'all', child: Text('All statuses')),
                      PopupMenuItem(
                        value: 'completed',
                        child: Text('Completed'),
                      ),
                      PopupMenuItem(value: 'ongoing', child: Text('Ongoing')),
                      PopupMenuItem(value: 'upcoming', child: Text('Upcoming')),
                    ],
                    child: Container(
                      height: 48,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        border: Border.all(color: _line),
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.tune),
                          const SizedBox(width: 8),
                          Text(
                            eventStatusFilter == 'all'
                                ? 'Filter'
                                : _titleCase(eventStatusFilter),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [search, ...filters.children],
              );
            },
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: Text(
              'Last synced: ${_formatDate(report['generated_at'], withTime: true)}',
              style: TextStyle(color: _muted, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  bool _matchesSearch(Map<String, dynamic> event) {
    final query = searchQuery.trim().toLowerCase();
    return SearchQuery(query).matches([
      event['event'],
      event['event_id'],
      event['category'],
      event['location'],
    ]);
  }

  String _titleCase(String value) =>
      value.isEmpty ? value : '${value[0].toUpperCase()}${value.substring(1)}';

  Widget _errorPanel(String message) => Container(
    margin: const EdgeInsets.only(top: 20),
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.errorContainer,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Row(
      children: [
        Icon(Icons.error_outline, color: Theme.of(context).colorScheme.error),
        const SizedBox(width: 12),
        Expanded(child: Text('Unable to load reports: $message')),
        TextButton(onPressed: _refresh, child: const Text('Retry')),
      ],
    ),
  );

  Widget _metricGrid() {
    final turnout = _double(metrics['turnout_rate']);
    final certificateCoverage = _double(metrics['certificate_coverage_rate']);
    final reviews = _int(metrics['feedback_count']);
    final entries = <(String, String, String, IconData, Color)>[
      (
        'Total Registered',
        '${_int(metrics['registered'])}',
        'Within selected date range',
        Icons.how_to_reg_outlined,
        _forest,
      ),
      (
        'Verified Attended',
        '${_int(metrics['attended'])}',
        '${turnout.toStringAsFixed(1)}% turnout · attendance verified',
        Icons.verified_outlined,
        _isDark ? _colors.primary : const Color(0xFF15803D),
      ),
      (
        'Certificates Issued',
        '${_int(metrics['certificates_issued'])}',
        '${certificateCoverage.toStringAsFixed(1)}% of attended residents',
        Icons.workspace_premium_outlined,
        _isDark ? _colors.primary : const Color(0xFF15803D),
      ),
      (
        'Average Rating',
        '${_rating(metrics['average_rating'])} / 5.0',
        'Across $reviews verified reviews',
        Icons.star_rounded,
        _gold,
      ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final count = constraints.maxWidth >= 1180
            ? 4
            : constraints.maxWidth >= 700
            ? 2
            : 1;
        final spacing = 12.0;
        final width = (constraints.maxWidth - spacing * (count - 1)) / count;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final entry in entries)
              SizedBox(
                width: width,
                child: _metricCard(
                  entry.$1,
                  entry.$2,
                  entry.$3,
                  entry.$4,
                  entry.$5,
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _metricCard(
    String title,
    String value,
    String detail,
    IconData icon,
    Color accent,
  ) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      constraints: const BoxConstraints(minHeight: 158),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(KaisaResidentDesign.cardRadius),
        border: Border(left: BorderSide(color: accent, width: 4)),
        boxShadow: [
          BoxShadow(
            color: colors.shadow.withValues(alpha: .05),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(fontSize: 13, color: _muted),
                ),
              ),
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: accent),
              ),
            ],
          ),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: KaisaTypography.metric(
              TextStyle(
                fontSize: 30,
                fontWeight: FontWeight.w800,
                color: colors.onSurface,
              ),
            ),
          ),
          Text(
            detail,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: _muted, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _chartGrid() => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth >= 900
          ? (constraints.maxWidth - 20) / 2
          : constraints.maxWidth;
      return Wrap(
        spacing: 20,
        runSpacing: 20,
        children: [
          SizedBox(
            width: width,
            child: _chartPanel(
              title: 'Participation & Turnout Trend',
              subtitle:
                  'Registered vs. verified attendance across the selected events.',
              icon: Icons.bar_chart_rounded,
              onExpand: () => _showExpandedChart(
                title: 'Participation & Turnout Trend',
                subtitle: _rangeLabel(),
                category: false,
              ),
              child: SizedBox(height: 300, child: _attendanceChart()),
            ),
          ),
          SizedBox(
            width: width,
            child: _chartPanel(
              title: 'Overall Turnout & Category Split',
              subtitle: 'Verified attendance compared with registrations.',
              icon: Icons.donut_large_outlined,
              onExpand: () => _showExpandedChart(
                title: 'Overall Turnout & Category Split',
                subtitle: _rangeLabel(),
                category: false,
                turnout: true,
              ),
              child: SizedBox(height: 300, child: _turnoutChart()),
            ),
          ),
        ],
      );
    },
  );

  Widget _chartPanel({
    required String title,
    required String subtitle,
    required IconData icon,
    required VoidCallback onExpand,
    required Widget child,
  }) => _panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(icon, color: _forest),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 16,
                  color: _ink,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Expand chart',
              onPressed: onExpand,
              icon: const Icon(Icons.open_in_full),
            ),
          ],
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 32),
          child: Text(subtitle, style: TextStyle(color: _muted, fontSize: 12)),
        ),
        const SizedBox(height: 12),
        child,
      ],
    ),
  );

  Widget _attendanceChart({bool expanded = false}) {
    if (events.isEmpty) {
      return _emptyState(
        'No event participation in this date range',
        'Registered and attended participants will appear here.',
        Icons.bar_chart_rounded,
      );
    }
    final ranked = [...events]
      ..sort((a, b) => _int(b['registered']).compareTo(_int(a['registered'])));
    final points = ranked.take(6).toList();
    final maxValue = points.fold<int>(
      0,
      (value, event) => math.max(
        value,
        math.max(_int(event['registered']), _int(event['attended'])),
      ),
    );
    final interval = math.max(1, (maxValue / 4).ceil()).toDouble();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 16,
          runSpacing: 6,
          children: [
            chartDrilldown(
              onTap: () =>
                  _showEventSeries(points, 'registered', 'Registrations'),
              child: _legend(_chartTrack, 'Registered'),
            ),
            chartDrilldown(
              onTap: () =>
                  _showEventSeries(points, 'attended', 'Verified Attendance'),
              child: _legend(_forest, 'Verified Attendance'),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Expanded(
          child: BarChart(
            BarChartData(
              barTouchData: BarTouchData(
                touchCallback: (event, response) {
                  final spot = response?.spot;
                  if (event is! FlTapUpEvent || spot == null) return;
                  final attendance = spot.touchedRodDataIndex == 1;
                  _showEventSeries(
                    [points[spot.touchedBarGroupIndex]],
                    attendance ? 'attended' : 'registered',
                    attendance ? 'Verified Attendance' : 'Registrations',
                  );
                },
              ),
              maxY: interval * 4,
              barGroups: [
                for (var index = 0; index < points.length; index++)
                  BarChartGroupData(
                    x: index,
                    barsSpace: 4,
                    barRods: [
                      BarChartRodData(
                        toY: _int(points[index]['registered']).toDouble(),
                        color: _chartTrack,
                        width: expanded ? 15 : 11,
                        borderRadius: BorderRadius.circular(3),
                      ),
                      BarChartRodData(
                        toY: _int(points[index]['attended']).toDouble(),
                        color: _forest,
                        width: expanded ? 15 : 11,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ],
                  ),
              ],
              gridData: FlGridData(
                show: true,
                drawVerticalLine: false,
                horizontalInterval: interval,
                getDrawingHorizontalLine: (_) =>
                    FlLine(color: _line, strokeWidth: 1),
              ),
              borderData: FlBorderData(show: false),
              titlesData: FlTitlesData(
                topTitles: const AxisTitles(
                  sideTitles: SideTitles(showTitles: false),
                ),
                rightTitles: const AxisTitles(
                  sideTitles: SideTitles(showTitles: false),
                ),
                leftTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 42,
                    interval: interval,
                    getTitlesWidget: (value, _) => Text(
                      '${value.toInt()}',
                      style: TextStyle(fontSize: 10, color: _muted),
                    ),
                  ),
                ),
                bottomTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 48,
                    getTitlesWidget: (value, _) {
                      final index = value.toInt();
                      if (index < 0 || index >= points.length) {
                        return const SizedBox.shrink();
                      }
                      final title = '${points[index]['event'] ?? 'Event'}';
                      return Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          title.length > 10
                              ? '${title.substring(0, 9)}…'
                              : title,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          style: TextStyle(fontSize: 9, color: _muted),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _turnoutChart({bool expanded = false}) {
    final registered = _int(metrics['registered']);
    final attended = _int(metrics['attended']);
    if (registered == 0) {
      return _emptyState(
        'No registrations in this period',
        'Turnout will be calculated when residents register for events.',
        Icons.donut_large_outlined,
      );
    }
    final pending = math.max(0, registered - attended);
    final turnout = _double(metrics['turnout_rate']);
    return Column(
      children: [
        Expanded(
          child: PieChart(
            PieChartData(
              centerSpaceRadius: expanded ? 78 : 58,
              sectionsSpace: 3,
              sections: [
                PieChartSectionData(
                  value: attended.toDouble(),
                  color: _forest,
                  radius: expanded ? 42 : 34,
                  title: '${turnout.toStringAsFixed(1)}%',
                  titleStyle: TextStyle(
                    color: _isDark ? _colors.onPrimary : Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                PieChartSectionData(
                  value: pending.toDouble(),
                  color: _gold,
                  radius: expanded ? 42 : 34,
                  title: '',
                ),
              ],
              pieTouchData: PieTouchData(
                touchCallback: (event, response) {
                  final index = response?.touchedSection?.touchedSectionIndex;
                  if (event is FlTapUpEvent && (index == 0 || index == 1)) {
                    showChartBreakdown(
                      context,
                      index == 0 ? 'Verified Attendance' : 'Registered only',
                      index == 0 ? attended : pending,
                      total: registered,
                    );
                  }
                },
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        chartDrilldown(
          onTap: () => showChartBreakdown(
            context,
            'Verified Attendance',
            attended,
            total: registered,
          ),
          child: _legend(
            _forest,
            'Attended · ${turnout.toStringAsFixed(1)}% · $attended',
          ),
        ),
        const SizedBox(height: 7),
        chartDrilldown(
          onTap: () => showChartBreakdown(
            context,
            'Registered only',
            pending,
            total: registered,
          ),
          child: _legend(
            _gold,
            'Registered only · ${(100 - turnout).clamp(0, 100).toStringAsFixed(1)}% · $pending',
          ),
        ),
      ],
    );
  }

  void _showEventSeries(
    List<Map<String, dynamic>> rows,
    String field,
    String title,
  ) {
    showChartDetails(
      context,
      title: title,
      subtitle: 'Event totals in the selected chart and reporting period.',
      result:
          '${rows.fold<int>(0, (sum, event) => sum + _int(event[field]))} recorded',
      rows: [
        for (final event in rows)
          (
            title: '${event['event'] ?? 'Event'}',
            value: '${_int(event[field])}',
            subtitle: _formatDate(event['starts_at'], withTime: true),
          ),
      ],
      icon: Icons.event_available_outlined,
    );
  }

  Widget _categoryChart() {
    if (categories.isEmpty) {
      return _emptyState(
        'No event categories to compare',
        'Events in the selected date range will be grouped here.',
        Icons.pie_chart_outline_rounded,
      );
    }
    final sorted = [...categories]
      ..sort((a, b) => _int(b['registered']).compareTo(_int(a['registered'])));
    final palette = [
      Theme.of(context).colorScheme.primary,
      _forest,
      _gold,
      const Color(0xFF8C75A9),
      const Color(0xFF0F766E),
      const Color(0xFF315E9C),
    ];
    return ListView.separated(
      itemCount: sorted.length,
      separatorBuilder: (_, _) => const SizedBox(height: 15),
      itemBuilder: (context, index) {
        final row = sorted[index];
        final registered = _int(row['registered']);
        final attended = _int(row['attended']);
        final color = palette[index % palette.length];
        return chartDrilldown(
          onTap: () => showChartDetails(
            context,
            title: '${row['category'] ?? 'Uncategorized'}',
            subtitle: 'Category totals for the current report filters.',
            result: '$attended attendance records',
            rows: [
              (
                title: 'Events',
                value: '${_int(row['events'])}',
                subtitle: null,
              ),
              (title: 'Registrations', value: '$registered', subtitle: null),
              (
                title: 'Verified Attendance',
                value: '$attended',
                subtitle: null,
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${row['category'] ?? 'Uncategorized'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: _ink,
                      ),
                    ),
                  ),
                  Text(
                    '$attended / $registered',
                    style: TextStyle(
                      fontSize: 12,
                      color: _muted,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 7),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: LinearProgressIndicator(
                  minHeight: 11,
                  value: registered == 0
                      ? 0
                      : (attended / registered).clamp(0, 1).toDouble(),
                  backgroundColor: color.withValues(alpha: .13),
                  color: color,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                '${_int(row['events'])} event${_int(row['events']) == 1 ? '' : 's'} · ${registered == 0 ? 0 : (attended * 100 / registered).round()}% attended',
                style: TextStyle(fontSize: 11, color: _muted),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _legend(Color color, String label) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(3),
        ),
      ),
      const SizedBox(width: 6),
      Flexible(
        child: Text(label, style: TextStyle(color: _muted, fontSize: 11)),
      ),
    ],
  );

  Widget _eventSummary() {
    if (events.isEmpty) {
      return _panel(
        child: _emptyState(
          'No attendance by event in this period',
          'Event participation and category comparisons will appear here.',
          Icons.event_busy_outlined,
        ),
      );
    }
    return _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sectionTitle(
            'Attendance by Event & Category',
            'Top participating events and civic program split.',
            Icons.bar_chart_rounded,
          ),
          const SizedBox(height: 18),
          LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 820;
              final eventList = _eventAttendanceBars();
              if (!wide) {
                return Column(
                  children: [
                    eventList,
                    const Divider(height: 30),
                    _categorySplit(),
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 3, child: eventList),
                  const SizedBox(width: 24),
                  SizedBox(
                    height: 240,
                    child: VerticalDivider(color: _line, width: 1),
                  ),
                  const SizedBox(width: 24),
                  Expanded(flex: 2, child: _categorySplit()),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _eventAttendanceBars() {
    final ranked = [...events]
      ..sort((a, b) => _int(b['attended']).compareTo(_int(a['attended'])));
    final topEvents = ranked.take(5).toList();
    final maximum = topEvents.fold<int>(
      1,
      (value, event) => math.max(value, _int(event['attended'])),
    );
    return Column(
      children: [
        for (final event in topEvents) ...[
          Row(
            children: [
              Expanded(
                child: Text(
                  '${event['event'] ?? 'Event'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: _ink,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                '${_int(event['attended'])} attendees',
                style: TextStyle(
                  color: _forest,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              minHeight: 10,
              value: _int(event['attended']) / maximum,
              backgroundColor: _chartTrack,
              color: _forest,
            ),
          ),
          const SizedBox(height: 17),
        ],
      ],
    );
  }

  Widget _categorySplit() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        'Event Category Split',
        style: TextStyle(
          color: _ink,
          fontWeight: FontWeight.w800,
          fontSize: 14,
        ),
      ),
      const SizedBox(height: 14),
      SizedBox(height: 210, child: _categoryChart()),
    ],
  );

  Widget _feedbackSection({
    required String title,
    required String subtitle,
    required IconData icon,
  }) {
    final distribution = _rows(report['rating_distribution']);
    final maxRatings = distribution.fold<int>(
      1,
      (value, row) => math.max(value, _int(row['count'])),
    );
    final averageRating = _rating(metrics['average_rating']);
    final ratingCount = _int(metrics['feedback_count']);
    final organizationAverageRating = _rating(
      metrics['organization_average_rating'],
    );
    final organizationRatingCount = _int(
      metrics['organization_feedback_count'],
    );
    return _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sectionTitle(title, subtitle, icon),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _feedbackRatingBadge('Event', averageRating, ratingCount),
                _feedbackRatingBadge(
                  'Organization',
                  organizationAverageRating,
                  organizationRatingCount,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              final distributionChart = Column(
                children: [
                  for (final row in distribution.reversed)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 48,
                            child: Text(
                              '${row['rating']} star',
                              style: TextStyle(color: _muted, fontSize: 11),
                            ),
                          ),
                          Expanded(
                            child: LinearProgressIndicator(
                              minHeight: 7,
                              value: _int(row['count']) / maxRatings,
                              backgroundColor: _chartTrack,
                              color: _gold,
                            ),
                          ),
                          SizedBox(
                            width: 42,
                            child: Text(
                              '${_int(row['count'])}',
                              textAlign: TextAlign.right,
                              style: TextStyle(color: _muted, fontSize: 11),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              );
              if (constraints.maxWidth < 760) {
                return Column(
                  children: [
                    Text(
                      '$averageRating / 5.0',
                      style: KaisaTypography.metric(
                        TextStyle(
                          color: _ink,
                          fontSize: 28,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text('Across $ratingCount verified reviews'),
                    const SizedBox(height: 12),
                    distributionChart,
                  ],
                );
              }
              return Row(
                children: [
                  SizedBox(
                    width: 220,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '$averageRating / 5.0',
                          style: KaisaTypography.metric(
                            TextStyle(
                              color: _ink,
                              fontSize: 30,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        Row(
                          children: List.generate(
                            5,
                            (index) => Icon(
                              index < _double(metrics['average_rating'])
                                  ? Icons.star
                                  : Icons.star_border,
                              color: _gold,
                              size: 18,
                            ),
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          'Across $ratingCount verified reviews',
                          style: TextStyle(color: _muted, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 28),
                  Expanded(child: distributionChart),
                ],
              );
            },
          ),
          const SizedBox(height: 16),
          const Divider(),
          if (orgId case final id?)
            OrgFeedbackReviews(
              key: ValueKey((
                id,
                _dateParam(fromDate),
                _dateParam(toDate),
                selectedEventId,
                report['generated_at'],
                canExport,
              )),
              client: db,
              organizationId: id,
              from: _dateParam(fromDate),
              to: _dateParam(toDate),
              eventId: selectedEventId,
              canShowNames: canExport,
            ),
        ],
      ),
    );
  }

  Widget _feedbackRatingBadge(String label, String rating, int count) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: _mintColor,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Text(
          '$label: $rating Avg · $count ${count == 1 ? 'rating' : 'ratings'}',
          style: TextStyle(
            color: _forest,
            fontWeight: FontWeight.w800,
            fontSize: 12,
          ),
        ),
      );

  Color get _mintColor =>
      _isDark ? _colors.primaryContainer : const Color(0xFFE7F7EC);

  Widget _attendanceSection() {
    if (!canExport) {
      return _panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _sectionTitle(
              'Verified Attendance & Participation Records',
              'Resident-level records are restricted to users with attendance export access.',
              Icons.lock_outline,
            ),
            const SizedBox(height: 12),
            Text(
              'Your current role can view aggregated reports but cannot see resident names or export attendance.',
              style: TextStyle(color: _muted),
            ),
          ],
        ),
      );
    }
    return _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 10,
            children: [
              _sectionTitle(
                'Verified Attendance & Participation Records',
                'Attendance verification, timestamps, status, and credited service hours for registered residents.',
                Icons.fact_check_outlined,
              ),
              _countPill(
                'Showing ${attendanceTotal == 0 ? 0 : page * _pageSize + 1}–${math.min((page + 1) * _pageSize, attendanceTotal)} of $attendanceTotal records',
              ),
              _attendanceStatusFilters(),
            ],
          ),
          const SizedBox(height: 16),
          if (attendanceError != null)
            _inlineError('Attendance records unavailable: $attendanceError'),
          if (attendanceLoading)
            const Padding(
              padding: EdgeInsets.all(22),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (attendanceError == null &&
              !attendanceRows.any(_matchesAttendanceSearch))
            _emptyState(
              'No attendance records match these filters',
              searchQuery.trim().isEmpty
                  ? 'Try another event or attendance status.'
                  : 'No matches on this page. Try another search or page.',
              Icons.people_outline,
            )
          else if (attendanceRows.isNotEmpty)
            _attendanceTable(),
          if (!attendanceLoading && attendanceError == null) _pagination(),
        ],
      ),
    );
  }

  Widget _attendanceTable() => LayoutBuilder(
    builder: (context, bounds) {
      final scale = math.max(
        1.0,
        MediaQuery.textScalerOf(context).scale(14) / 14,
      );
      final width = math.max(bounds.maxWidth, 940 * scale);
      final overflow = width > bounds.maxWidth;
      return Scrollbar(
        controller: _attendanceScroll,
        thumbVisibility: overflow,
        child: SingleChildScrollView(
          key: const ValueKey('attendance-table-scroll'),
          controller: _attendanceScroll,
          padding: EdgeInsets.only(bottom: overflow ? 8 : 0),
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: width,
            child: DataTable(
              key: const ValueKey('attendance-table'),
              horizontalMargin: 14,
              columnSpacing: 14,
              headingRowHeight: 52 * scale,
              dataRowMinHeight: 64,
              dataRowMaxHeight: double.infinity,
              headingRowColor: WidgetStatePropertyAll(
                Theme.of(context).colorScheme.surfaceContainerLow,
              ),
              columns: [
                const DataColumn(
                  label: Flexible(child: Text('Attendee Name')),
                  columnWidth: FlexColumnWidth(1.2),
                ),
                const DataColumn(
                  label: Flexible(child: Text('Event Name')),
                  columnWidth: FlexColumnWidth(1.55),
                ),
                const DataColumn(
                  label: Flexible(child: Text('Verification')),
                  columnWidth: FlexColumnWidth(1.05),
                ),
                const DataColumn(
                  label: Flexible(child: Text('Attendance Timestamp')),
                  columnWidth: FlexColumnWidth(1.45),
                ),
                const DataColumn(
                  label: Flexible(child: Text('Status')),
                  columnWidth: FlexColumnWidth(.8),
                ),
                const DataColumn(
                  label: Flexible(child: Text('Hours Credited')),
                  columnWidth: FlexColumnWidth(.75),
                ),
                DataColumn(
                  label: const Flexible(child: Text('Quick Action')),
                  columnWidth: FixedColumnWidth(252 * scale),
                ),
              ],
              rows: [
                for (final row in attendanceRows.where(
                  _matchesAttendanceSearch,
                ))
                  DataRow(
                    cells: [
                      DataCell(
                        Text(
                          '${row['name'] ?? 'Resident'}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      DataCell(Text('${row['event'] ?? 'Event'}')),
                      DataCell(
                        _statusChip('${row['verification'] ?? 'Pending'}'),
                      ),
                      DataCell(
                        Text(_formatDate(row['attendance_at'], withTime: true)),
                      ),
                      DataCell(_statusChip('${row['status'] ?? 'Registered'}')),
                      DataCell(Text(_decimal(row['hours_credited']))),
                      DataCell(
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'View attendance record',
                              onPressed: () => _showAttendanceRecord(row),
                              icon: const Icon(
                                Icons.visibility_outlined,
                                size: 20,
                              ),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton.icon(
                              onPressed: () => _exportAttendanceRowPdf(row),
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(108, 40),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                              ),
                              icon: const Icon(
                                Icons.picture_as_pdf_outlined,
                                size: 18,
                              ),
                              label: const Text('View PDF', softWrap: false),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );

  Widget _statusChip(String status) {
    final attended = status == 'Attended' || status == 'Attendance verified';
    final color = attended
        ? (_isDark ? _colors.primary : const Color(0xFF15803D))
        : (_isDark ? _colors.secondary : const Color(0xFF9A6700));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .1),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        status,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _attendanceStatusFilters() => Wrap(
    spacing: 8,
    runSpacing: 6,
    children: [
      for (final option in const [
        ('all', 'All Records'),
        ('attended', 'Attended'),
        ('registered', 'Registered Only'),
      ])
        ChoiceChip(
          label: Text(option.$2),
          selected: attendanceStatus == option.$1,
          onSelected: attendanceLoading
              ? null
              : (selected) {
                  if (selected) _setAttendanceStatus(option.$1);
                },
        ),
    ],
  );

  Widget _countPill(String text) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: _isDark ? _colors.surfaceContainerHigh : const Color(0xFFF0F3FF),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: _line),
    ),
    child: Text(
      text,
      style: TextStyle(
        color: _muted,
        fontSize: 11,
        fontWeight: FontWeight.w700,
      ),
    ),
  );

  void _setAttendanceStatus(String value) {
    setState(() {
      attendanceStatus = value;
      page = 0;
      attendanceLoading = true;
    });
    final token = ++request;
    _loadAttendance(token);
  }

  bool _matchesAttendanceSearch(Map<String, dynamic> row) {
    final query = searchQuery.trim().toLowerCase();
    return SearchQuery(
      query,
    ).matches([row['name'], row['event'], row['resident_id']]);
  }

  Future<void> _showAttendanceRecord(Map<String, dynamic> row) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('${row['name'] ?? 'Resident'}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Event: ${row['event'] ?? '—'}'),
            Text('Status: ${row['status'] ?? 'Registered'}'),
            Text(
              'Verification: ${row['verification'] ?? 'Pending attendance'}',
            ),
            Text(
              'Attendance: ${_formatDate(row['attendance_at'], withTime: true)}',
            ),
            Text('Hours credited: ${_decimal(row['hours_credited'])}'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _exportAttendanceRowPdf(Map<String, dynamic> row) async {
    try {
      final bytes = await KaisaPdfReport.build(
        category: 'Organization Administration',
        title: 'Attendance Record',
        preparedBy: KaisaPdfReport.preparedBy(
          Supabase.instance.client.auth.currentUser,
          KaisaOrgAdminAccessScope.maybeOf(context)?.isAdmin == false
              ? 'Organization Officer'
              : 'Organization Administrator',
        ),
        headings: const ['Field', 'Recorded value'],
        rows: [
          ['Resident', '${row['name'] ?? 'Unavailable'}'],
          ['Event', '${row['event'] ?? 'Unavailable'}'],
          ['Verification', '${row['verification'] ?? 'Unavailable'}'],
          [
            'Attendance time (PHT)',
            KaisaPdfReport.date(row['attendance_at'], withTime: true),
          ],
          ['Status', '${row['status'] ?? 'Unavailable'}'],
          [
            'Hours credited',
            row['hours_credited'] == null
                ? 'Unavailable'
                : _decimal(row['hours_credited']),
          ],
        ],
      );
      await Printing.layoutPdf(onLayout: (_) async => bytes);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Attendance PDF failed: $e')));
      }
    }
  }

  Widget _pagination() {
    final start = attendanceTotal == 0 ? 0 : page * _pageSize + 1;
    final end = math.min((page + 1) * _pageSize, attendanceTotal);
    final pageCount = (attendanceTotal / _pageSize).ceil();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Wrap(
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          Text(
            '$start–$end of $attendanceTotal',
            style: TextStyle(color: _muted, fontSize: 12),
          ),
          IconButton(
            tooltip: 'Previous page',
            onPressed: page == 0 ? null : () => _changePage(page - 1),
            icon: const Icon(Icons.chevron_left),
          ),
          Text('${page + 1} / ${math.max(1, pageCount)}'),
          IconButton(
            tooltip: 'Next page',
            onPressed: page + 1 >= pageCount
                ? null
                : () => _changePage(page + 1),
            icon: const Icon(Icons.chevron_right),
          ),
        ],
      ),
    );
  }

  void _changePage(int value) {
    setState(() {
      page = value;
      attendanceLoading = true;
    });
    final token = ++request;
    _loadAttendance(token);
  }

  Widget _inlineError(String message) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.errorContainer,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Text(message),
  );

  Widget _sectionTitle(String title, String subtitle, IconData icon) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, color: _forest),
      const SizedBox(width: 9),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: _ink,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              subtitle,
              style: TextStyle(color: _muted, fontSize: 12, height: 1.4),
            ),
          ],
        ),
      ),
    ],
  );

  Widget _panel({required Widget child}) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(KaisaResidentDesign.cardRadius),
      border: Border.all(color: _line),
    ),
    child: child,
  );

  Widget _emptyState(String title, String subtitle, IconData icon) => Container(
    constraints: const BoxConstraints(minHeight: 150),
    width: double.infinity,
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(icon, size: 27, color: Theme.of(context).colorScheme.primary),
        const SizedBox(height: 9),
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 4),
        Text(
          subtitle,
          textAlign: TextAlign.center,
          style: TextStyle(color: _muted, fontSize: 12, height: 1.4),
        ),
      ],
    ),
  );

  String _rating(Object? value) {
    final rating = _double(value);
    return rating == 0 ? '—' : rating.toStringAsFixed(1);
  }

  String _decimal(Object? value) {
    final number = _double(value);
    return number == number.roundToDouble()
        ? number.toInt().toString()
        : number.toStringAsFixed(1);
  }
}
