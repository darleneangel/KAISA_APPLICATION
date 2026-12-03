import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../resident/events/kaisa_events_repository.dart';
import '../../resident/widgets/kaisa_resident_design.dart';
import '../widgets/kaisa_org_admin_page_style.dart';

class KaisaOrgEventsManagementPage extends StatefulWidget {
  const KaisaOrgEventsManagementPage({super.key});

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
  DateTime _month = DateTime.now();
  int _request = 0;

  SupabaseClient get _client => Supabase.instance.client;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  DateTime? _date(Object? value) =>
      DateTime.tryParse(value?.toString() ?? '')?.toLocal();

  String _phase(Map<String, dynamic> event) {
    final status = '${event['status'] ?? ''}'.toLowerCase();
    if (status == 'draft') return 'Draft';
    if (status == 'cancelled' || status == 'canceled') return 'Cancelled';
    final start = _date(event['starts_at']);
    final end = _date(event['ends_at']);
    final now = DateTime.now();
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
      if (parsedDate != null) {
        _month = DateTime(parsedDate.year, parsedDate.month);
      }
    }
    if (changed) {
      _initialized = true;
      _organizationId = organizationId;
      _events = [];
      _load();
    }
  }

  Future<void> _load() async {
    final token = ++_request;
    final organizationId = _organizationId;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (organizationId == null || organizationId.isEmpty) {
        throw StateError('No organization selected.');
      }
      final results = await Future.wait<dynamic>([
        _client.rpc(
          'kaisa_admin_event_schedule',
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
        _loading = false;
      });
    } catch (error) {
      if (!mounted || token != _request) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  bool _onDay(Map<String, dynamic> event, DateTime day) {
    final start = _date(event['starts_at']);
    if (start == null) return false;
    final end = _date(event['ends_at']) ?? start;
    final first = DateUtils.dateOnly(start);
    final last = DateUtils.dateOnly(end);
    return !day.isBefore(first) &&
        !day.isAfter(last.isBefore(first) ? first : last);
  }

  void _moveMonth(int offset) {
    setState(() => _month = DateTime(_month.year, _month.month + offset));
  }

  String _stamp(Object? value) {
    final date = _date(value);
    if (date == null) return 'To be announced';
    return '${MaterialLocalizations.of(context).formatMediumDate(date)} · '
        '${TimeOfDay.fromDateTime(date).format(context)}';
  }

  List<Map<String, dynamic>> get _visibleEvents {
    final selectedDate = DateTime.tryParse(_filterDate ?? '');
    final results = _events.where((event) {
      final id = '${event['event_id'] ?? ''}';
      final matchesText =
          '${event['title'] ?? ''} ${event['location'] ?? ''} '
                  '${event['assembly_venue'] ?? ''} ${event['category'] ?? ''}'
              .toLowerCase()
              .contains(_search.toLowerCase());
      return (_eventId == null || id == _eventId) &&
          (selectedDate == null || _onDay(event, selectedDate)) &&
          (_status == 'All' || _phase(event) == _status) &&
          matchesText;
    }).toList();

    results.sort((a, b) {
      if (_sort == 'registrations') {
        final countA = int.tryParse('${a['registered'] ?? 0}') ?? 0;
        final countB = int.tryParse('${b['registered'] ?? 0}') ?? 0;
        final comparison = countB.compareTo(countA);
        if (comparison != 0) return comparison;
      }
      final startA = _date(a['starts_at']) ?? DateTime(9999);
      final startB = _date(b['starts_at']) ?? DateTime(9999);
      return _sort == 'date'
          ? startA.compareTo(startB)
          : startB.compareTo(startA);
    });
    return results;
  }

  Widget _surface(Widget child, {EdgeInsetsGeometry? padding}) =>
      KaisaOrgAdminPageSurface(
        padding: padding ?? const EdgeInsets.all(16),
        child: child,
      );

  Widget _metricCard(String title, String value, IconData icon, Color accent) =>
      _surface(
        Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: .12),
                borderRadius: BorderRadius.circular(13),
              ),
              child: Icon(icon, color: accent),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    value,
                    style: KaisaTypography.data(
                      TextStyle(
                        color: Theme.of(context).colorScheme.onSurface,
                        fontSize: 23,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );

  Widget _analytics() {
    final colors = Theme.of(context).colorScheme;
    final upcoming = _events
        .where((event) => _phase(event) == 'Upcoming')
        .length;
    final registrations = _events.fold<int>(
      0,
      (total, event) =>
          total + (int.tryParse('${event['registered'] ?? 0}') ?? 0),
    );
    final attendance = _events.fold<int>(
      0,
      (total, event) => total + (int.tryParse('${event['present'] ?? 0}') ?? 0),
    );
    final metrics = [
      (
        'Events',
        '${_events.length}',
        Icons.event_note_outlined,
        colors.primary,
      ),
      ('Upcoming', '$upcoming', Icons.upcoming_outlined, colors.tertiary),
      (
        'Registrations',
        '$registrations',
        Icons.people_alt_outlined,
        colors.secondary,
      ),
      (
        'Attendance recorded',
        '$attendance',
        Icons.fact_check_outlined,
        colors.error,
      ),
    ];
    final statuses = ['Upcoming', 'Ongoing', 'Completed', 'Draft', 'Cancelled'];
    final statusColors = [
      colors.primary,
      colors.tertiary,
      colors.secondary,
      colors.outline,
      colors.error,
    ];
    final counts = [
      for (final status in statuses)
        _events.where((event) => _phase(event) == status).length,
    ];
    final chartEvents = [..._events]
      ..sort(
        (a, b) => (int.tryParse('${b['registered'] ?? 0}') ?? 0).compareTo(
          int.tryParse('${a['registered'] ?? 0}') ?? 0,
        ),
      );
    final topEvents = chartEvents.take(5).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth >= 900
                ? 4
                : constraints.maxWidth >= 560
                ? 2
                : 1;
            const gap = 12.0;
            final cardWidth =
                (constraints.maxWidth - gap * (columns - 1)) / columns;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (var index = 0; index < metrics.length; index++)
                  SizedBox(
                    width: cardWidth,
                    child: _metricCard(
                      metrics[index].$1,
                      metrics[index].$2,
                      metrics[index].$3,
                      metrics[index].$4,
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (context, constraints) {
            final chartWidth = constraints.maxWidth >= 900
                ? (constraints.maxWidth - 14) / 2
                : constraints.maxWidth;
            return Wrap(
              spacing: 14,
              runSpacing: 14,
              children: [
                SizedBox(
                  width: chartWidth,
                  child: _surface(
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Event status',
                          style: KaisaTypography.heading(
                            TextStyle(
                              color: colors.onSurface,
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        if (_events.isEmpty)
                          const SizedBox(
                            height: 168,
                            child: Center(child: Text('No event data yet.')),
                          )
                        else
                          SizedBox(
                            height: 168,
                            child: Row(
                              children: [
                                Expanded(
                                  child: PieChart(
                                    PieChartData(
                                      centerSpaceRadius: 38,
                                      sectionsSpace: 2,
                                      sections: [
                                        for (
                                          var index = 0;
                                          index < statuses.length;
                                          index++
                                        )
                                          if (counts[index] > 0)
                                            PieChartSectionData(
                                              value: counts[index].toDouble(),
                                              color: statusColors[index],
                                              radius: 25,
                                              showTitle: false,
                                            ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      for (
                                        var index = 0;
                                        index < statuses.length;
                                        index++
                                      )
                                        if (counts[index] > 0)
                                          Padding(
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 3,
                                            ),
                                            child: Row(
                                              children: [
                                                Container(
                                                  width: 9,
                                                  height: 9,
                                                  decoration: BoxDecoration(
                                                    color: statusColors[index],
                                                    shape: BoxShape.circle,
                                                  ),
                                                ),
                                                const SizedBox(width: 7),
                                                Expanded(
                                                  child: Text(
                                                    statuses[index],
                                                    style: const TextStyle(
                                                      fontSize: 12,
                                                    ),
                                                  ),
                                                ),
                                                Text(
                                                  '${counts[index]}',
                                                  style: const TextStyle(
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                SizedBox(
                  width: chartWidth,
                  child: _surface(
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Most registrations',
                          style: KaisaTypography.heading(
                            TextStyle(
                              color: colors.onSurface,
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        if (topEvents.isEmpty)
                          const SizedBox(
                            height: 168,
                            child: Center(child: Text('No event data yet.')),
                          )
                        else
                          SizedBox(
                            height: 168,
                            child: BarChart(
                              BarChartData(
                                maxY: math.max(
                                  1,
                                  topEvents.fold<int>(
                                        0,
                                        (maximum, event) => math.max(
                                          maximum,
                                          int.tryParse(
                                                '${event['registered'] ?? 0}',
                                              ) ??
                                              0,
                                        ),
                                      ) *
                                      1.25,
                                ),
                                alignment: BarChartAlignment.spaceAround,
                                gridData: FlGridData(
                                  show: true,
                                  drawVerticalLine: false,
                                  getDrawingHorizontalLine: (_) => FlLine(
                                    color: colors.outlineVariant,
                                    strokeWidth: 1,
                                  ),
                                ),
                                borderData: FlBorderData(show: false),
                                titlesData: FlTitlesData(
                                  topTitles: const AxisTitles(
                                    sideTitles: SideTitles(showTitles: false),
                                  ),
                                  rightTitles: const AxisTitles(
                                    sideTitles: SideTitles(showTitles: false),
                                  ),
                                  leftTitles: const AxisTitles(
                                    sideTitles: SideTitles(showTitles: false),
                                  ),
                                  bottomTitles: AxisTitles(
                                    sideTitles: SideTitles(
                                      showTitles: true,
                                      reservedSize: 36,
                                      getTitlesWidget: (value, meta) {
                                        final index = value.toInt();
                                        if (index < 0 ||
                                            index >= topEvents.length) {
                                          return const SizedBox.shrink();
                                        }
                                        final title =
                                            '${topEvents[index]['title'] ?? 'Event'}';
                                        return Padding(
                                          padding: const EdgeInsets.only(
                                            top: 7,
                                          ),
                                          child: Text(
                                            title.length > 10
                                                ? '${title.substring(0, 9)}…'
                                                : title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(fontSize: 9),
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                                ),
                                barGroups: [
                                  for (
                                    var index = 0;
                                    index < topEvents.length;
                                    index++
                                  )
                                    BarChartGroupData(
                                      x: index,
                                      barRods: [
                                        BarChartRodData(
                                          toY:
                                              (int.tryParse(
                                                        '${topEvents[index]['registered'] ?? 0}',
                                                      ) ??
                                                      0)
                                                  .toDouble(),
                                          width: 22,
                                          color: colors.primary,
                                          borderRadius: BorderRadius.circular(
                                            5,
                                          ),
                                        ),
                                      ],
                                    ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _calendarPanel() {
    final colors = Theme.of(context).colorScheme;
    final first = DateTime(_month.year, _month.month);
    final daysInMonth = DateUtils.getDaysInMonth(_month.year, _month.month);
    final leadingDays = first.weekday - 1;
    final weeks = (leadingDays + daysInMonth + 6) ~/ 7;
    final today = DateUtils.dateOnly(DateTime.now());
    return _surface(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.calendar_month_outlined, color: colors.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Event calendar',
                  style: KaisaTypography.heading(
                    TextStyle(
                      color: colors.onSurface,
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Previous month',
                onPressed: () => _moveMonth(-1),
                icon: const Icon(Icons.chevron_left),
              ),
              Text(
                MaterialLocalizations.of(context).formatMonthYear(first),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              IconButton(
                tooltip: 'Next month',
                onPressed: () => _moveMonth(1),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              for (final day in const ['M', 'T', 'W', 'T', 'F', 'S', 'S'])
                Expanded(
                  child: Center(
                    child: Text(
                      day,
                      style: TextStyle(
                        color: colors.onSurfaceVariant,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 5),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: weeks * 7,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              childAspectRatio: 1.48,
              crossAxisSpacing: 5,
              mainAxisSpacing: 5,
            ),
            itemBuilder: (context, index) {
              final dayNumber = index - leadingDays + 1;
              if (dayNumber < 1 || dayNumber > daysInMonth) {
                return const SizedBox.shrink();
              }
              final day = DateTime(_month.year, _month.month, dayNumber);
              final matches = _events
                  .where((event) => _onDay(event, day))
                  .toList();
              final isToday = DateUtils.isSameDay(today, day);
              return Material(
                color: matches.isEmpty
                    ? colors.surfaceContainerLow
                    : colors.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(9),
                child: InkWell(
                  borderRadius: BorderRadius.circular(9),
                  onTap: () => _showDayEvents(day, matches),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 3,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (isToday)
                          Container(
                            width: 5,
                            height: 5,
                            margin: const EdgeInsets.only(right: 4),
                            decoration: BoxDecoration(
                              color: colors.primary,
                              shape: BoxShape.circle,
                            ),
                          ),
                        Text(
                          '$dayNumber',
                          style: TextStyle(
                            color: colors.onSurface,
                            fontSize: 12,
                            fontWeight: matches.isNotEmpty || isToday
                                ? FontWeight.w800
                                : FontWeight.w400,
                          ),
                        ),
                        if (matches.isNotEmpty) ...[
                          const SizedBox(width: 4),
                          Flexible(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: colors.primary,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '${matches.length}',
                                style: TextStyle(
                                  color: colors.onPrimary,
                                  fontSize: 9,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 8),
          Text(
            'Select a date to view its scheduled events.',
            style: TextStyle(color: colors.onSurfaceVariant, fontSize: 11),
          ),
        ],
      ),
    );
  }

  Future<void> _showDayEvents(
    DateTime day,
    List<Map<String, dynamic>> matches,
  ) async {
    if (matches.length == 1) {
      await _showEventDetails(matches.single);
      return;
    }
    final selected = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(MaterialLocalizations.of(context).formatFullDate(day)),
        content: SizedBox(
          width: 500,
          child: matches.isEmpty
              ? const Text('No events are scheduled for this date.')
              : ListView(
                  shrinkWrap: true,
                  children: [
                    for (final event in matches)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.event_outlined),
                        title: Text('${event['title'] ?? 'Event'}'),
                        subtitle: Text(
                          '${_stamp(event['starts_at'])}\n'
                          '${event['location'] ?? 'Venue to be announced'}',
                        ),
                        isThreeLine: true,
                        onTap: () => Navigator.pop(dialogContext, event),
                      ),
                  ],
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
        ],
      ),
    );
    if (selected != null && mounted) await _showEventDetails(selected);
  }

  Widget _eventCard(Map<String, dynamic> event) {
    final colors = Theme.of(context).colorScheme;
    final phase = _phase(event);
    final coverPath = event['cover_image_path']?.toString();
    final coverUrl = KaisaEventsRepository.instance.coverImageUrl(coverPath);
    final registrationCount = int.tryParse('${event['registered'] ?? 0}') ?? 0;
    final capacity = int.tryParse('${event['capacity'] ?? 0}') ?? 0;
    final isDraft = event['status'] == 'draft';

    return _surface(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              height: 145,
              width: double.infinity,
              child: coverUrl == null
                  ? DecoratedBox(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            KaisaResidentDesign.forest,
                            Color(0xFF2C8053),
                          ],
                        ),
                      ),
                      child: const Center(
                        child: Icon(
                          Icons.event_available_outlined,
                          color: Colors.white,
                          size: 44,
                        ),
                      ),
                    )
                  : Image.network(
                      coverUrl,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const Center(
                        child: Icon(Icons.broken_image_outlined, size: 38),
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Chip(visualDensity: VisualDensity.compact, label: Text(phase)),
              if (event['category'] != null)
                Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text('${event['category']}'),
                ),
            ],
          ),
          Text(
            '${event['title'] ?? 'Event'}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: KaisaTypography.heading(
              TextStyle(
                color: colors.onSurface,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(height: 5),
          Text(
            '${event['description'] ?? ''}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
          ),
          const SizedBox(height: 10),
          _eventMetadata(Icons.schedule_outlined, _stamp(event['starts_at'])),
          const SizedBox(height: 5),
          _eventMetadata(
            Icons.place_outlined,
            '${event['assembly_venue'] ?? ''}'.trim().isEmpty
                ? '${event['location'] ?? 'Venue to be announced'}'
                : '${event['assembly_venue']}',
          ),
          const Divider(height: 20),
          Wrap(
            spacing: 16,
            runSpacing: 8,
            children: [
              _eventStatistic(
                Icons.people_outline_rounded,
                '$registrationCount registered',
              ),
              _eventStatistic(
                Icons.event_seat_outlined,
                event['registration_mode'] == 'none'
                    ? 'Open participation'
                    : '$capacity capacity',
              ),
              if (event['attendance_tracking'] == true)
                _eventStatistic(
                  Icons.fact_check_outlined,
                  '${event['present'] ?? 0} attended',
                ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () => _showEventDetails(event),
                icon: const Icon(Icons.info_outline),
                label: const Text('Details'),
              ),
              if (_canManage && isDraft)
                FilledButton.tonalIcon(
                  onPressed: _busy ? null : () => _editEvent(event),
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Edit draft'),
                ),
              if (_canManage && isDraft && phase == 'Upcoming')
                TextButton(
                  onPressed: _busy ? null : () => _publishDraft(event),
                  child: const Text('Publish'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _eventMetadata(IconData icon, String text) => Row(
    children: [
      Icon(
        icon,
        size: 16,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
      const SizedBox(width: 7),
      Expanded(
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            fontSize: 12,
          ),
        ),
      ),
    ],
  );

  Widget _eventStatistic(IconData icon, String label) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 15, color: Theme.of(context).colorScheme.primary),
      const SizedBox(width: 5),
      Text(label, style: const TextStyle(fontSize: 12)),
    ],
  );

  Future<void> _editEvent([Map<String, dynamic>? original]) async {
    if (!_canManage || _busy) return;
    final organizationId = _organizationId;
    if (organizationId == null) return;
    final draft = await showDialog<_EventDraft>(
      context: context,
      builder: (_) => _EventComposer(original: original),
    );
    if (!mounted || draft == null || organizationId != _organizationId) return;

    setState(() {
      _busy = true;
      _error = null;
    });
    String? uploadedPath;
    var saved = false;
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
      final savedId = await _client.rpc(
        'kaisa_admin_save_event',
        params: {
          'p_organization_id': organizationId,
          'p_event_id': original?['event_id'],
          'p_event': payload,
        },
      );
      saved = true;

      if (originalPath != null && originalPath != newPath) {
        try {
          await _client.storage.from('kaisa-event-covers').remove([
            originalPath,
          ]);
        } catch (error) {
          cleanupWarning =
              'The previous event photo could not be removed: $error';
        }
      }

      if (draft.publish) {
        await _client.rpc(
          'kaisa_admin_publish_event',
          params: {
            'p_organization_id': organizationId,
            'p_event_id': savedId.toString(),
          },
        );
      }

      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            cleanupWarning ??
                (draft.publish ? 'Event published.' : 'Event draft saved.'),
          ),
        ),
      );
    } catch (error) {
      if (!saved && uploadedPath != null) {
        try {
          await _client.storage.from('kaisa-event-covers').remove([
            uploadedPath,
          ]);
        } catch (cleanupError) {
          debugPrint('Event photo cleanup failed: $cleanupError');
        }
      }
      if (saved) await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            saved
                ? 'Event saved as a draft, but publishing failed: $error'
                : 'Could not save event: $error',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _publishDraft(Map<String, dynamic> event) async {
    final organizationId = _organizationId;
    final eventId = event['event_id']?.toString();
    if (!_canManage || _busy || organizationId == null || eventId == null) {
      return;
    }
    setState(() => _busy = true);
    try {
      await _client.rpc(
        'kaisa_admin_publish_event',
        params: {'p_organization_id': organizationId, 'p_event_id': eventId},
      );
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Event published.')));
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not publish event: $error')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showEventDetails(Map<String, dynamic> event) async {
    final organizationId = _organizationId;
    final eventId = event['event_id']?.toString();
    List<Map<String, dynamic>> registrations = [];
    String? registrationsError;
    if (_canManage && organizationId != null && eventId != null) {
      try {
        final result = await _client.rpc(
          'kaisa_admin_event_registrations',
          params: {'p_organization_id': organizationId, 'p_event_id': eventId},
        );
        registrations = (result as List)
            .map((row) => Map<String, dynamic>.from(row as Map))
            .toList();
      } catch (error) {
        registrationsError = error.toString();
      }
    }
    if (!mounted) return;
    final action = await showDialog<String>(
      context: context,
      builder: (_) => _EventDetails(
        event: event,
        phase: _phase(event),
        canManage: _canManage,
        registrations: registrations,
        registrationsError: registrationsError,
      ),
    );
    if (!mounted || action == null || !_canManage) return;
    if (action == 'edit') {
      await _editEvent(event);
    } else if (action == 'cancel') {
      await _cancelEvent(event);
    }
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
        'kaisa_admin_cancel_event',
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
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not cancel event: $error')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _fixedFilters(double maxWidth) {
    final colors = Theme.of(context).colorScheme;
    final statuses = [
      'All',
      'Upcoming',
      'Ongoing',
      'Completed',
      'Draft',
      'Cancelled',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _searchController,
          onChanged: (value) => setState(() => _search = value.trim()),
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            hintText: 'Search events or venue',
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
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Icon(Icons.filter_list, size: 18, color: colors.onSurfaceVariant),
            const SizedBox(width: 6),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final status in statuses)
                      Padding(
                        padding: const EdgeInsets.only(right: 7),
                        child: ChoiceChip(
                          label: Text(status),
                          selected: _status == status,
                          onSelected: (_) => setState(() => _status = status),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (maxWidth >= 520) ...[
              const SizedBox(width: 10),
              const Icon(Icons.sort, size: 18),
              const SizedBox(width: 5),
              DropdownButton<String>(
                value: _sort,
                underline: const SizedBox.shrink(),
                items: const [
                  DropdownMenuItem(value: 'date', child: Text('Date')),
                  DropdownMenuItem(
                    value: 'registrations',
                    child: Text('Registrations'),
                  ),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _sort = value);
                },
              ),
            ],
          ],
        ),
        if (maxWidth < 520)
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: DropdownButton<String>(
              value: _sort,
              underline: const SizedBox.shrink(),
              items: const [
                DropdownMenuItem(value: 'date', child: Text('Sort by date')),
                DropdownMenuItem(
                  value: 'registrations',
                  child: Text('Sort by registrations'),
                ),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _sort = value);
              },
            ),
          ),
      ],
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
        _analytics(),
        const SizedBox(height: 14),
        _calendarPanel(),
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(
              child: Text(
                'Events (${visible.length})',
                style: KaisaTypography.heading(
                  TextStyle(
                    color: colors.onSurface,
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            if (_filterDate != null || _eventId != null)
              TextButton(
                onPressed: () {
                  final id = _organizationId;
                  if (id != null) {
                    context.go(
                      Uri(
                        path: '/organization-admin/events',
                        queryParameters: {'organizationId': id},
                      ).toString(),
                    );
                  }
                },
                child: const Text('Clear route filter'),
              ),
          ],
        ),
        if (visible.isEmpty)
          _surface(
            ListTile(
              leading: Icon(Icons.event_busy_outlined, color: colors.primary),
              title: const Text('No events match these filters.'),
              subtitle: const Text('Try another search or status.'),
            ),
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth >= 1080
                  ? 3
                  : constraints.maxWidth >= 680
                  ? 2
                  : 1;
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
                              'Plan, publish and manage community activities.',
                          trailing: Wrap(
                            spacing: 8,
                            children: [
                              IconButton(
                                tooltip: 'Refresh events',
                                onPressed: _loading ? null : _load,
                                icon: const Icon(Icons.refresh),
                              ),
                              if (_canManage)
                                FilledButton.icon(
                                  onPressed: _busy ? null : () => _editEvent(),
                                  icon: const Icon(Icons.add),
                                  label: const Text('Create event'),
                                ),
                            ],
                          ),
                        ),
                        _fixedFilters(constraints.maxWidth),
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
        label: TextEditingController(text: '${json['label'] ?? ''}'),
        type: '${json['type'] ?? 'short_text'}',
        required: json['required'] == true,
      );

  final String id;
  final TextEditingController label;
  String type;
  bool required;

  Map<String, dynamic> toJson() => {
    'id': id,
    'label': label.text.trim(),
    'type': type,
    'required': required,
  };

  void dispose() => label.dispose();
}

class _EventComposer extends StatefulWidget {
  const _EventComposer({this.original});
  final Map<String, dynamic>? original;

  @override
  State<_EventComposer> createState() => _EventComposerState();
}

class _EventComposerState extends State<_EventComposer> {
  final _formKey = GlobalKey<FormState>();
  final Map<String, TextEditingController> _fields = {};
  final List<_RegistrationFieldDraft> _registrationFields = [];
  final List<String> _steps = [
    'Event information',
    'Schedule and venue',
    'Registration form',
    'Photo and attendance',
    'Review and publish',
  ];

  int _step = 0;
  late DateTime _startsAt;
  late DateTime _endsAt;
  late DateTime _registrationOpensAt;
  late DateTime _registrationClosesAt;
  late String _category;
  late String _audience;
  late String _registrationMode;
  bool _trackAttendance = true;
  bool _agreed = false;
  bool _removeCoverImage = false;
  Uint8List? _imageBytes;
  String? _imageExtension;
  String? _imageMimeType;
  String? _warning;

  String get _existingImagePath =>
      widget.original?['cover_image_path']?.toString() ?? '';

  @override
  void initState() {
    super.initState();
    final event = widget.original ?? <String, dynamic>{};
    final now = DateTime.now();
    for (final key in [
      'title',
      'description',
      'objectives',
      'location',
      'assembly_venue',
      'contact_name',
      'contact_email',
      'capacity',
      'instructions',
    ]) {
      _fields[key] = TextEditingController(text: event[key]?.toString() ?? '');
    }
    _startsAt =
        DateTime.tryParse('${event['starts_at']}')?.toLocal() ??
        now.add(const Duration(days: 1));
    _endsAt =
        DateTime.tryParse('${event['ends_at']}')?.toLocal() ??
        _startsAt.add(const Duration(hours: 2));
    _registrationOpensAt =
        DateTime.tryParse('${event['registration_opens_at']}')?.toLocal() ??
        now;
    _registrationClosesAt =
        DateTime.tryParse('${event['registration_closes_at']}')?.toLocal() ??
        _startsAt;
    _category = event['category']?.toString() ?? 'Community Service';
    _audience = event['audience']?.toString() ?? 'Public';
    _registrationMode = event['registration_mode']?.toString() ?? 'instant';
    _trackAttendance = event['attendance_tracking'] != false;
    final form = event['registration_form'];
    if (form is List) {
      for (final field in form.whereType<Map>()) {
        _registrationFields.add(
          _RegistrationFieldDraft.fromJson(Map<String, dynamic>.from(field)),
        );
      }
    }
  }

  @override
  void dispose() {
    for (final controller in _fields.values) {
      controller.dispose();
    }
    for (final field in _registrationFields) {
      field.dispose();
    }
    super.dispose();
  }

  String _value(String key) => _fields[key]!.text.trim();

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
      maxLines: lines,
      keyboardType: keyboardType,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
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
      initialValue: options.containsKey(selected)
          ? selected
          : options.keys.first,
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

  String _stamp(DateTime value) =>
      '${MaterialLocalizations.of(context).formatMediumDate(value)} · '
      '${TimeOfDay.fromDateTime(value).format(context)}';

  Widget _dateField(
    String label,
    DateTime value,
    ValueChanged<DateTime> onChanged,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: OutlinedButton.icon(
      onPressed: () async {
        final date = await showDatePicker(
          context: context,
          initialDate: value,
          firstDate: DateTime(2000),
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
            DateTime(date.year, date.month, date.day, time.hour, time.minute),
          ),
        );
      },
      icon: const Icon(Icons.calendar_today_outlined),
      label: Text('$label: ${_stamp(value)}'),
    ),
  );

  String? _validateAll() {
    if (_value('title').length < 3 ||
        _value('description').isEmpty ||
        _value('objectives').isEmpty ||
        _value('location').isEmpty ||
        _value('assembly_venue').isEmpty) {
      return 'Complete the event title, description, objectives, and venue details.';
    }
    if (!_endsAt.isAfter(_startsAt)) {
      return 'The event end time must be after its start time.';
    }
    if (_registrationMode == 'instant') {
      final capacity = int.tryParse(_value('capacity'));
      if (capacity == null || capacity < 1 || capacity > 100000) {
        return 'Enter a registration capacity between 1 and 100,000.';
      }
      if (!_registrationClosesAt.isAfter(_registrationOpensAt) ||
          _registrationClosesAt.isAfter(_startsAt)) {
        return 'Registration must close after it opens and no later than the event start.';
      }
      if (_registrationFields.length > 12) {
        return 'A registration form can have up to 12 questions.';
      }
      if (_registrationFields.any((field) => field.label.text.trim().isEmpty)) {
        return 'Enter a label for each registration question.';
      }
    }
    if (_value('contact_name').length > 120 ||
        _value('contact_email').length > 254 ||
        _value('instructions').length > 3500) {
      return 'A contact or instruction field is longer than allowed.';
    }
    return null;
  }

  bool _continueStep() {
    if (!(_formKey.currentState?.validate() ?? true)) return false;
    if (_step == 2 && _registrationMode == 'instant') {
      if (int.tryParse(_value('capacity')) == null ||
          int.parse(_value('capacity')) < 1) {
        setState(() => _warning = 'Enter a positive registration capacity.');
        return false;
      }
      if (!_registrationClosesAt.isAfter(_registrationOpensAt) ||
          _registrationClosesAt.isAfter(_startsAt)) {
        setState(() => _warning = 'Choose a valid registration window.');
        return false;
      }
      if (_registrationFields.any((field) => field.label.text.trim().isEmpty)) {
        setState(
          () => _warning = 'Add a label to every registration question.',
        );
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

  void _addRegistrationField() {
    if (_registrationFields.length >= 12) return;
    setState(() {
      _registrationFields.add(
        _RegistrationFieldDraft(
          id: 'field_${Uuid().v4().replaceAll('-', '')}',
          label: TextEditingController(),
          type: 'short_text',
          required: true,
        ),
      );
    });
  }

  void _removeRegistrationField(_RegistrationFieldDraft field) {
    setState(() => _registrationFields.remove(field));
    field.dispose();
  }

  List<Widget> _registrationBuilder() {
    final colors = Theme.of(context).colorScheme;
    if (_registrationMode == 'none') {
      return [
        const Text(
          'Online registration is turned off. Residents can still view event details.',
        ),
      ];
    }
    return [
      const Text(
        'Add the information residents must submit when registering. Responses are visible only to this organization’s admins.',
      ),
      const SizedBox(height: 10),
      for (var index = 0; index < _registrationFields.length; index++)
        Card(
          color: colors.surfaceContainerLow,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                TextFormField(
                  controller: _registrationFields[index].label,
                  decoration: InputDecoration(
                    labelText: 'Question ${index + 1}',
                    hintText: 'e.g. Full name or reason for joining',
                    border: const OutlineInputBorder(),
                  ),
                  validator: (value) =>
                      (value?.trim().isEmpty ?? true) ? 'Required' : null,
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: _registrationFields[index].type,
                        decoration: const InputDecoration(
                          labelText: 'Answer type',
                          border: OutlineInputBorder(),
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: 'short_text',
                            child: Text('Short answer'),
                          ),
                          DropdownMenuItem(
                            value: 'long_text',
                            child: Text('Long answer'),
                          ),
                          DropdownMenuItem(
                            value: 'yes_no',
                            child: Text('Yes / No'),
                          ),
                        ],
                        onChanged: (value) {
                          if (value != null) {
                            setState(
                              () => _registrationFields[index].type = value,
                            );
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      tooltip: 'Remove question',
                      onPressed: () =>
                          _removeRegistrationField(_registrationFields[index]),
                      icon: const Icon(Icons.delete_outline),
                    ),
                  ],
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Required'),
                  value: _registrationFields[index].required,
                  onChanged: (value) => setState(
                    () => _registrationFields[index].required = value,
                  ),
                ),
              ],
            ),
          ),
        ),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: OutlinedButton.icon(
          onPressed: _registrationFields.length >= 12
              ? null
              : _addRegistrationField,
          icon: const Icon(Icons.add),
          label: const Text('Add form question'),
        ),
      ),
    ];
  }

  List<Widget> _stepContent() {
    switch (_step) {
      case 0:
        return [
          _input('title', 'Event title'),
          _dropdown('Category', _category, const {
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
          _input('contact_name', 'Organizer contact name', required: false),
          _input(
            'contact_email',
            'Organizer contact email',
            required: false,
            keyboardType: TextInputType.emailAddress,
          ),
        ];
      case 1:
        return [
          _dateField('Event starts', _startsAt, (value) => _startsAt = value),
          _dateField('Event ends', _endsAt, (value) => _endsAt = value),
          _input('location', 'Venue / meeting location'),
          _input('assembly_venue', 'Assembly venue', lines: 2),
        ];
      case 2:
        return [
          _dropdown('Who can participate?', _audience, const {
            'Public': 'Open to the public',
            'Members only': 'Approved organization members',
          }, (value) => _audience = value),
          _dropdown('Registration', _registrationMode, const {
            'instant': 'Online registration',
            'none': 'No online registration',
          }, (value) => _registrationMode = value),
          if (_registrationMode == 'instant') ...[
            _input(
              'capacity',
              'Registration capacity',
              keyboardType: TextInputType.number,
            ),
            _dateField(
              'Registration opens',
              _registrationOpensAt,
              (value) => _registrationOpensAt = value,
            ),
            _dateField(
              'Registration closes',
              _registrationClosesAt,
              (value) => _registrationClosesAt = value,
            ),
            const SizedBox(height: 5),
            ..._registrationBuilder(),
          ] else
            ..._registrationBuilder(),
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
              'Organization staff with attendance access can check in registered participants.',
            ),
            value: _trackAttendance,
            onChanged: (value) => setState(() => _trackAttendance = value),
          ),
          _input(
            'instructions',
            'Additional participant instructions',
            required: false,
            lines: 3,
          ),
        ];
      default:
        return [
          Text(
            _value('title'),
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          Text(_value('description')),
          const Divider(height: 24),
          Text('Bayanihan objectives: ${_value('objectives')}'),
          const SizedBox(height: 8),
          Text('Schedule: ${_stamp(_startsAt)} – ${_stamp(_endsAt)}'),
          Text('Venue: ${_value('location')}'),
          Text('Assembly venue: ${_value('assembly_venue')}'),
          Text('Audience: $_audience'),
          Text(
            _registrationMode == 'none'
                ? 'Registration: Not required'
                : 'Registration capacity: ${_value('capacity')}',
          ),
          if (_registrationMode == 'instant') ...[
            Text(
              'Registration window: ${_stamp(_registrationOpensAt)} – '
              '${_stamp(_registrationClosesAt)}',
            ),
            const SizedBox(height: 8),
            const Text(
              'Resident form questions',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            if (_registrationFields.isEmpty)
              const Text('No additional questions.')
            else
              for (final field in _registrationFields)
                Text(
                  '• ${field.label.text.trim().isEmpty ? 'Untitled question' : field.label.text.trim()}'
                  '${field.required ? ' (required)' : ''}',
                ),
          ],
          const SizedBox(height: 8),
          Text('QR attendance: ${_trackAttendance ? 'Enabled' : 'Disabled'}'),
          const Divider(height: 24),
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

  void _save(bool publish) {
    if (!(_formKey.currentState?.validate() ?? true)) return;
    final validation = _validateAll();
    if (validation != null) {
      setState(() => _warning = validation);
      return;
    }
    if (publish && !_agreed) {
      setState(
        () => _warning = 'Confirm the event information before publishing.',
      );
      return;
    }
    if (publish && !_endsAt.isAfter(DateTime.now())) {
      setState(
        () => _warning = 'Only an event that has not ended can be published.',
      );
      return;
    }

    final instructions = [
      if (_value('instructions').isNotEmpty)
        'Important instructions: ${_value('instructions')}',
      'Attendance requirements: QR attendance '
          '${_trackAttendance ? 'is enabled' : 'is not enabled'} for this event.',
    ].join('\n\n');
    Navigator.pop(
      context,
      _EventDraft(
        payload: {
          'title': _value('title'),
          'category': _category,
          'description': _value('description'),
          'objectives': _value('objectives'),
          'assembly_venue': _value('assembly_venue'),
          'location': _value('location'),
          'starts_at': _startsAt.toUtc().toIso8601String(),
          'ends_at': _endsAt.toUtc().toIso8601String(),
          'capacity': _registrationMode == 'none'
              ? 100000
              : int.parse(_value('capacity')),
          'contact_name': _value('contact_name'),
          'contact_email': _value('contact_email'),
          'instructions': instructions,
          'audience': _audience,
          'registration_mode': _registrationMode,
          'registration_opens_at': _registrationMode == 'none'
              ? null
              : _registrationOpensAt.toUtc().toIso8601String(),
          'registration_closes_at': _registrationMode == 'none'
              ? null
              : _registrationClosesAt.toUtc().toIso8601String(),
          'registration_form': _registrationMode == 'none'
              ? <Map<String, dynamic>>[]
              : _registrationFields.map((field) => field.toJson()).toList(),
          'attendance_tracking': _trackAttendance,
        },
        publish: publish,
        removeCoverImage: _removeCoverImage,
        imageBytes: _imageBytes,
        imageExtension: _imageExtension,
        imageMimeType: _imageMimeType,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final colors = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(
        widget.original == null ? 'Create event' : 'Edit event draft',
      ),
      content: SizedBox(
        width: math.min(720, screen.width - 48),
        height: math.min(600, screen.height * .68),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'STEP ${_step + 1} OF ${_steps.length}',
              style: TextStyle(
                color: colors.primary,
                fontSize: 12,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 7),
            LinearProgressIndicator(value: (_step + 1) / _steps.length),
            const SizedBox(height: 14),
            Text(
              _steps[_step],
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: SingleChildScrollView(
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ..._stepContent(),
                      if (_warning != null) ...[
                        const SizedBox(height: 10),
                        Text(_warning!, style: TextStyle(color: colors.error)),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        if (_step > 0)
          TextButton(
            onPressed: () => setState(() {
              _step--;
              _warning = null;
            }),
            child: const Text('Back'),
          ),
        if (_step < _steps.length - 1)
          FilledButton(onPressed: _continueStep, child: const Text('Continue'))
        else ...[
          OutlinedButton(
            onPressed: () => _save(false),
            child: const Text('Save draft'),
          ),
          FilledButton(
            onPressed: () => _save(true),
            child: const Text('Publish event'),
          ),
        ],
      ],
    );
  }
}

class _EventDetails extends StatelessWidget {
  const _EventDetails({
    required this.event,
    required this.phase,
    required this.canManage,
    required this.registrations,
    required this.registrationsError,
  });

  final Map<String, dynamic> event;
  final String phase;
  final bool canManage;
  final List<Map<String, dynamic>> registrations;
  final String? registrationsError;

  Widget _detail(String label, Object? value) {
    final text = value?.toString().trim() ?? '';
    if (text.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text('$label: $text'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final form = event['registration_form'] is List
        ? (event['registration_form'] as List)
              .whereType<Map>()
              .map((field) => Map<String, dynamic>.from(field))
              .toList()
        : <Map<String, dynamic>>[];
    final labels = {
      for (final field in form) '${field['id']}': '${field['label']}',
    };
    final isDraft = event['status'] == 'draft';
    final canCancel = canManage && ['Upcoming', 'Draft'].contains(phase);

    return AlertDialog(
      title: Text('${event['title'] ?? 'Event'}'),
      content: SizedBox(
        width: 680,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Chip(label: Text(phase)),
              const SizedBox(height: 8),
              _detail('Description', event['description']),
              _detail('Bayanihan objectives', event['objectives']),
              _detail('Category', event['category']),
              _detail('Venue', event['location']),
              _detail('Assembly venue', event['assembly_venue']),
              _detail('Starts', event['starts_at']),
              _detail('Ends', event['ends_at']),
              _detail('Audience', event['audience']),
              _detail('Contact', event['contact_name']),
              _detail('Contact email', event['contact_email']),
              _detail('Capacity', event['capacity']),
              _detail('Registered', event['registered']),
              _detail('Attendance recorded', event['present']),
              _detail(
                'Registration',
                event['registration_mode'] == 'none'
                    ? 'Not required'
                    : 'Online registration',
              ),
              _detail('Registration opens', event['registration_opens_at']),
              _detail('Registration closes', event['registration_closes_at']),
              _detail(
                'QR attendance',
                event['attendance_tracking'] == true ? 'Enabled' : 'Disabled',
              ),
              _detail('Instructions', event['instructions']),
              _detail('Cancellation reason', event['cancellation_reason']),
              if (form.isNotEmpty) ...[
                const Divider(height: 24),
                const Text(
                  'Resident registration form',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
                for (final field in form)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('${field['label']}'),
                    subtitle: Text(
                      '${field['type']} · ${field['required'] == true ? 'Required' : 'Optional'}',
                    ),
                  ),
              ],
              if (canManage) ...[
                const Divider(height: 24),
                const Text(
                  'Resident responses',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
                if (registrationsError != null)
                  Text(
                    'Could not load registration responses: $registrationsError',
                  )
                else if (registrations.isEmpty)
                  const Text('No registered participants yet.')
                else
                  for (final registration in registrations) ...[
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const CircleAvatar(
                        child: Icon(Icons.person_outline),
                      ),
                      title: Text(
                        '${registration['name'] ?? 'KAISA resident'}',
                      ),
                      subtitle: Text(
                        '${registration['status'] ?? 'registered'} · '
                        '${registration['registered_at'] ?? ''}',
                      ),
                    ),
                    if (registration['answers'] is Map)
                      for (final answer in Map<String, dynamic>.from(
                        registration['answers'] as Map,
                      ).entries)
                        if ('${answer.value}'.trim().isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(left: 16, bottom: 7),
                            child: Text(
                              '${labels[answer.key] ?? answer.key}: ${answer.value}',
                            ),
                          ),
                    const Divider(),
                  ],
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        if (canManage && isDraft)
          OutlinedButton(
            onPressed: () => Navigator.pop(context, 'edit'),
            child: const Text('Edit draft'),
          ),
        if (canCancel)
          TextButton(
            onPressed: () => Navigator.pop(context, 'cancel'),
            child: const Text(
              'Cancel event',
              style: TextStyle(color: Colors.red),
            ),
          ),
      ],
    );
  }
}

class _CancelEventDialog extends StatefulWidget {
  const _CancelEventDialog();

  @override
  State<_CancelEventDialog> createState() => _CancelEventDialogState();
}

class _CancelEventDialogState extends State<_CancelEventDialog> {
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
        onPressed: _reasonController.text.trim().isEmpty
            ? null
            : () => Navigator.pop(context, _reasonController.text.trim()),
        child: const Text('Confirm cancellation'),
      ),
    ],
  );
}
