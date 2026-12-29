import '../../../core/widgets/action_reason.dart';
import 'dart:async';
import '../../../core/widgets/chart_details_dialog.dart';
import '../../../core/search/search_query.dart';
import 'dart:convert';

import 'package:file_saver/file_saver.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../../core/services/database_reconciler.dart';
import 'event_schedule_rules.dart';

import '../../resident/events/kaisa_events_repository.dart';
import '../../resident/widgets/kaisa_resident_design.dart';
import '../../../shared/organization/kaisa_organization_access.dart';
import '../invitations/kaisa_org_admin_gate.dart';
import '../widgets/kaisa_org_admin_page_style.dart';
import '../widgets/kaisa_org_admin_shell.dart';

enum _EventAction {
  details,
  roster,
  scan,
  edit,
  publish,
  cancel,
  acknowledge,
  requestReview,
}

class KaisaOrgEventsManagementPage extends StatefulWidget {
  const KaisaOrgEventsManagementPage({super.key, this.reconcile = true});
  final bool reconcile;

  @override
  State<KaisaOrgEventsManagementPage> createState() =>
      _KaisaOrgEventsManagementPageState();
}

class _KaisaOrgEventsManagementPageState
    extends State<KaisaOrgEventsManagementPage> {
  final _searchController = TextEditingController();
  List<Map<String, dynamic>> _events = [];
  bool _loading = true;
  bool _initialized = false;
  bool _canManage = false;
  bool _busy = false;
  String? _error;
  String? _organizationId;
  String? _filterDate;
  String? _eventId;
  String _search = '';
  String _status = 'All';
  String _sort = 'date';
  bool _exporting = false;
  bool _prioritizeAttention = false;
  DateTime? _selectedDay;

  KaisaOrgAdminAccessScope? get _access =>
      KaisaOrgAdminAccessScope.maybeOf(context);
  bool get _canScan =>
      _canManage ||
      (_access?.permissions.contains(KaisaOrgPermissionKeys.attendanceScan) ??
          false);
  bool get _canExport =>
      _canManage ||
      (_access?.permissions.contains(KaisaOrgPermissionKeys.reportsExport) ??
          false);
  DateTime _month = EventScheduleRules.manilaWallTime(DateTime.now());
  int _request = 0;
  DatabaseReconciler? _reconciler;

  SupabaseClient get _client => Supabase.instance.client;

  @override
  void dispose() {
    _reconciler?.dispose();
    _searchController.dispose();
    super.dispose();
  }

  DateTime? _date(Object? value) {
    final instant = DateTime.tryParse(value?.toString() ?? '');
    return instant == null ? null : EventScheduleRules.manilaWallTime(instant);
  }

  bool _needsAttention(Map<String, dynamic> event) {
    final warning = event['warning'];
    return _phase(event) == 'On Hold' &&
        warning is Map &&
        warning['acknowledged'] != true;
  }

  List<Map<String, dynamic>> get _attentionEvents {
    final events = _events.where(_needsAttention).toList();
    events.sort((a, b) {
      final da = DateTime.tryParse('${a['warning']?['deadline'] ?? ''}');
      final db = DateTime.tryParse('${b['warning']?['deadline'] ?? ''}');
      if (da == null && db != null) return 1;
      if (da != null && db == null) return -1;
      return (da ?? DateTime(9999)).compareTo(db ?? DateTime(9999));
    });
    return events;
  }

  String _phase(Map<String, dynamic> event) {
    final status = '${event['status'] ?? ''}'.toLowerCase();
    if (status == 'on_hold') return 'On Hold';
    if (status == 'draft') return 'Draft';
    if (status == 'cancelled' || status == 'canceled') return 'Cancelled';
    final start = _date(event['starts_at']);
    final end = _date(event['ends_at']);
    final now = EventScheduleRules.manilaWallTime(DateTime.now());
    if (start == null) return 'Unscheduled';
    if (end == null || !end.isAfter(start)) return 'Schedule incomplete';
    if (now.isBefore(start)) return 'Upcoming';
    return now.isBefore(end) ? 'Ongoing' : 'Completed';
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final query = GoRouterState.of(context).uri.queryParameters;
    final organizationId = query['organizationId'];
    final changed = !_initialized || _organizationId != organizationId;
    if (changed ||
        _filterDate != query['date'] ||
        _eventId != query['eventId']) {
      _filterDate = query['date'];
      _eventId = query['eventId'];
      final parsedDate = DateTime.tryParse(_filterDate ?? '');
      _selectedDay = parsedDate;
      if (parsedDate != null) {
        _month = DateTime(parsedDate.year, parsedDate.month);
      }
    }
    if (changed) {
      _initialized = true;
      _organizationId = organizationId;
      _events = [];
      _canManage = false;
      _reconciler?.dispose();
      if (widget.reconcile &&
          organizationId != null &&
          organizationId.isNotEmpty) {
        _reconciler = DatabaseReconciler(
          client: _client,
          tables: const {'kaisa_events': null},
          refresh: () async {
            if (!_loading && !_busy) await _load(background: true);
          },
          visible: () => mounted && ModalRoute.isCurrentOf(context) != false,
        );
      }
      _load();
    }
  }

  Future<void> _load({bool background = false}) async {
    final token = ++_request;
    final organizationId = _organizationId;
    if (!background) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      if (organizationId == null || organizationId.isEmpty) {
        throw StateError('No organization selected.');
      }
      final results = await Future.wait<dynamic>([
        _client.rpc(
          'kaisa_admin_event_schedule_v2',
          params: {'p_organization_id': organizationId},
        ),
        _client.rpc(
          'kaisa_admin_is_allowed',
          params: {'p_organization_id': organizationId},
        ),
      ]);
      if (!mounted || token != _request) return;
      final rows = results[0] as List;
      setState(() {
        _events = rows
            .map((row) => Map<String, dynamic>.from(row as Map))
            .toList();
        _canManage = results[1] == true;
        _error = null;
        _loading = false;
      });
      _setSidebarAttention(_attentionEvents.length);
    } catch (error) {
      if (!mounted || token != _request) return;
      setState(() {
        _events = [];
        _canManage = false;
        _error = error.toString();
        _loading = false;
      });
    }
  }

  void _setSidebarAttention(int count) {
    final shell = context.findAncestorStateOfType<KaisaOrgAdminShellState>();
    shell?.reportEventAttention(_organizationId ?? '', count);
  }

  bool _onDay(Map<String, dynamic> event, DateTime day) {
    final start = _date(event['starts_at']);
    if (start == null) return false;
    final end = _date(event['ends_at']);
    final first = DateUtils.dateOnly(start);
    final last = DateUtils.dateOnly(
      end != null && end.isAfter(start)
          ? end.subtract(const Duration(microseconds: 1))
          : start,
    );
    return !day.isBefore(first) &&
        !day.isAfter(last.isBefore(first) ? first : last);
  }

  void _moveMonth(int offset) {
    setState(() => _month = DateTime(_month.year, _month.month + offset));
  }

  String _stamp(Object? value) {
    final date = _date(value);
    if (date == null) return 'To be announced';
    return _pht(context, date);
  }

  String _wallStamp(DateTime date) {
    return '${MaterialLocalizations.of(context).formatMediumDate(date)} · '
        '${TimeOfDay.fromDateTime(date).format(context)}';
  }

  String _scheduleLabel(Map<String, dynamic> event) {
    final start = _date(event['starts_at']);
    final end = _date(event['ends_at']);
    if (start == null || end == null || !end.isAfter(start)) {
      return _stamp(event['starts_at']);
    }
    if (DateUtils.isSameDay(start, end)) {
      return '${_wallStamp(start)} \u2013 ${TimeOfDay.fromDateTime(end).format(context)}';
    }
    return '${_wallStamp(start)} \u2013 ${_wallStamp(end)}';
  }

  List<Map<String, dynamic>> get _visibleEvents => _filteredEvents();

  List<Map<String, dynamic>> _filteredEvents({bool applyRouteFilter = true}) {
    final selectedDate = _selectedDay;
    final results = _events.where((event) {
      final id = '${event['event_id'] ?? ''}';
      final matchesText = SearchQuery(_search).matches([
        event['title'],
        event['location'],
        event['assembly_venue'],
        event['category'],
        id,
      ]);
      return (!applyRouteFilter || _eventId == null || id == _eventId) &&
          (!applyRouteFilter ||
              selectedDate == null ||
              _onDay(event, selectedDate)) &&
          (_status == 'All' || _phase(event) == _status) &&
          matchesText;
    }).toList();

    results.sort((a, b) {
      final attentionOrder =
          (_prioritizeAttention && _needsAttention(a) ? 0 : 1).compareTo(
            _prioritizeAttention && _needsAttention(b) ? 0 : 1,
          );
      if (attentionOrder != 0) return attentionOrder;
      if (_sort == 'registrations') {
        final countA = int.tryParse('${a['registered'] ?? 0}') ?? 0;
        final countB = int.tryParse('${b['registered'] ?? 0}') ?? 0;
        final comparison = countB.compareTo(countA);
        if (comparison != 0) return comparison;
      }
      final startA = _date(a['starts_at']) ?? DateTime(9999);
      final startB = _date(b['starts_at']) ?? DateTime(9999);
      return startA.compareTo(startB);
    });
    return results;
  }

  Widget _surface(Widget child, {EdgeInsetsGeometry? padding}) =>
      KaisaOrgAdminPageSurface(
        padding: padding ?? const EdgeInsets.all(16),
        child: child,
      );

  Widget _metricCard(
    String title,
    String value,
    IconData icon,
    Color accent,
    String? detail,
  ) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      foregroundDecoration: BoxDecoration(
        border: Border(left: BorderSide(width: 4, color: accent)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: _surface(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      color: colors.onSurfaceVariant,
                      fontSize: 12,
                    ),
                  ),
                ),
                Icon(icon, size: 17, color: colors.onSurfaceVariant),
              ],
            ),
            const SizedBox(height: 9),
            Text(
              value,
              style: KaisaTypography.metric(
                TextStyle(
                  color: colors.onSurface,
                  fontSize: 27,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (detail != null) ...[
              const SizedBox(height: 4),
              Text(
                detail,
                style: TextStyle(color: colors.onSurfaceVariant, fontSize: 11),
              ),
            ],
          ],
        ),
      ),
    );
  }

  int _count(Map<String, dynamic> event, String field) =>
      int.tryParse('${event[field]}') ?? 0;

  Widget _summary() {
    final colors = Theme.of(context).colorScheme;
    final upcoming = _events
        .where((event) => _phase(event) == 'Upcoming')
        .length;
    final registered = _events.fold(
      0,
      (total, event) => total + _count(event, 'registered'),
    );
    final attended = _events.fold(
      0,
      (total, event) => total + _count(event, 'present'),
    );
    final ongoing = _events.where((event) => _phase(event) == 'Ongoing').length;
    final completedWithTracking = _events.where(
      (event) =>
          event['attendance_tracking'] == true && _phase(event) == 'Completed',
    );
    final expected = completedWithTracking.fold(
      0,
      (total, event) => total + _count(event, 'registered'),
    );
    final checkIns = completedWithTracking.fold(
      0,
      (total, event) => total + _count(event, 'present'),
    );
    final metrics = [
      (
        'Total events',
        '${_events.length}',
        Icons.event_outlined,
        colors.primary,
        null,
      ),
      (
        'Upcoming & ongoing',
        '${upcoming + ongoing}',
        Icons.upcoming_outlined,
        const Color(0xFFFDBC19),
        '$upcoming upcoming \u00b7 $ongoing ongoing',
      ),
      (
        'Total registrations',
        '$registered',
        Icons.people_outline,
        colors.primary,
        null,
      ),
      (
        'Attendance turnout',
        expected == 0 ? '\u2014' : '${(checkIns * 100 / expected).round()}%',
        Icons.fact_check_outlined,
        colors.primary,
        '$attended verified attendance records',
      ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 760 ? 4 : 2;
        const gap = 12.0;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final (label, value, icon, accent, detail) in metrics)
              SizedBox(
                width: (constraints.maxWidth - gap * (columns - 1)) / columns,
                child: _metricCard(label, value, icon, accent, detail),
              ),
          ],
        );
      },
    );
  }

  Widget _administrativeBanner() {
    final colors = Theme.of(context).colorScheme;
    final affected = _attentionEvents;
    final dark = Theme.of(context).brightness == Brightness.dark;
    String deadlineLabel(Object? value) {
      final deadline = _date(value);
      return deadline == null
          ? 'No deadline'
          : MaterialLocalizations.of(context).formatMediumDate(deadline);
    }

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Card(
        color: dark
            ? Color.alphaBlend(
                const Color(0xFF5A3B00).withValues(alpha: .28),
                colors.surface,
              )
            : const Color(0xFFFFF1CC),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 10,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 780),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(right: 10, top: 2),
                      child: Icon(
                        Icons.warning_amber_rounded,
                        color: Color(0xFFB45309),
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${affected.length} ${affected.length == 1 ? 'event requires' : 'events require'} administrative attention',
                            style: TextStyle(
                              color: dark
                                  ? colors.onSurface
                                  : const Color(0xFF5A3B00),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          for (final event in affected)
                            Text(
                              '${event['title'] ?? 'Event'} · ${event['warning']?['corrective_action'] ?? 'Corrective action required'} · Due ${deadlineLabel(event['warning']?['deadline'])}',
                              style: TextStyle(
                                color: event['warning']?['overdue'] == true
                                    ? colors.error
                                    : dark
                                    ? colors.onSurface
                                    : const Color(0xFF5A3B00),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              FilledButton.tonal(
                onPressed: _showAffectedEvents,
                child: const Text('View Affected Events'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showAffectedEvents() {
    final organizationId = _organizationId;
    if (organizationId == null) return;
    setState(() {
      _status = 'All';
      _prioritizeAttention = true;
      _searchController.clear();
      _search = '';
      _filterDate = null;
      _selectedDay = null;
      _eventId = null;
    });
    context.go(
      Uri(
        path: '/organization-admin/events',
        queryParameters: {'organizationId': organizationId},
      ).toString(),
    );
  }

  Widget _registrationBreakdown() {
    final colors = Theme.of(context).colorScheme;
    final phases = [
      ('Completed', colors.primary),
      ('Upcoming', const Color(0xFFFDBC19)),
      ('Ongoing', colors.tertiary),
      ('Draft', colors.outlineVariant),
      ('On Hold', colors.error),
      ('Cancelled', colors.error),
      ('Unscheduled', colors.secondary),
      ('Schedule incomplete', colors.secondary),
    ];
    final counts = [
      for (final (phase, color) in phases)
        (phase, color, _events.where((event) => _phase(event) == phase).length),
    ];
    final slices = counts.where((row) => row.$3 > 0).toList();
    void open(String phase) {
      final matched = _events.where((event) => _phase(event) == phase).toList();
      showChartDetails(
        context,
        title: '$phase events',
        subtitle:
            'Events in this organization with the selected schedule status.',
        rows: [
          for (final event in matched)
            (
              title: '${event['title'] ?? 'Event'}',
              value: phase,
              subtitle: _scheduleLabel(event),
            ),
        ],
        onOpen: (index) => _showEventDetails(matched[index]),
        icon: Icons.event_outlined,
      );
    }

    final top =
        _events
            .where(
              (event) =>
                  event['registration_mode'] != 'none' &&
                  _count(event, 'registered') > 0 &&
                  _count(event, 'capacity') > 0,
            )
            .toList()
          ..sort(
            (a, b) =>
                _count(b, 'registered').compareTo(_count(a, 'registered')),
          );
    return _surface(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Event status & registration breakdown',
            style: KaisaTypography.heading(
              Theme.of(context).textTheme.titleMedium!,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            '${_events.length} organization events',
            style: TextStyle(color: colors.onSurfaceVariant),
          ),
          const SizedBox(height: 12),
          if (_events.isNotEmpty) ...[
            Wrap(
              spacing: 16,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 112,
                  height: 112,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      PieChart(
                        PieChartData(
                          sectionsSpace: 2,
                          centerSpaceRadius: 30,
                          pieTouchData: PieTouchData(
                            touchCallback: (event, response) {
                              final index =
                                  response?.touchedSection?.touchedSectionIndex;
                              if (event is FlTapUpEvent &&
                                  index != null &&
                                  index >= 0 &&
                                  index < slices.length) {
                                open(slices[index].$1);
                              }
                            },
                          ),
                          sections: [
                            for (final (_, color, count) in counts)
                              if (count > 0)
                                PieChartSectionData(
                                  value: count.toDouble(),
                                  color: color,
                                  radius: 22,
                                  showTitle: false,
                                ),
                          ],
                        ),
                      ),
                      Text(
                        '${_events.length}',
                        style: KaisaTypography.metric(
                          Theme.of(context).textTheme.titleLarge!,
                        ),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (phase, color, count) in counts)
                      if (count > 0)
                        chartDrilldown(
                          onTap: () => open(phase),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.circle, size: 9, color: color),
                                const SizedBox(width: 8),
                                Text('$phase ($count)'),
                              ],
                            ),
                          ),
                        ),
                  ],
                ),
              ],
            ),
            const Divider(height: 24),
          ],
          Text(
            'Top events by registration',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          if (top.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('No online registrations yet.'),
            ),
          for (final event in top.take(3)) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${event['title']}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${_count(event, 'registered')} / ${_count(event, 'capacity')}',
                ),
              ],
            ),
            const SizedBox(height: 5),
            LinearProgressIndicator(
              value: (_count(event, 'registered') / _count(event, 'capacity'))
                  .clamp(0, 1)
                  .toDouble(),
              borderRadius: BorderRadius.circular(8),
            ),
          ],
        ],
      ),
    );
  }

  Widget _calendarPanel() {
    final colors = Theme.of(context).colorScheme;
    final first = DateTime(_month.year, _month.month);
    final monthLabel = MaterialLocalizations.of(context).formatMonthYear(first);
    final daysInMonth = DateUtils.getDaysInMonth(_month.year, _month.month);
    final leadingDays = first.weekday % 7;
    final weeks = (leadingDays + daysInMonth + 6) ~/ 7;
    final today = DateUtils.dateOnly(
      EventScheduleRules.manilaWallTime(DateTime.now()),
    );
    final events = _filteredEvents(applyRouteFilter: false);
    return _surface(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Event calendar \u2014 $monthLabel',
                      style: KaisaTypography.heading(
                        TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: colors.onSurface,
                        ),
                      ),
                    ),
                    Text(
                      'Scheduled barangay and city-wide civic activities',
                      style: KaisaTypography.body(
                        TextStyle(fontSize: 14, color: colors.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              for (final (step, label, icon) in const [
                (-1, 'Previous month', Icons.chevron_left),
                (1, 'Next month', Icons.chevron_right),
              ]) ...[
                IconButton.outlined(
                  tooltip: label,
                  onPressed: () => _moveMonth(step),
                  visualDensity: VisualDensity.compact,
                  style: IconButton.styleFrom(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(6),
                    ),
                    side: BorderSide(color: colors.outlineVariant),
                  ),
                  icon: Icon(icon, size: 18),
                ),
                if (step == -1) const SizedBox(width: 4),
              ],
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              for (final weekday in const [
                'Sun',
                'Mon',
                'Tue',
                'Wed',
                'Thu',
                'Fri',
                'Sat',
              ])
                Expanded(
                  child: Center(
                    child: Text(
                      weekday,
                      style: KaisaTypography.body(
                        TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 392;
              return Column(
                children: [
                  for (var week = 0; week < weeks; week++)
                    Row(
                      children: [
                        for (var weekday = 0; weekday < 7; weekday++)
                          Expanded(
                            child: _calendarDay(
                              week * 7 + weekday - leadingDays + 1,
                              daysInMonth,
                              today,
                              events,
                              compact: compact,
                            ),
                          ),
                      ],
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _calendarDay(
    int dayNumber,
    int daysInMonth,
    DateTime today,
    List<Map<String, dynamic>> events, {
    required bool compact,
  }) {
    final colors = Theme.of(context).colorScheme;
    final height = compact ? 44.0 : 63.0;
    final radius = BorderRadius.circular(6);
    const margin = EdgeInsets.all(2);
    if (dayNumber < 1 || dayNumber > daysInMonth) {
      return Padding(
        padding: margin,
        child: SizedBox(
          height: height,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surfaceContainerLow,
              borderRadius: radius,
            ),
          ),
        ),
      );
    }
    final day = DateTime(_month.year, _month.month, dayNumber);
    final matches = events.where((event) => _onDay(event, day)).toList();
    final hasEvents = matches.isNotEmpty;
    final isToday = DateUtils.isSameDay(today, day);
    final selected = DateUtils.isSameDay(day, _selectedDay);
    final isOngoing =
        hasEvents && matches.any((event) => _phase(event) == 'Ongoing');
    final held = matches.any((event) => _phase(event) == 'On Hold');
    final cancelled = matches.any((event) => _phase(event) == 'Cancelled');
    final accent = cancelled
        ? colors.error
        : held
        ? const Color(0xFFF59E0B)
        : isOngoing
        ? const Color(0xFFFDBC19)
        : colors.primary;
    final badgeTextColor = isOngoing
        ? const Color(0xFF362600)
        : colors.onPrimary;
    final label = MaterialLocalizations.of(context).formatFullDate(day);

    return Padding(
      padding: margin,
      child: Builder(
        builder: (cellContext) => Tooltip(
          message: [
            label,
            '${matches.length} scheduled',
            if (held) 'On Hold',
            if (cancelled) 'Cancelled',
          ].join(' · '),
          child: Material(
            key: ValueKey(day),
            shape: RoundedRectangleBorder(
              borderRadius: radius,
              side: BorderSide(
                color: selected || isToday
                    ? colors.primary
                    : hasEvents
                    ? accent
                    : colors.outlineVariant,
                width: selected ? 2 : 1,
              ),
            ),
            color: selected
                ? colors.primaryContainer
                : hasEvents
                ? Color.alphaBlend(
                    accent.withValues(alpha: .10),
                    colors.surface,
                  )
                : colors.surface,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => setState(() {
                _selectedDay = day;
                _eventId = null;
              }),
              child: SizedBox(
                height: height,
                child: Padding(
                  padding: EdgeInsets.all(compact ? 4 : 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '$dayNumber',
                              style: KaisaTypography.data(
                                TextStyle(
                                  fontSize: compact ? 10 : 11,
                                  height: 1.15,
                                  color: colors.onSurface,
                                  fontWeight: hasEvents || isToday
                                      ? FontWeight.w700
                                      : FontWeight.w400,
                                ),
                              ),
                            ),
                          ),
                          if (selected)
                            Icon(Icons.circle, size: 6, color: colors.primary),
                        ],
                      ),
                      if (hasEvents)
                        if (compact)
                          Icon(Icons.circle, size: 5, color: accent)
                        else
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: accent,
                              borderRadius: BorderRadius.circular(3),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 2,
                              ),
                              child: Text(
                                matches.length == 1
                                    ? '${matches.first['title']}'
                                    : '${matches.length} events',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: KaisaTypography.body(
                                  TextStyle(
                                    fontSize: 10,
                                    height: 1.15,
                                    fontWeight: FontWeight.w700,
                                    color: badgeTextColor,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      if (held || cancelled)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (held)
                              const Icon(
                                Icons.circle,
                                size: 6,
                                color: Color(0xFFF59E0B),
                              ),
                            if (held && cancelled) const SizedBox(width: 3),
                            if (cancelled)
                              Icon(Icons.circle, size: 6, color: colors.error),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showDaySchedule(
    DateTime day,
    List<Map<String, dynamic>> matches,
  ) async {
    final result = await showDialog<(_EventAction, Map<String, dynamic>)>(
      context: context,
      builder: (dialogContext) => _EventDialog(
        title: MaterialLocalizations.of(context).formatFullDate(day),
        subtitle:
            '${matches.length} scheduled ${matches.length == 1 ? 'event' : 'events'}',
        width: 760,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final event in matches)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _eventCard(
                  event,
                  compact: true,
                  onAction: (action) {
                    Navigator.pop(dialogContext, (action, event));
                  },
                ),
              ),
          ],
        ),
        actions: [
          if (_canManage && !_busy && _canScheduleOn(day))
            OutlinedButton.icon(
              onPressed: () => Navigator.pop(dialogContext, (
                _EventAction.edit,
                const <String, dynamic>{},
              )),
              icon: const Icon(Icons.add),
              label: const Text('Add event'),
            ),
          if (_canExport)
            OutlinedButton.icon(
              onPressed: () => _exportSchedule(
                matches,
                'KAISA_day_schedule_${day.toIso8601String().split('T').first}',
              ),
              icon: const Icon(Icons.file_download_outlined),
              label: const Text('Export day sheet'),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
        ],
      ),
    );
    if (result == null || !mounted) return;
    final (action, event) = result;
    if (event.isEmpty) {
      await _editEvent(onDay: day);
    } else {
      await _runEventAction(action, event);
    }
  }

  bool _eventCanScan(Map<String, dynamic> event) =>
      _canScan &&
      event['attendance_tracking'] == true &&
      event['status'] == 'published';

  void _openScanner([Map<String, dynamic>? event]) {
    final organizationId = _organizationId;
    if (!_canScan || organizationId == null) return;
    final eventId = event?['event_id']?.toString();
    context.go(
      Uri(
        path: '/organization-admin/attendance',
        queryParameters: {
          'organizationId': organizationId,
          'eventId': ?eventId,
        },
      ).toString(),
    );
  }

  bool _canPublish(Map<String, dynamic> event) =>
      _canManage &&
      event['status'] == 'draft' &&
      (_date(
            event['starts_at'],
          )?.isAfter(EventScheduleRules.manilaWallTime(DateTime.now())) ??
          false);

  Future<void> _runEventAction(
    _EventAction action,
    Map<String, dynamic> event,
  ) async {
    switch (action) {
      case _EventAction.details:
        await _showEventDetails(event);
      case _EventAction.roster:
        await _showRoster(event);
      case _EventAction.scan:
        if (_eventCanScan(event)) _openScanner(event);
      case _EventAction.edit:
        await _editEvent(original: event);
      case _EventAction.publish:
        await _editEvent(original: event, review: true);
      case _EventAction.cancel:
        await _cancelEvent(event);
      case _EventAction.acknowledge:
        await _respondToHold(event, 'acknowledge');
      case _EventAction.requestReview:
        await _respondToHold(event, 'request_review');
    }
  }

  Future<void> _exportSchedule(
    List<Map<String, dynamic>> events,
    String filename,
  ) async {
    if (!_canExport || _exporting || events.isEmpty) return;
    setState(() => _exporting = true);
    try {
      String csvCell(Object? value) {
        final text = value?.toString() ?? '';
        final safe = RegExp(r'^[\s]*[=+\-@]').hasMatch(text) ? "'$text" : text;
        return '"${safe.replaceAll('"', '""')}"';
      }

      final csv = [
        [
          'Event',
          'Status',
          'Starts (UTC)',
          'Ends (UTC)',
          'Venue',
          'Registered',
          'Attendance',
        ],
        for (final event in events)
          [
            event['title'],
            _phase(event),
            event['starts_at'],
            event['ends_at'],
            event['location'],
            _count(event, 'registered'),
            _count(event, 'present'),
          ],
      ].map((row) => row.map(csvCell).join(',')).join('\r\n');
      await FileSaver.instance.saveFile(
        name: filename,
        bytes: utf8.encode('\uFEFF$csv'),
        fileExtension: 'csv',
        mimeType: MimeType.csv,
      );
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Schedule exported.')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not export the schedule.')),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Widget _eventCard(
    Map<String, dynamic> event, {
    bool compact = false,
    ValueChanged<_EventAction>? onAction,
  }) {
    final colors = Theme.of(context).colorScheme;
    final phase = _phase(event);
    final registered = _count(event, 'registered');
    final capacity = _count(event, 'capacity');
    final acceptsRegistration =
        event['registration_mode'] == 'instant' && capacity > 0;
    final draft = event['status'] == 'draft';
    void act(_EventAction action) {
      if (onAction != null) {
        onAction(action);
      } else {
        _runEventAction(action, event);
      }
    }

    return _surface(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!compact) ...[
            Stack(
              children: [
                _EventCover(
                  path: event['cover_image_path']?.toString(),
                  height: 155,
                ),
                Positioned(
                  left: 10,
                  top: 10,
                  right: 10,
                  child: Align(
                    alignment: AlignmentDirectional.topStart,
                    child: _EventStatusBadge(
                      phase: phase,
                      category: event['category']?.toString(),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
          ],
          if (compact) ...[
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: _EventStatusBadge(
                phase: phase,
                category: event['category']?.toString(),
              ),
            ),
            const SizedBox(height: 8),
          ],
          if (phase == 'On Hold') ...[
            _HoldWarning(event: event),
            if (_canManage)
              Wrap(children: _holdActions(event, _busy ? null : act)),
          ],
          if (phase == 'Cancelled') _CancellationNotice(event: event),
          Text(
            '${event['title'] ?? ''}'.trim().isEmpty
                ? 'Untitled draft'
                : event['title'].toString(),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: KaisaTypography.heading(
              TextStyle(
                color: colors.onSurface,
                fontSize: 19,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(height: 10),
          _eventMetadata(Icons.schedule_outlined, _scheduleLabel(event)),
          const SizedBox(height: 6),
          _eventMetadata(
            Icons.place_outlined,
            '${event['location'] ?? 'Venue to be announced'}',
          ),
          if (compact &&
              '${event['contact_name'] ?? ''}'.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            _eventMetadata(Icons.person_outline, '${event['contact_name']}'),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 14,
            runSpacing: 5,
            children: [
              Text(
                acceptsRegistration
                    ? '$registered / $capacity registered'
                    : event['registration_mode'] == 'none'
                    ? 'No registration required'
                    : 'Registration incomplete',
              ),
              if (event['attendance_tracking'] == true)
                Text(
                  '${_count(event, 'present')} present',
                  style: TextStyle(
                    color: colors.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
          if (acceptsRegistration) ...[
            const SizedBox(height: 6),
            LinearProgressIndicator(
              value: (registered / capacity).clamp(0, 1).toDouble(),
              borderRadius: BorderRadius.circular(8),
            ),
          ],
          const Divider(height: 22),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              OutlinedButton(
                onPressed: () => act(_EventAction.details),
                child: const Text('Details'),
              ),
              if (_canManage &&
                  !draft &&
                  event['standalone_draft'] != true &&
                  event['registration_mode'] != 'none')
                TextButton(
                  onPressed: () => act(_EventAction.roster),
                  child: const Text('View roster'),
                ),
              if (_eventCanScan(event))
                TextButton.icon(
                  onPressed: () => act(_EventAction.scan),
                  icon: const Icon(Icons.qr_code_scanner, size: 16),
                  label: const Text('QR scanner'),
                ),
              if (_canManage && (draft || phase == 'On Hold'))
                TextButton(
                  onPressed: _busy ? null : () => act(_EventAction.edit),
                  child: Text(draft ? 'Edit draft' : 'Edit Event'),
                ),
              if (_canPublish(event))
                FilledButton.tonal(
                  onPressed: _busy ? null : () => act(_EventAction.publish),
                  child: const Text('Publish'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _respondToHold(Map<String, dynamic> event, String action) async {
    if (_busy || !_canManage) return;
    setState(() => _busy = true);
    try {
      await _client.rpc(
        'kaisa_event_decision',
        params: {
          'p_event': event['event_id'],
          'p_organization': _organizationId,
          'p_action': action,
        },
      );
      if (mounted) await _load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not confirm the response. Refresh the event.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _eventMetadata(IconData icon, String text) => Row(
    children: [
      Icon(icon, size: 16, color: Theme.of(context).colorScheme.primary),
      const SizedBox(width: 7),
      Expanded(
        child: Text(
          text,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
    ],
  );

  bool _canScheduleOn(DateTime day) =>
      EventScheduleRules.canScheduleOn(day, DateTime.now());

  Future<void> _editEvent({
    Map<String, dynamic>? original,
    DateTime? onDay,
    bool review = false,
  }) async {
    if (!_canManage || _busy) return;
    final organizationId = _organizationId;
    if (organizationId == null) return;
    DateTime? serverNow;
    try {
      final response = await _client.rpc('kaisa_event_scheduling_clock');
      serverNow = DateTime.tryParse('$response');
    } catch (_) {
      // The server save still validates once the scheduling migration is live.
    }
    if (!mounted || organizationId != _organizationId || _busy) return;
    if (original == null &&
        onDay != null &&
        !EventScheduleRules.canScheduleOn(onDay, serverNow ?? DateTime.now())) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text(EventScheduleRules.advanceMessage)),
      );
      return;
    }
    String? writtenId;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _EventComposer(
        organizationId: organizationId,
        original: original,
        onDay: onDay,
        serverNow: serverNow,
        review: review,
        onSave: (draft) => _saveEvent(
          organizationId,
          original,
          draft,
          onWritten: (id) => writtenId = id,
        ),
      ),
    );
    if (mounted &&
        (saved == true || writtenId != null) &&
        organizationId == _organizationId) {
      await _load();
    }
  }

  Future<void> _saveEvent(
    String organizationId,
    Map<String, dynamic>? original,
    _EventDraft draft, {
    required ValueChanged<String> onWritten,
  }) async {
    if (organizationId != _organizationId) {
      throw StateError('Organization changed');
    }
    final held = original?['status'] == 'on_hold';
    String? uploadedPath;
    String? cleanupWarning;
    final originalPath = original?['cover_image_path']?.toString();
    String? newPath = draft.removeCoverImage ? null : originalPath;
    final payload = Map<String, dynamic>.from(draft.payload);

    try {
      if (draft.imageBytes != null &&
          draft.imageExtension != null &&
          draft.imageMimeType != null) {
        uploadedPath = '$organizationId/${Uuid().v4()}.${draft.imageExtension}';
        await _client.storage
            .from('kaisa-event-covers')
            .uploadBinary(
              uploadedPath,
              draft.imageBytes!,
              fileOptions: FileOptions(
                contentType: draft.imageMimeType,
                upsert: false,
              ),
            );
        newPath = uploadedPath;
      }

      payload['cover_image_path'] = newPath;
      final savedId = await _client.rpc<String>(
        held ? 'kaisa_admin_save_event_v2' : 'kaisa_admin_write_event_draft',
        params: {
          'p_organization_id': organizationId,
          'p_event_id': original?['event_id'],
          'p_event': payload,
          if (!held) 'p_publish': draft.publish,
        },
      );

      onWritten(savedId);
      if (!held) {
        await _confirmEventWrite(
          organizationId,
          savedId,
          payload,
          draft.publish,
        );
      }
      if (originalPath != null &&
          originalPath != newPath &&
          (held || draft.publish || original?['standalone_draft'] == true)) {
        try {
          await _client.storage.from('kaisa-event-covers').remove([
            originalPath,
          ]);
        } catch (_) {
          cleanupWarning =
              'The event was saved, but the previous photo could not be removed.';
        }
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            cleanupWarning ??
                (original?['status'] == 'on_hold'
                    ? 'Changes saved. Event remains on hold.'
                    : draft.publish
                    ? 'Event published.'
                    : 'Event draft saved.'),
          ),
        ),
      );
    } catch (error) {
      if (uploadedPath != null && error is PostgrestException) {
        try {
          await _client.storage.from('kaisa-event-covers').remove([
            uploadedPath,
          ]);
        } catch (cleanupError) {
          debugPrint('Event photo cleanup failed: $cleanupError');
        }
      }
      rethrow;
    }
  }

  Future<void> _confirmEventWrite(
    String organizationId,
    String savedId,
    Map<String, dynamic> payload,
    bool publish,
  ) async {
    try {
      final rows = await _client.rpc<List>(
        'kaisa_admin_event_schedule_v2',
        params: {'p_organization_id': organizationId},
      );
      final row = rows.whereType<Map>().singleWhere(
        (item) => item['event_id'] == savedId,
      );
      if (row['status'] != (publish ? 'published' : 'draft')) {
        throw const _EventWriteUnconfirmed();
      }
      if (!publish) {
        for (final entry in payload.entries) {
          final stored = row[entry.key];
          final submitted = entry.value;
          if (submitted is List && stored is List) {
            if (stored.length != submitted.length ||
                !List.generate(
                  stored.length,
                  (i) => mapEquals(stored[i] as Map, submitted[i] as Map),
                ).every((matches) => matches)) {
              throw const _EventWriteUnconfirmed();
            }
          } else if (!row.containsKey(entry.key) || stored != submitted) {
            throw const _EventWriteUnconfirmed();
          }
        }
      }
    } catch (_) {
      throw const _EventWriteUnconfirmed();
    }
  }

  Future<void> _showEventDetails(Map<String, dynamic> event) async {
    final action = await showDialog<_EventAction>(
      context: context,
      builder: (_) => _EventDetails(
        event: event,
        phase: _phase(event),
        starts: _stamp(event['starts_at']),
        ends: _stamp(event['ends_at']),
        registrationOpens: event['open_immediately'] == true
            ? 'Immediately upon publication'
            : _stamp(event['registration_opens_at']),
        registrationCloses: _stamp(event['registration_closes_at']),
        canManage: _canManage,
        canPublish: _canPublish(event),
        canScan: _eventCanScan(event),
      ),
    );
    if (mounted && action != null) await _runEventAction(action, event);
  }

  Future<void> _showRoster(Map<String, dynamic> event) async {
    final organizationId = _organizationId;
    final eventId = event['event_id']?.toString();
    if (!_canManage || organizationId == null || eventId == null) return;
    await showDialog<void>(
      context: context,
      builder: (_) => _EventRoster(
        event: event,
        formatDate: _stamp,
        load: () async {
          final rows = await _client.rpc(
            'kaisa_admin_event_registrations',
            params: {
              'p_organization_id': organizationId,
              'p_event_id': eventId,
            },
          );
          return (rows as List)
              .map((row) => Map<String, dynamic>.from(row as Map))
              .toList();
        },
      ),
    );
  }

  Future<void> _cancelEvent(Map<String, dynamic> event) async {
    final organizationId = _organizationId;
    final eventId = event['event_id']?.toString();
    if (!_canManage || organizationId == null || eventId == null || _busy) {
      return;
    }
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => const _CancelEventDialog(),
    );
    if (reason == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await _client.rpc(
        event['standalone_draft'] == true
            ? 'kaisa_admin_cancel_event_draft'
            : 'kaisa_admin_cancel_event',
        params: {
          'p_organization_id': organizationId,
          'p_event_id': eventId,
          'p_reason': reason,
        },
      );
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Event cancelled.')));
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not cancel event. Check its current status and try again.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _fixedFilters() {
    const statuses = [
      'All',
      'Upcoming',
      'Ongoing',
      'Completed',
      'Draft',
      'On Hold',
      'Cancelled',
    ];
    return _surface(
      LayoutBuilder(
        builder: (context, constraints) {
          return Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: constraints.maxWidth < 680 ? constraints.maxWidth : 280,
                child: TextField(
                  controller: _searchController,
                  onChanged: (value) => setState(() => _search = value.trim()),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    hintText: 'Search events or venues',
                    suffixIcon: _search.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear search',
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _search = '');
                            },
                            icon: const Icon(Icons.close),
                          ),
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              DropdownButton<String>(
                value: _status,
                icon: const Icon(Icons.expand_more),
                underline: const SizedBox.shrink(),
                items: [
                  for (final status in statuses)
                    DropdownMenuItem(
                      value: status,
                      child: Text(status == 'All' ? 'All statuses' : status),
                    ),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _status = value);
                },
              ),
              DropdownButton<String>(
                value: _sort,
                underline: const SizedBox.shrink(),
                items: const [
                  DropdownMenuItem(value: 'date', child: Text('Soonest first')),
                  DropdownMenuItem(
                    value: 'registrations',
                    child: Text('Most registered'),
                  ),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _sort = value);
                },
              ),
            ],
          );
        },
      ),
      padding: const EdgeInsets.all(12),
    );
  }

  Widget _content() {
    final visible = _visibleEvents;
    final colors = Theme.of(context).colorScheme;
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: _surface(
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 32),
              const SizedBox(height: 8),
              Text('Could not load events: $_error'),
              TextButton(onPressed: _load, child: const Text('Retry')),
            ],
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.only(top: 4, bottom: 32),
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final desktop = constraints.maxWidth >= 750;
            return Column(
              children: [
                _summary(),
                const SizedBox(height: 16),
                if (desktop)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 6, child: _calendarPanel()),
                      const SizedBox(width: 16),
                      Expanded(flex: 4, child: _registrationBreakdown()),
                    ],
                  )
                else
                  _calendarPanel(),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: Text(
                _selectedDay == null
                    ? 'Events (${visible.length})'
                    : '${MaterialLocalizations.of(context).formatFullDate(_selectedDay!)} (${visible.length})',
                style: KaisaTypography.heading(
                  TextStyle(
                    color: colors.onSurface,
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            if (_selectedDay != null || _eventId != null)
              TextButton(
                onPressed: () {
                  final hasRouteFilter =
                      _filterDate != null || _eventId != null;
                  setState(() {
                    _selectedDay = null;
                    _eventId = null;
                  });
                  final id = _organizationId;
                  if (id != null && hasRouteFilter) {
                    context.go(
                      Uri(
                        path: GoRouterState.of(context).uri.path,
                        queryParameters: {'organizationId': id},
                      ).toString(),
                    );
                  }
                },
                child: Text(
                  _selectedDay != null
                      ? 'Clear Date Filter'
                      : 'Clear route filter',
                ),
              ),
          ],
        ),
        if (_selectedDay case final day?)
          Wrap(
            spacing: 8,
            children: [
              if (visible.isNotEmpty)
                OutlinedButton.icon(
                  onPressed: () => _showDaySchedule(day, visible),
                  icon: const Icon(Icons.visibility_outlined),
                  label: const Text('View day schedule'),
                ),
              if (_canManage && !_busy && _canScheduleOn(day))
                FilledButton.icon(
                  onPressed: () => _editEvent(onDay: day),
                  icon: const Icon(Icons.add),
                  label: Text(
                    'Add event on ${MaterialLocalizations.of(context).formatShortMonthDay(day)}',
                  ),
                ),
            ],
          ),
        if (visible.isEmpty)
          _surface(
            ListTile(
              leading: Icon(Icons.event_busy_outlined, color: colors.primary),
              title: Text(
                _selectedDay == null
                    ? 'No events match these filters.'
                    : 'No events scheduled for this date.',
              ),
              subtitle: const Text('Try another search or status.'),
            ),
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth >= 680 ? 2 : 1;
              const gap = 14.0;
              final cardWidth =
                  (constraints.maxWidth - gap * (columns - 1)) / columns;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final event in visible)
                    SizedBox(width: cardWidth, child: _eventCard(event)),
                ],
              );
            },
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: KaisaTypography.homeTheme(context),
    child: DefaultTextStyle.merge(
      style: KaisaTypography.body(
        TextStyle(color: Theme.of(context).colorScheme.onSurface, fontSize: 14),
      ),
      child: Material(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final pagePadding = KaisaResidentDesign.pagePadding(
                constraints.maxWidth,
              );
              return Padding(
                padding: EdgeInsets.fromLTRB(pagePadding, 12, pagePadding, 0),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1400),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        KaisaOrgAdminPageHeader(
                          section: 'Community Operations',
                          title: 'Events Management',
                          subtitle:
                              'Plan, publish, and manage community activities across Cavite City.',
                          trailing: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 360),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              alignment: WrapAlignment.end,
                              children: [
                                IconButton(
                                  tooltip: 'Refresh events',
                                  onPressed: _loading ? null : _load,
                                  icon: const Icon(Icons.refresh),
                                ),
                                if (_canExport)
                                  OutlinedButton.icon(
                                    onPressed:
                                        _loading ||
                                            _exporting ||
                                            _visibleEvents.isEmpty
                                        ? null
                                        : () => _exportSchedule(
                                            _visibleEvents,
                                            'KAISA_event_schedule',
                                          ),
                                    icon: const Icon(
                                      Icons.file_download_outlined,
                                    ),
                                    label: const Text('Export schedule'),
                                  ),
                                if (_canScan)
                                  OutlinedButton.icon(
                                    onPressed: () => _openScanner(),
                                    icon: const Icon(Icons.qr_code_scanner),
                                    label: const Text('QR attendance'),
                                  ),
                                if (_canManage)
                                  FilledButton.icon(
                                    onPressed: _busy
                                        ? null
                                        : () => _editEvent(),
                                    icon: const Icon(Icons.add),
                                    label: const Text('Create event'),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        _fixedFilters(),
                        if (_attentionEvents.isNotEmpty)
                          _administrativeBanner(),
                        const SizedBox(height: 8),
                        Expanded(child: _content()),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    ),
  );
}

class _EventWriteUnconfirmed implements Exception {
  const _EventWriteUnconfirmed();
}

class _EventDraft {
  const _EventDraft({
    required this.payload,
    required this.publish,
    required this.removeCoverImage,
    this.imageBytes,
    this.imageExtension,
    this.imageMimeType,
  });

  final Map<String, dynamic> payload;
  final bool publish;
  final bool removeCoverImage;
  final Uint8List? imageBytes;
  final String? imageExtension;
  final String? imageMimeType;
}

class _RegistrationFieldDraft {
  _RegistrationFieldDraft({
    required this.id,
    required this.label,
    required this.type,
    required this.required,
  });

  factory _RegistrationFieldDraft.fromJson(Map<String, dynamic> json) =>
      _RegistrationFieldDraft(
        id: '${json['id']}',
        label: '${json['label'] ?? ''}',
        type: '${json['type'] ?? 'short_text'}',
        required: json['required'] == true,
      );

  final String id;
  final String label;
  final String type;
  final bool required;

  Map<String, dynamic> toJson() => {
    'id': id,
    'label': label,
    'type': type,
    'required': required,
  };
}

class _EventComposer extends StatefulWidget {
  const _EventComposer({
    required this.organizationId,
    this.original,
    this.onDay,
    this.serverNow,
    required this.onSave,
    required this.review,
  });
  final Future<void> Function(_EventDraft) onSave;
  final bool review;
  final String organizationId;
  final Map<String, dynamic>? original;
  final DateTime? onDay;
  final DateTime? serverNow;

  @override
  State<_EventComposer> createState() => _EventComposerState();
}

class _EventComposerState extends State<_EventComposer> {
  final _formKey = GlobalKey<FormState>();
  final _warningKey = GlobalKey();
  final Map<String, TextEditingController> _fields = {};
  final List<_RegistrationFieldDraft> _registrationFields = [];
  final List<String> _steps = [
    'Event information',
    'Schedule and venue',
    'Registration form',
    'Photo and attendance',
    'Review and publish',
  ];
  final List<String> _stepDescriptions = [
    'Share what the event is about and who residents can contact.',
    'Set the event time and venue details.',
    'Choose who can register and what information to collect.',
    'Add a cover image and configure day-of attendance.',
    'Check the complete listing before saving or publishing.',
  ];

  late int _step = widget.review ? 4 : 0;
  bool _saving = false;
  bool _unconfirmed = false;
  late bool _immediate;
  late bool _manualClose;
  late bool _planCertificates;
  late final String _initialPayload;
  bool get _held => widget.original?['status'] == 'on_hold';
  late DateTime _startsAt;
  late DateTime _endsAt;
  late DateTime _registrationOpensAt;
  late DateTime _registrationClosesAt;
  late final DateTime _initialTime;
  final _elapsed = Stopwatch();
  late final DateTime _originalStart,
      _originalEnd,
      _originalOpens,
      _originalCloses;
  late final String _originalRegistrationMode;

  DateTime get _now => _initialTime.add(_elapsed.elapsed);

  DateTime? _asWall(Object? value) {
    final instant = DateTime.tryParse('$value');
    return instant == null ? null : EventScheduleRules.manilaWallTime(instant);
  }

  String? _scheduleError({
    bool publishing = false,
    bool checkRegistration = true,
  }) {
    final creating = widget.original == null;
    final modeChanged = _registrationMode != _originalRegistrationMode;
    if (checkRegistration &&
        !_held &&
        _registrationMode == 'instant' &&
        !_immediate &&
        _registrationOpensAt.isBefore(_now)) {
      return EventScheduleRules.passedOpeningMessage;
    }
    return EventScheduleRules.validate(
      now: _now,
      start: _startsAt,
      end: _endsAt,
      registrationOpen: _immediate ? _now : _registrationOpensAt,
      registrationClose: _registrationClosesAt,
      startOrEndChanged:
          creating || _startsAt != _originalStart || _endsAt != _originalEnd,
      registrationChanged:
          creating ||
          modeChanged ||
          _registrationOpensAt != _originalOpens ||
          _registrationClosesAt != _originalCloses,
      registrationOpeningChanged:
          !_immediate &&
          (creating || modeChanged || _registrationOpensAt != _originalOpens),
      registrationEnabled: checkRegistration && _registrationMode == 'instant',
      publishing: publishing,
    );
  }

  late String _category;
  late String _audience;
  late String _registrationMode;
  bool _trackAttendance = true;
  bool _agreed = false;
  bool _removeCoverImage = false;
  Uint8List? _imageBytes;
  String? _imageExtension;
  String? _imageMimeType;
  String? _warning, _venueError;
  int _venueRequest = 0;
  bool _checkingVenue = false, _available = false;
  Timer? _venueTimer;

  void _checkVenue() {
    _venueTimer?.cancel();
    final request = ++_venueRequest;
    final venue = _value('location');
    setState(() {
      _venueError = null;
      _available = false;
      _checkingVenue = venue.isNotEmpty && _endsAt.isAfter(_startsAt);
    });
    if (!_checkingVenue) return;
    _venueTimer = Timer(const Duration(milliseconds: 350), () async {
      String? error;
      try {
        final free = await Supabase.instance.client
            .rpc<bool>(
              'kaisa_admin_venue_available',
              params: {
                'p_organization_id': widget.organizationId,
                'p_event_id': widget.original?['standalone_draft'] == true
                    ? null
                    : widget.original?['event_id'],
                'p_location': venue,
                'p_starts': EventScheduleRules.toInstant(
                  _startsAt,
                ).toIso8601String(),
                'p_ends': EventScheduleRules.toInstant(
                  _endsAt,
                ).toIso8601String(),
              },
            )
            .timeout(const Duration(seconds: 12));
        if (!free) error = _venueConflict;
      } catch (_) {
        error =
            'Venue availability could not be verified. Check your connection and retry.';
      }
      if (!mounted || request != _venueRequest) return;
      setState(() {
        _checkingVenue = false;
        _venueError = error;
        _available = error == null;
      });
    });
  }

  static const _venueConflict =
      'The selected venue is already reserved during this schedule. Please select another venue or time.';

  String get _existingImagePath => _removeCoverImage
      ? ''
      : widget.original?['cover_image_path']?.toString() ?? '';

  @override
  void initState() {
    super.initState();
    final event = widget.original ?? <String, dynamic>{};
    _initialTime = EventScheduleRules.manilaWallTime(
      widget.serverNow ?? DateTime.now(),
    );
    _elapsed.start();
    final now = _now;
    final day = widget.onDay;
    final tomorrow = EventScheduleRules.tomorrow(now);
    final chosen = day == null
        ? tomorrow
        : DateTime.utc(day.year, day.month, day.day);
    final selectedStart = (chosen.isBefore(tomorrow) ? tomorrow : chosen).add(
      const Duration(hours: 9),
    );
    for (final key in [
      'title',
      'description',
      'objectives',
      'location',
      'assembly_venue',
      'contact_name',
      'contact_phone',
      'contact_email',
      'capacity',
      'instructions',
      'certificate_note',
    ]) {
      _fields[key] = TextEditingController(text: event[key]?.toString() ?? '');
    }
    final previousInstructions = _value('instructions');
    _fields['instructions']!.text = previousInstructions
        .replaceFirst(
          RegExp(
            r'(?:^|\n\n)Attendance requirements: QR attendance is (?:not )?enabled for this event\.$',
          ),
          '',
        )
        .replaceFirst(RegExp(r'^Important instructions:\s*'), '');
    _startsAt = _asWall(event['starts_at']) ?? selectedStart;
    _endsAt =
        _asWall(event['ends_at']) ?? _startsAt.add(const Duration(hours: 2));
    _registrationOpensAt =
        _asWall(event['registration_opens_at']) ??
        (now.isBefore(_startsAt)
            ? now
            : _startsAt.subtract(const Duration(days: 1)));
    _registrationClosesAt =
        _asWall(event['registration_closes_at']) ?? _startsAt;
    _category = event['category']?.toString() ?? '';
    _audience = event['audience']?.toString() ?? '';
    _registrationMode = event['registration_mode']?.toString() ?? '';
    _originalStart = _startsAt;
    if (widget.original != null) _checkVenue();
    _originalEnd = _endsAt;
    _originalOpens = _registrationOpensAt;
    _originalCloses = _registrationClosesAt;
    _manualClose = event['registration_closes_at'] != null;
    _originalRegistrationMode = _registrationMode;
    _immediate =
        event['open_immediately'] == true ||
        (!_held &&
            event['open_immediately'] == null &&
            event['registration_opens_at'] == null);
    _planCertificates = event['plan_certificates'] == true;
    _trackAttendance = event['attendance_tracking'] != false;
    final form = event['registration_form'];
    if (form is List) {
      for (final field in form.whereType<Map>()) {
        _registrationFields.add(
          _RegistrationFieldDraft.fromJson(Map<String, dynamic>.from(field)),
        );
      }
    }
    _initialPayload = jsonEncode(_payload());
  }

  @override
  void dispose() {
    _venueTimer?.cancel();
    for (final controller in _fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  String _value(String key) => _fields[key]!.text.trim();

  String get _durationLabel {
    final minutes = _endsAt.difference(_startsAt).inMinutes;
    if (minutes <= 0) return 'Check event times';
    final hours = minutes / 60;
    return hours == hours.roundToDouble()
        ? '${hours.toInt()} ${hours == 1 ? 'hour' : 'hours'}'
        : '${hours.toStringAsFixed(1)} hours';
  }

  Widget _input(
    String key,
    String label, {
    bool required = true,
    int lines = 1,
    TextInputType keyboardType = TextInputType.text,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 13),
    child: TextFormField(
      controller: _fields[key],
      onChanged: key == 'location' ? (_) => _checkVenue() : null,
      maxLines: lines,
      keyboardType: keyboardType,
      maxLength: key == 'contact_phone' ? 11 : null,
      decoration: InputDecoration(
        labelText: label,
        helperText: switch (key) {
          'contact_phone' => '11-digit Philippine mobile number',
          _ => null,
        },
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
        filled: true,
        fillColor: Theme.of(context).colorScheme.surfaceContainerLowest,
      ),
      inputFormatters: key == 'contact_phone'
          ? [FilteringTextInputFormatter.digitsOnly]
          : null,
      validator: (value) {
        final text = value?.trim() ?? '';
        if (required && text.isEmpty) return 'Required';
        if (key == 'title' && text.length > 150) {
          return 'Use 150 characters or fewer.';
        }
        if (key == 'description' && text.length > 5000) {
          return 'Use 5,000 characters or fewer.';
        }
        if (key == 'objectives' && text.length > 2000) {
          return 'Use 2,000 characters or fewer.';
        }
        if (key == 'location' && text.length > 250) {
          return 'Use 250 characters or fewer.';
        }
        if (key == 'assembly_venue' && text.length > 250) {
          return 'Use 250 characters or fewer.';
        }
        if (key == 'contact_email' &&
            text.isNotEmpty &&
            !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(text)) {
          return 'Enter a valid email address.';
        }
        if (key == 'contact_phone' &&
            text.isNotEmpty &&
            !RegExp(r'^09\d{9}$').hasMatch(text)) {
          return 'Enter an 11-digit Philippine mobile number starting with 09.';
        }
        return null;
      },
    ),
  );

  Widget _dropdown(
    String label,
    String selected,
    Map<String, String> options,
    ValueChanged<String> onChanged,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 13),
    child: DropdownButtonFormField<String>(
      initialValue: options.containsKey(selected) ? selected : null,
      hint: const Text('Select an option'),
      validator: (v) => v == null ? 'Select an option.' : null,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
      items: [
        for (final option in options.entries)
          DropdownMenuItem(
            value: option.key,
            child: Text(option.value, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (value) {
        if (value != null) setState(() => onChanged(value));
      },
    ),
  );

  String _stamp(DateTime value) => _pht(context, value);

  Widget _dateField(
    String label,
    DateTime value,
    ValueChanged<DateTime> onChanged,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: OutlinedButton.icon(
      onPressed: () async {
        final eventDate = label == 'Event starts' || label == 'Event ends';
        final minimum = eventDate
            ? EventScheduleRules.tomorrow(_now)
            : DateTime.utc(_now.year, _now.month, _now.day);
        final date = await showDatePicker(
          context: context,
          initialDate: value.isBefore(minimum) ? minimum : value,
          firstDate: minimum,
          currentDate: _now,
          lastDate: DateTime(2100),
        );
        if (date == null || !mounted) return;
        final time = await showTimePicker(
          context: context,
          initialTime: TimeOfDay.fromDateTime(value),
        );
        if (time == null || !mounted) return;
        setState(
          () => onChanged(
            DateTime.utc(
              date.year,
              date.month,
              date.day,
              time.hour,
              time.minute,
            ),
          ),
        );
      },
      icon: const Icon(Icons.calendar_today_outlined),
      label: Text('$label: ${_stamp(value)}'),
    ),
  );

  String? _validateAll() {
    if (_value('objectives').isEmpty) {
      return 'Enter the Bayanihan objectives and community benefit on the first step before publishing.';
    }
    if (_value('title').length < 3 ||
        _value('description').isEmpty ||
        _value('location').isEmpty) {
      return 'Complete the event title, description, objectives, and venue details.';
    }
    if (_category.isEmpty || _audience.isEmpty || _registrationMode.isEmpty) {
      return 'Choose a category, eligibility and registration type.';
    }

    if (_registrationMode == 'instant') {
      final capacity = int.tryParse(_value('capacity'));
      if (capacity == null || capacity < 1 || capacity > 100000) {
        return 'Enter a registration capacity between 1 and 100,000.';
      }
      if (_registrationFields.length > 12) {
        return 'A registration form can have up to 12 questions.';
      }
    }
    if (_value('title').length > 150 ||
        _value('description').length > 5000 ||
        _value('objectives').length > 2000 ||
        _value('location').length > 250 ||
        _value('assembly_venue').length > 250) {
      return 'Shorten the event information or venue details before publishing.';
    }
    if (_value('contact_name').length > 120 ||
        _value('contact_email').length > 254 ||
        (_value('contact_phone').isNotEmpty &&
            !RegExp(r'^09\d{9}$').hasMatch(_value('contact_phone'))) ||
        _value('instructions').length > 3500) {
      return 'Check the organizer contact details and instruction lengths.';
    }
    return null;
  }

  bool _continueStep() {
    if (!(_formKey.currentState?.validate() ?? true)) return false;
    if (_scheduleError(checkRegistration: false) case final String warning
        when _step == 1) {
      setState(() => _warning = warning);
      return false;
    }
    if (_step == 2 && _registrationMode == 'instant') {
      if (int.tryParse(_value('capacity')) == null ||
          int.parse(_value('capacity')) < 1) {
        setState(() => _warning = 'Enter a positive registration capacity.');
        return false;
      }
      final warning = _scheduleError();
      if (warning != null) {
        setState(() => _warning = warning);
        return false;
      }
    }
    setState(() {
      _step++;
      _warning = null;
    });
    return true;
  }

  Future<void> _pickImage() async {
    try {
      final file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 86,
      );
      if (file == null || !mounted) return;
      final extension = file.name.split('.').last.toLowerCase();
      final mimeType = switch (extension) {
        'jpg' || 'jpeg' => 'image/jpeg',
        'png' => 'image/png',
        'webp' => 'image/webp',
        _ => null,
      };
      if (mimeType == null) {
        setState(() => _warning = 'Choose a JPG, PNG, or WebP image.');
        return;
      }
      final bytes = await file.readAsBytes();
      if (bytes.lengthInBytes > 5 * 1024 * 1024) {
        setState(() => _warning = 'The event photo must be 5 MB or smaller.');
        return;
      }
      setState(() {
        _imageBytes = bytes;
        _imageExtension = extension == 'jpeg' ? 'jpg' : extension;
        _imageMimeType = mimeType;
        _removeCoverImage = false;
        _warning = null;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _warning = 'Could not select the photo: $error');
      }
    }
  }

  Future<void> _editQuestion([int? index]) async {
    if (index == null && _registrationFields.length >= 12) return;
    final question = await showDialog<_RegistrationFieldDraft>(
      context: context,
      builder: (_) => _RegistrationQuestionDialog(
        original: index == null ? null : _registrationFields[index],
      ),
    );
    if (question == null || !mounted) return;
    setState(() {
      if (index == null) {
        _registrationFields.add(question);
      } else {
        _registrationFields[index] = question;
      }
    });
  }

  List<Widget> _registrationBuilder() => [
    const Divider(height: 28),
    Text(
      'Registration questions',
      style: Theme.of(context).textTheme.titleMedium,
    ),
    if (_registrationFields.isEmpty) const Text('No additional questions.'),
    for (var index = 0; index < _registrationFields.length; index++) ...[
      const SizedBox(height: 6),
      Material(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(8),
        child: ListTile(
          leading: const Icon(Icons.notes_outlined),
          title: Text(_registrationFields[index].label),
          subtitle: Text(
            '${_registrationTypes[_registrationFields[index].type] ?? 'Answer'} \u2022 '
            '${_registrationFields[index].required ? 'Required' : 'Optional'}',
          ),
          onTap: () => _editQuestion(index),
          trailing: IconButton(
            tooltip: 'Remove question ${index + 1}',
            onPressed: () =>
                setState(() => _registrationFields.removeAt(index)),
            icon: const Icon(Icons.close),
          ),
        ),
      ),
    ],
    const SizedBox(height: 10),
    Align(
      alignment: AlignmentDirectional.centerStart,
      child: OutlinedButton.icon(
        onPressed: _registrationFields.length >= 12
            ? null
            : () => _editQuestion(),
        icon: const Icon(Icons.add),
        label: const Text('Add form question'),
      ),
    ),
  ];

  Widget _twoColumns(Widget first, Widget second) => LayoutBuilder(
    builder: (context, constraints) => constraints.maxWidth < 490
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [first, second],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: first),
              const SizedBox(width: 12),
              Expanded(child: second),
            ],
          ),
  );

  List<Widget> _stepContent() {
    switch (_step) {
      case 0:
        return [
          _input('title', 'Event title'),
          _dropdown('Category', _category, {
            if (_category.isNotEmpty) _category: _category,
            'Community Service': 'Community Service',
            'Education & Training': 'Education & Training',
            'Environment': 'Environment',
            'Health & Wellness': 'Health & Wellness',
            'Sports & Recreation': 'Sports & Recreation',
            'Other': 'Other',
          }, (value) => _category = value),
          _input('description', 'Event description', lines: 4),
          _input(
            'objectives',
            'Bayanihan objectives and community benefit',
            lines: 3,
          ),
          _twoColumns(
            _input('contact_name', 'Organizer contact name', required: false),
            _input(
              'contact_phone',
              'Organizer contact number',
              required: false,
              keyboardType: TextInputType.phone,
            ),
          ),
          _input(
            'contact_email',
            'Organizer email (optional)',
            required: false,
            keyboardType: TextInputType.emailAddress,
          ),
        ];
      case 1:
        return [
          _twoColumns(
            _dateField('Event starts', _startsAt, (value) {
              if (!_manualClose) _registrationClosesAt = value;
              _startsAt = value;
              _checkVenue();
            }),
            _dateField('Event ends', _endsAt, (value) {
              _endsAt = value;
              _checkVenue();
            }),
          ),
          Text('Event duration: $_durationLabel'),
          _input('location', 'Venue / meeting location'),
          if (_checkingVenue) const LinearProgressIndicator(),
          if (_venueError case final error?) ...[
            Text(
              error,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
            TextButton(
              onPressed: _checkVenue,
              child: const Text('Retry availability check'),
            ),
          ],
          _input(
            'assembly_venue',
            'Assembly point (optional)',
            required: false,
          ),
        ];
      case 2:
        return [
          _dropdown('Who can participate?', _audience, const {
            'Public': 'Open to the public',
            'Members only': 'Approved organization members',
          }, (value) => _audience = value),
          _dropdown('Registration', _registrationMode, const {
            'instant': 'Online registration',
            'none': 'No registration required',
          }, (value) => _registrationMode = value),
          if (_registrationMode == 'instant') ...[
            _input(
              'capacity',
              'Registration capacity',
              keyboardType: TextInputType.number,
            ),
            if (!_held)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Open immediately upon publication'),
                value: _immediate,
                onChanged: (value) => setState(() {
                  _immediate = value!;
                  _warning = null;
                }),
              ),
            if (!_immediate && _registrationOpensAt.isBefore(_now) && !_held)
              const Text(EventScheduleRules.passedOpeningMessage),
            if (!_immediate)
              _dateField('Registration opens', _registrationOpensAt, (value) {
                _registrationOpensAt = value;
                _warning = null;
              }),
            _dateField('Registration closes', _registrationClosesAt, (value) {
              _manualClose = true;
              _registrationClosesAt = value;
            }),
            const SizedBox(height: 5),
            ..._registrationBuilder(),
          ],
        ];
      case 3:
        final imageUrl = KaisaEventsRepository.instance.coverImageUrl(
          _existingImagePath,
        );
        return [
          Text(
            'Add a cover photo for the resident Feed. JPG, PNG, and WebP images up to 5 MB are supported.',
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: SizedBox(
              height: 210,
              width: double.infinity,
              child: _imageBytes != null
                  ? Image.memory(_imageBytes!, fit: BoxFit.cover)
                  : (!_removeCoverImage &&
                        imageUrl != null &&
                        imageUrl.isNotEmpty)
                  ? Image.network(
                      imageUrl,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const Center(
                        child: Icon(Icons.broken_image_outlined, size: 40),
                      ),
                    )
                  : DecoratedBox(
                      decoration: BoxDecoration(
                        color: Theme.of(
                          context,
                        ).colorScheme.surfaceContainerHigh,
                      ),
                      child: const Center(
                        child: Icon(
                          Icons.add_photo_alternate_outlined,
                          size: 42,
                        ),
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _pickImage,
                icon: const Icon(Icons.photo_library_outlined),
                label: Text(
                  _imageBytes == null ? 'Choose photo' : 'Replace photo',
                ),
              ),
              if (_imageBytes != null || _existingImagePath.isNotEmpty)
                TextButton.icon(
                  onPressed: () => setState(() {
                    _imageBytes = null;
                    _imageExtension = null;
                    _imageMimeType = null;
                    _removeCoverImage = true;
                  }),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Remove photo'),
                ),
            ],
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Enable QR attendance tracking'),
            subtitle: const Text(
              'Organization staff with attendance access can record attendance for registered participants.',
            ),
            value: _trackAttendance,
            onChanged: (value) => setState(() => _trackAttendance = value),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Plan participation certificates'),
            subtitle: const Text(
              'For organizer reference. Issue certificates in E-Certificate Studio.',
            ),
            value: _planCertificates,
            onChanged: (value) => setState(() => _planCertificates = value),
          ),
          if (_planCertificates)
            _input(
              'certificate_note',
              'Certificate instructions for organizers (optional)',
              required: false,
              lines: 2,
            ),
          _input(
            'instructions',
            'Additional participant instructions',
            required: false,
            lines: 3,
          ),
        ];
      default:
        final online = _registrationMode == 'instant';
        final imageUrl = KaisaEventsRepository.instance.coverImageUrl(
          _existingImagePath,
        );
        final contact = [
          _value('contact_name'),
          _value('contact_phone'),
          _value('contact_email'),
        ].where((value) => value.isNotEmpty).toList();
        return [
          _reviewSection('Event information', Icons.campaign_outlined, [
            Text(
              _value('title'),
              style: KaisaTypography.heading(
                Theme.of(context).textTheme.titleLarge!,
              ),
            ),
            const SizedBox(height: 5),
            DecoratedBox(
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                child: Text(
                  _category,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onPrimaryContainer,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(_value('description')),
            if (_value('objectives').isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                'Community benefit',
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(height: 4),
              Text(_value('objectives')),
            ],
            if (contact.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                'Organizer contact: ${contact.join(' · ')}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ]),
          const SizedBox(height: 10),
          _reviewSection('Schedule & venue', Icons.event_outlined, [
            Text('${_stamp(_startsAt)} \u2013 ${_stamp(_endsAt)}'),
            Text('Duration: $_durationLabel'),
            Text(_value('location')),
            if (_value('assembly_venue').isNotEmpty)
              Text(_value('assembly_venue')),
          ]),
          const SizedBox(height: 10),
          _reviewSection(
            'Registration & attendance',
            Icons.how_to_reg_outlined,
            [
              ..._registrationFacts(
                _payload(),
                _immediate
                    ? 'Immediately upon publication'
                    : _stamp(_registrationOpensAt),
                _stamp(_registrationClosesAt),
              ).entries.map((fact) => Text('${fact.key}: ${fact.value}')),
              if (online &&
                  !_held &&
                  !_immediate &&
                  _registrationOpensAt.isBefore(_now)) ...[
                const Text(EventScheduleRules.passedOpeningMessage),
                TextButton(
                  onPressed: () => setState(() {
                    _immediate = true;
                    _warning = null;
                  }),
                  child: const Text('Open immediately upon publication'),
                ),
              ],
              if (_planCertificates)
                const Text('Participation certificates planned'),
              if (_planCertificates && _value('certificate_note').isNotEmpty)
                Text('Certificate instructions: ${_value('certificate_note')}'),
              if (online && _registrationFields.isNotEmpty)
                for (final field in _registrationFields)
                  Text('${field.label}${field.required ? ' (required)' : ''}'),

              if (_value('instructions').isNotEmpty)
                Text('Instructions: ${_value('instructions')}'),
            ],
          ),
          if (_imageBytes != null ||
              _existingImagePath.isNotEmpty ||
              _removeCoverImage) ...[
            const SizedBox(height: 10),
            _reviewSection('Event cover photo', Icons.image_outlined, [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  height: 150,
                  width: double.infinity,
                  child: _imageBytes != null
                      ? Image.memory(_imageBytes!, fit: BoxFit.cover)
                      : _removeCoverImage
                      ? const Center(child: Text('Photo will be removed'))
                      : imageUrl == null || imageUrl.isEmpty
                      ? const Center(child: Text('Cover photo uploaded'))
                      : Image.network(
                          imageUrl,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => const Center(
                            child: Icon(Icons.broken_image_outlined),
                          ),
                        ),
                ),
              ),
            ]),
          ],
          const SizedBox(height: 10),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _agreed,
            onChanged: (value) => setState(() => _agreed = value ?? false),
            title: const Text(
              'I confirm this event information is accurate and appropriate for the community.',
            ),
          ),
        ];
    }
  }

  Widget _reviewSection(
    String title,
    IconData icon,
    List<Widget> details,
  ) => KaisaOrgAdminPageSurface(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 18, color: Theme.of(context).colorScheme.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(title, style: Theme.of(context).textTheme.titleSmall),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ...details,
      ],
    ),
  );

  Map<String, dynamic> _payload() {
    final instructions = [
      if (_value('instructions').isNotEmpty)
        'Important instructions: ${_value('instructions')}',
      'Attendance requirements: QR attendance '
          '${_trackAttendance ? 'is enabled' : 'is not enabled'} for this event.',
    ].join('\n\n');
    return {
      for (final key in _fields.keys) key: _value(key),
      'category': _category,
      'starts_at': EventScheduleRules.toInstant(_startsAt).toIso8601String(),
      'ends_at': EventScheduleRules.toInstant(_endsAt).toIso8601String(),
      'capacity': int.tryParse(_value('capacity')) ?? _value('capacity'),
      'bayanihan_hours': widget.original?['bayanihan_hours'] ?? 0,
      'instructions': instructions,
      'audience': _audience,
      'registration_mode': _registrationMode,
      'open_immediately': _immediate,
      'plan_certificates': _planCertificates,
      'registration_opens_at': EventScheduleRules.toInstant(
        _registrationOpensAt,
      ).toIso8601String(),
      'registration_closes_at': EventScheduleRules.toInstant(
        _registrationClosesAt,
      ).toIso8601String(),
      'registration_form': _registrationFields
          .map((field) => field.toJson())
          .toList(),
      'attendance_tracking': _trackAttendance,
    };
  }

  Future<void> _close() async {
    if (_saving) return;
    if (_imageBytes == null &&
        !_removeCoverImage &&
        jsonEncode(_payload()) == _initialPayload) {
      Navigator.pop(context);
      return;
    }
    final choice = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Unsaved changes'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Continue Editing'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, 'discard'),
            child: const Text('Discard Changes'),
          ),
          FilledButton(
            onPressed: _unconfirmed
                ? null
                : () => Navigator.pop(dialog, 'save'),
            child: Text(_held ? 'Save changes' : 'Save Draft'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (choice == 'discard') Navigator.pop(context);
    if (choice == 'save') await _save(false);
  }

  void _showWarning() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_warningKey.currentContext case final context?) {
        Scrollable.ensureVisible(context);
      }
    });
  }

  Future<void> _save(bool publish) async {
    if (_saving || _unconfirmed) return;
    _showWarning();
    if (publish || _held) {
      final validation = _validateAll() ?? _scheduleError(publishing: publish);
      if (validation != null) {
        setState(() => _warning = validation);
        return;
      }
      if (!_available) {
        setState(
          () => _warning = 'Confirm venue availability on the schedule step.',
        );
        return;
      }
      if (publish && !_agreed) {
        setState(
          () => _warning = 'Confirm the event information before publishing.',
        );
        return;
      }
    }
    final payload = _payload();
    if ((publish || _held) && _registrationMode == 'none') {
      payload['capacity'] = 100000;
      payload['registration_opens_at'] = null;
      payload['registration_closes_at'] = null;
      payload['registration_form'] = [];
    }
    setState(() {
      _saving = true;
      _warning = null;
    });
    try {
      await widget.onSave(
        _EventDraft(
          payload: payload,
          publish: publish,
          removeCoverImage: _removeCoverImage,
          imageBytes: _imageBytes,
          imageExtension: _imageExtension,
          imageMimeType: _imageMimeType,
        ),
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      final message = error is PostgrestException ? error.message : '';
      setState(() {
        _saving = false;
        _unconfirmed = error is _EventWriteUnconfirmed;
        _warning = switch (message) {
          _ when _unconfirmed =>
            'The server accepted the request, but the saved event could not be verified. Close the editor and check the event list before retrying.',
          _ when error is PostgrestException && error.code == 'PGRST202' =>
            'The event draft service is missing from this database. Ask your administrator to apply the event drafts migration.',
          _ when error is PostgrestException && error.code == '42501' =>
            'Check that you are an approved administrator for this organization.',
          'KAISA_VENUE_RESERVED' => _venueConflict,
          'KAISA_REGISTRATION_OPENING_PASSED' =>
            EventScheduleRules.passedOpeningMessage,
          'KAISA_EXISTING_REGISTRATIONS' =>
            'Keep registration enabled and allow enough places for current participants.',
          'KAISA_INVALID_REGISTRATION_FORM' ||
          'KAISA_INVALID_REGISTRATION_FIELD' ||
          'KAISA_DUPLICATE_REGISTRATION_FIELD' =>
            'Check the registration questions and required settings.',
          'KAISA_INVALID_CONTACT_EMAIL' => 'Enter a valid organizer email.',
          'KAISA_INVALID_CONTACT_PHONE' =>
            'Enter an 11-digit Philippine mobile number starting with 09.',
          'KAISA_INVALID_REGISTRATION_WINDOW' =>
            'Registration must close after it opens and no later than the event start.',
          'KAISA_INVALID_EVENT_SCHEDULE' => EventScheduleRules.advanceMessage,
          'KAISA_EVENT_NOT_EDITABLE' =>
            'This event has changed. Reopen it to see the latest status.',
          'KAISA_INVALID_EVENT_DATA' =>
            'Check the event details and field lengths.',
          _ when error is PostgrestException && error.code == '23P01' =>
            _venueConflict,
          _
              when error is PostgrestException &&
                  error.code == '22023' &&
                  !message.startsWith('KAISA_') =>
            message,
          _ =>
            publish
                ? 'Could not publish. Check the event details and try again.'
                : 'Could not save. Please try again.',
        };
      });
      _showWarning();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return PopScope<bool>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: AbsorbPointer(
        absorbing: _saving,
        child: _EventDialog(
          onClose: _close,
          title: widget.original?['status'] == 'on_hold'
              ? 'Edit Event'
              : widget.original == null
              ? 'Create event'
              : 'Edit event draft',
          subtitle: 'Build a clear, complete event listing for your community.',
          width: 760,
          scrollKey: ValueKey(_step),
          body: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'STEP ${_step + 1} OF ${_steps.length}',
                      style: TextStyle(
                        color: colors.primary,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8,
                      ),
                    ),
                    Text(
                      '${((_step + 1) / _steps.length * 100).round()}%',
                      style: TextStyle(
                        color: colors.onSurfaceVariant,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 9),
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LinearProgressIndicator(
                    value: (_step + 1) / _steps.length,
                    minHeight: 6,
                    backgroundColor: colors.surfaceContainerHigh,
                  ),
                ),
                const SizedBox(height: 18),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: colors.outlineVariant),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: colors.primaryContainer,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          [
                            Icons.edit_calendar_outlined,
                            Icons.schedule_outlined,
                            Icons.how_to_reg_outlined,
                            Icons.add_photo_alternate_outlined,
                            Icons.fact_check_outlined,
                          ][_step],
                          color: colors.onPrimaryContainer,
                          size: 21,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _steps[_step],
                              style: KaisaTypography.heading(
                                Theme.of(context).textTheme.titleMedium!,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              _stepDescriptions[_step],
                              style: TextStyle(
                                color: colors.onSurfaceVariant,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (_warning != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    key: _warningKey,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: colors.errorContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.error_outline,
                          color: colors.error,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _warning!,
                            style: TextStyle(color: colors.onErrorContainer),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                ..._stepContent(),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: _close, child: const Text('Close')),
            if (_step > 0)
              TextButton(
                onPressed: () => setState(() {
                  _step--;
                  _warning = null;
                }),
                child: const Text('Back'),
              ),
            if (!_held || _step == _steps.length - 1)
              OutlinedButton(
                onPressed: _saving || _unconfirmed ? null : () => _save(false),
                child: Text(_held ? 'Save changes' : 'Save Draft'),
              ),
            if (_step < _steps.length - 1)
              FilledButton(
                onPressed:
                    (_step == 0 && _category.isEmpty) ||
                        (_step == 1 && !_available) ||
                        (_step == 2 &&
                            (_audience.isEmpty || _registrationMode.isEmpty))
                    ? null
                    : _continueStep,
                child: const Text('Continue'),
              )
            else if (!_held)
              FilledButton.icon(
                onPressed: _saving || _unconfirmed ? null : () => _save(true),
                icon: const Icon(Icons.publish_outlined),
                label: const Text('Publish event'),
              ),
          ],
        ),
      ),
    );
  }
}

class _RegistrationQuestionDialog extends StatefulWidget {
  const _RegistrationQuestionDialog({this.original});

  final _RegistrationFieldDraft? original;

  @override
  State<_RegistrationQuestionDialog> createState() =>
      _RegistrationQuestionDialogState();
}

class _RegistrationQuestionDialogState
    extends State<_RegistrationQuestionDialog> {
  final _form = GlobalKey<FormState>();
  late final _label = TextEditingController(text: widget.original?.label);
  late String _type = widget.original?.type ?? 'short_text';
  late bool _required = widget.original?.required ?? true;

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  void _saveQuestion() {
    if (!_form.currentState!.validate()) return;
    Navigator.pop(
      context,
      _RegistrationFieldDraft(
        id:
            widget.original?.id ??
            'field_${const Uuid().v4().replaceAll('-', '')}',
        label: _label.text.trim(),
        type: _type,
        required: _required,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => _EventDialog(
    title: widget.original == null ? 'Add form question' : 'Edit form question',
    width: 460,
    body: Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextFormField(
            controller: _label,
            autofocus: true,
            maxLength: 120,
            decoration: const InputDecoration(
              labelText: 'Question label',
              border: OutlineInputBorder(),
            ),
            validator: (value) => value == null || value.trim().isEmpty
                ? 'Enter a question.'
                : null,
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            initialValue: _type,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Answer type',
              border: OutlineInputBorder(),
            ),
            items: [
              for (final entry in _registrationTypes.entries)
                DropdownMenuItem(value: entry.key, child: Text(entry.value)),
            ],
            onChanged: (value) {
              if (value != null) setState(() => _type = value);
            },
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Require an answer'),
            value: _required,
            onChanged: (value) => setState(() => _required = value),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _saveQuestion,
        child: Text(widget.original == null ? 'Add question' : 'Save question'),
      ),
    ],
  );
}

const _registrationTypes = {
  'short_text': 'Short answer',
  'long_text': 'Long answer',
  'yes_no': 'Yes / No',
};

String _pht(BuildContext context, DateTime date) {
  final locale = MaterialLocalizations.of(context);
  final time = locale.formatTimeOfDay(
    TimeOfDay.fromDateTime(date),
    alwaysUse24HourFormat: false,
  );
  return '${locale.formatMonthYear(date).split(' ').first} ${date.day}, ${date.year} · $time PHT';
}

Map<String, String> _registrationFacts(
  Map<String, dynamic> event,
  String opens,
  String closes,
) {
  final online = event['registration_mode'] == 'instant';
  return {
    'Registration type': online
        ? 'Online registration'
        : event['registration_mode'] == 'none'
        ? 'No registration required'
        : 'Not selected',
    if (online) ...{
      'Eligibility': event['audience'] == 'Public'
          ? 'Open to the public'
          : '${event['audience'] ?? ''}',
      'Capacity': event['capacity'] == null || event['capacity'] == ''
          ? 'Not set'
          : '${event['capacity']} participants',
      'Registration opens': opens,
      'Registration closes': closes,
    },
    'QR attendance': event['attendance_tracking'] == true
        ? 'Enabled'
        : 'Disabled',
  };
}

List<Map<String, dynamic>> _registrationForm(Map<String, dynamic> event) {
  final form = event['registration_form'];
  return form is List
      ? form
            .whereType<Map>()
            .map((field) => Map<String, dynamic>.from(field))
            .toList()
      : [];
}

class _EventDialog extends StatelessWidget {
  const _EventDialog({
    required this.title,
    required this.body,
    required this.actions,
    this.subtitle,
    this.width = 560,
    this.scrollKey,
    this.onClose,
  });

  final String title;
  final String? subtitle;
  final Widget body;
  final List<Widget> actions;
  final double width;
  final Key? scrollKey;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Theme(
      data: KaisaTypography.homeTheme(context),
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(vertical: 16, horizontal: 14),
        backgroundColor: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: colors.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: width,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 10, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: KaisaTypography.heading(
                              Theme.of(context).textTheme.headlineSmall!,
                            ),
                          ),
                          if (subtitle != null)
                            Text(
                              subtitle!,
                              style: TextStyle(color: colors.onSurfaceVariant),
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close dialog',
                      onPressed: onClose ?? () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Flexible(
                child: SingleChildScrollView(
                  key: scrollKey,
                  padding: const EdgeInsets.all(20),
                  child: body,
                ),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                child: OverflowBar(
                  alignment: MainAxisAlignment.end,
                  spacing: 8,
                  overflowSpacing: 6,
                  children: actions,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EventCover extends StatelessWidget {
  const _EventCover({this.path, required this.height});

  final String? path;
  final double height;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final url = KaisaEventsRepository.instance.coverImageUrl(path);
    final placeholder = ColoredBox(
      color: colors.primaryContainer,
      child: Center(
        child: Icon(
          Icons.event_outlined,
          size: 46,
          color: colors.onPrimaryContainer,
        ),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: url == null
            ? placeholder
            : Image.network(
                url,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => placeholder,
              ),
      ),
    );
  }
}

List<Widget> _holdActions(
  Map<String, dynamic> event,
  ValueChanged<_EventAction>? onAction,
) {
  final warning = event['warning'];
  final acknowledged = warning?['acknowledged'] == true;
  final requested = warning?['requested'] == true;
  return [
    TextButton(
      onPressed: acknowledged || onAction == null
          ? null
          : () => onAction(_EventAction.acknowledge),
      child: Text(acknowledged ? 'Warning acknowledged' : 'Acknowledge'),
    ),
    TextButton(
      onPressed: requested || onAction == null
          ? null
          : () => onAction(_EventAction.requestReview),
      child: Text(requested ? 'Review requested' : 'Request Review'),
    ),
  ];
}

class _HoldWarning extends StatelessWidget {
  const _HoldWarning({required this.event});
  final Map<String, dynamic> event;

  @override
  Widget build(BuildContext context) {
    final warning = event['warning'];
    final colors = Theme.of(context).colorScheme;
    final deadline = DateTime.tryParse('${warning?['deadline'] ?? ''}');
    final deadlineText = deadline == null
        ? 'No deadline'
        : MaterialLocalizations.of(context).formatMediumDate(
            DateTime.utc(deadline.year, deadline.month, deadline.day),
          );
    final overdue = warning?['overdue'] == true;
    return Container(
      padding: const EdgeInsets.all(12),
      color: overdue ? colors.errorContainer : const Color(0xFFFFF1CC),
      child: Text(
        'On Hold \u2022 Only Operations can release this hold.\n'
        '${warning?['reason'] ?? ''}\n'
        'Compliance deadline $deadlineText PHT\n'
        '${overdue ? 'Overdue \u2022 ' : ''}'
        '${warning?['requested'] == true
            ? 'Review requested'
            : warning?['acknowledged'] == true
            ? 'Acknowledged'
            : 'Awaiting acknowledgment'}\n'
        '${warning?['corrective_action'] ?? ''}',
        style: TextStyle(
          color: overdue ? colors.onErrorContainer : const Color(0xFF5A3B00),
        ),
      ),
    );
  }
}

class _CancellationNotice extends StatelessWidget {
  const _CancellationNotice({required this.event});
  final Map<String, dynamic> event;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final decision = event['cancellation'];
    final details = decision is Map ? decision : const <String, dynamic>{};
    final source = switch (details['source']) {
      'lgu_operations' => 'Cancelled by LGU Operations',
      'organization_admin' => 'Cancelled by Organization Administrator',
      _ => 'Cancellation source not recorded',
    };
    final reason = '${details['reason'] ?? event['cancellation_reason'] ?? ''}'
        .trim();
    final remarks = '${details['remarks'] ?? ''}'.trim();
    final decided = DateTime.tryParse('${details['decided_at'] ?? ''}');
    final wall = decided?.toUtc().add(const Duration(hours: 8));
    final timestamp = wall == null
        ? 'Decision time not recorded'
        : '${MaterialLocalizations.of(context).formatMediumDate(wall)} · ${TimeOfDay.fromDateTime(wall).format(context)} PHT';
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.errorContainer,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.error),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.cancel_outlined, color: colors.error),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  source,
                  style: TextStyle(
                    color: colors.error,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  timestamp,
                  style: TextStyle(color: colors.onErrorContainer),
                ),
                if (reason.isNotEmpty)
                  Text(
                    'Reason: $reason',
                    style: TextStyle(color: colors.onErrorContainer),
                  ),
                if (remarks.isNotEmpty && remarks != reason)
                  Text(
                    'Remarks: $remarks',
                    style: TextStyle(color: colors.onErrorContainer),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EventStatusBadge extends StatelessWidget {
  const _EventStatusBadge({required this.phase, this.category});

  final String phase;
  final String? category;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (background, foreground) = switch (phase) {
      'Upcoming' => (colors.primaryContainer, colors.onPrimaryContainer),
      'Ongoing' => (const Color(0xFFFFEDB3), const Color(0xFF664600)),
      'Cancelled' => (colors.errorContainer, colors.onErrorContainer),
      'On Hold' => (const Color(0xFFFFF1CC), const Color(0xFF5A3B00)),
      _ => (colors.surfaceContainerHighest, colors.onSurfaceVariant),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(30),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 10),
        child: Text(
          category == null || category!.isEmpty
              ? phase
              : '$phase \u2022 $category',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: foreground,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _EventDetails extends StatelessWidget {
  const _EventDetails({
    required this.event,
    required this.phase,
    required this.starts,
    required this.ends,
    required this.registrationOpens,
    required this.registrationCloses,
    required this.canManage,
    required this.canPublish,
    required this.canScan,
  });

  final Map<String, dynamic> event;
  final String phase;
  final String starts;
  final String ends;
  final String registrationOpens;
  final String registrationCloses;
  final bool canManage;
  final bool canPublish;
  final bool canScan;

  String _value(String key) => '${event[key] ?? ''}'.trim();

  Widget _fact(
    BuildContext context,
    String label,
    String value,
    IconData icon,
  ) => ListTile(
    dense: true,
    contentPadding: EdgeInsets.zero,
    leading: Icon(icon, color: Theme.of(context).colorScheme.primary),
    title: Text(label),
    subtitle: Text(value),
  );

  @override
  Widget build(BuildContext context) {
    final form = _registrationForm(event);
    final isDraft = event['status'] == 'draft';
    final online = event['registration_mode'] == 'instant';
    final cover = _EventCover(path: _value('cover_image_path'), height: 205);
    final logistics = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _EventStatusBadge(phase: phase, category: _value('category')),
        if (phase == 'On Hold') _HoldWarning(event: event),
        if (phase == 'Cancelled') _CancellationNotice(event: event),
        _fact(context, 'Schedule', '$starts\n$ends', Icons.schedule_outlined),
        if (_value('location').isNotEmpty)
          _fact(context, 'Venue', _value('location'), Icons.place_outlined),
        if (_value('assembly_venue').isNotEmpty &&
            _value('assembly_venue') != _value('location'))
          _fact(
            context,
            'Assembly point',
            _value('assembly_venue'),
            Icons.flag_outlined,
          ),
        if (_value('contact_name').isNotEmpty ||
            _value('contact_phone').isNotEmpty ||
            _value('contact_email').isNotEmpty)
          _fact(
            context,
            'Organizer contact',
            [
              _value('contact_name'),
              _value('contact_phone'),
              _value('contact_email'),
            ].where((value) => value.isNotEmpty).join('\n'),
            Icons.person_outline,
          ),
      ],
    );
    return _EventDialog(
      title: _value('title').isEmpty ? 'Event details' : _value('title'),
      width: 940,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          KaisaOrgAdminPageSurface(
            child: LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxWidth < 590) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [cover, const SizedBox(height: 12), logistics],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: cover),
                    const SizedBox(width: 20),
                    Expanded(child: logistics),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          KaisaOrgAdminPageSurface(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'About & objectives',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (_value('description').isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(_value('description')),
                ],
                if (_value('objectives').isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(_value('objectives')),
                ],
                if (_value('instructions').isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(_value('instructions')),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          KaisaOrgAdminPageSurface(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Registration & attendance',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                for (final fact in _registrationFacts(
                  event,
                  registrationOpens,
                  registrationCloses,
                ).entries)
                  _fact(
                    context,
                    fact.key,
                    fact.value,
                    Icons.how_to_reg_outlined,
                  ),
                if (event['attendance_tracking'] == true && !isDraft)
                  _fact(
                    context,
                    'Attendance',
                    '${event['present'] ?? 0} present',
                    Icons.qr_code_scanner,
                  ),
                if (event['plan_certificates'] == true)
                  _fact(
                    context,
                    'Participation certificates',
                    'Planned',
                    Icons.workspace_premium_outlined,
                  ),
                if (event['plan_certificates'] == true &&
                    _value('certificate_note').isNotEmpty)
                  _fact(
                    context,
                    'Certificate instructions',
                    _value('certificate_note'),
                    Icons.workspace_premium_outlined,
                  ),
                if (online && form.isNotEmpty)
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: const Text('Registration questions'),
                    children: [
                      for (final field in form)
                        ListTile(
                          dense: true,
                          title: Text('${field['label']}'),
                          subtitle: Text(
                            '${_registrationTypes[field['type']] ?? 'Answer'} \u2022 ${field['required'] == true ? 'Required' : 'Optional'}',
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        if (canManage && (phase == 'Draft' || phase == 'Upcoming'))
          TextButton(
            onPressed: () => Navigator.pop(context, _EventAction.cancel),
            child: Text(
              'Cancel event',
              style: TextStyle(
                fontFamily: 'Plus Jakarta Sans',
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ),
        if (canManage && phase == 'On Hold')
          ..._holdActions(event, (action) => Navigator.pop(context, action)),
        if (canManage && (isDraft || phase == 'On Hold'))
          OutlinedButton(
            onPressed: () => Navigator.pop(context, _EventAction.edit),
            child: Text(isDraft ? 'Edit draft' : 'Edit Event'),
          ),
        if (canManage &&
            !isDraft &&
            online &&
            event['standalone_draft'] != true)
          OutlinedButton(
            onPressed: () => Navigator.pop(context, _EventAction.roster),
            child: const Text('View roster'),
          ),
        if (canPublish)
          FilledButton(
            onPressed: () => Navigator.pop(context, _EventAction.publish),
            child: const Text('Publish event'),
          ),
        if (canScan)
          FilledButton.icon(
            onPressed: () => Navigator.pop(context, _EventAction.scan),
            icon: const Icon(Icons.qr_code_scanner),
            label: const Text('Open QR scanner'),
          ),
      ],
    );
  }
}

class _EventRoster extends StatefulWidget {
  const _EventRoster({
    required this.event,
    required this.load,
    required this.formatDate,
  });

  final Map<String, dynamic> event;
  final Future<List<Map<String, dynamic>>> Function() load;
  final String Function(Object?) formatDate;

  @override
  State<_EventRoster> createState() => _EventRosterState();
}

class _EventRosterState extends State<_EventRoster> {
  late Future<List<Map<String, dynamic>>> _registrations = widget.load();

  @override
  Widget build(BuildContext context) {
    final labels = {
      for (final field in _registrationForm(widget.event))
        '${field['id']}': '${field['label']}',
    };
    return _EventDialog(
      title: 'Event roster',
      subtitle: '${widget.event['title'] ?? 'Event'}',
      width: 650,
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _registrations,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Column(
              children: [
                const Text('Could not load the roster.'),
                TextButton(
                  onPressed: () =>
                      setState(() => _registrations = widget.load()),
                  child: const Text('Retry'),
                ),
              ],
            );
          }
          final rows = snapshot.data ?? [];
          if (rows.isEmpty) {
            return const Text('No registered participants yet.');
          }
          return Column(
            children: [
              for (final row in rows)
                ExpansionTile(
                  leading: const Icon(Icons.person_outline),
                  tilePadding: EdgeInsets.zero,
                  title: Text('${row['name'] ?? 'KAISA resident'}'),
                  subtitle: Text(
                    '${row['status'] ?? 'Registered'} \u2022 ${widget.formatDate(row['registered_at'])}',
                  ),
                  children: _answers(row['answers'], labels),
                ),
            ],
          );
        },
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }

  List<Widget> _answers(Object? raw, Map<String, String> labels) {
    final answers = raw is Map
        ? raw.entries.where((entry) => '${entry.value ?? ''}'.trim().isNotEmpty)
        : const <MapEntry>[];
    if (answers.isEmpty) {
      return const [ListTile(title: Text('No additional answers.'))];
    }
    return [
      for (final answer in answers)
        ListTile(
          dense: true,
          title: Text(labels['${answer.key}'] ?? 'Registration response'),
          subtitle: Text('${answer.value}'),
        ),
    ];
  }
}

class _CancelEventDialog extends StatefulWidget {
  const _CancelEventDialog();

  @override
  State<_CancelEventDialog> createState() => _CancelEventDialogState();
}

class _CancelEventDialogState extends State<_CancelEventDialog> {
  String? _code;
  final _reasonController = TextEditingController();

  @override
  void dispose() {
    _reasonController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Cancel event?'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'The event will remain in the organization’s history. Add a reason for residents and staff.',
        ),
        const SizedBox(height: 12),
        ActionReason(
          codes: const ['R05', 'R08'],
          value: _code,
          onChanged: (v) => setState(() => _code = v),
        ),
        if (_code == 'R10')
          TextField(
            controller: _reasonController,
            maxLength: 1000,
            maxLines: 3,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Cancellation reason',
              border: OutlineInputBorder(),
            ),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Back'),
      ),
      FilledButton(
        onPressed:
            _code == null ||
                _code == 'R10' && _reasonController.text.trim().isEmpty
            ? null
            : () => Navigator.pop(
                context,
                decisionReason(_code!, _reasonController.text),
              ),
        child: const Text('Confirm cancellation'),
      ),
    ],
  );
}
