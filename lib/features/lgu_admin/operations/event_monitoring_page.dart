import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:file_saver/file_saver.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'operations_data_service.dart';
import 'operations_event_model.dart';

const _forest = Color(0xFF00492C);
const _green = Color(0xFF237A50);
const _paper = Color(0xFFF6F8F5);
const _ink = Color(0xFF173D2B);
const _muted = Color(0xFF687B70);
const _gold = Color(0xFFFBBA16);
const _stroke = Color(0xFFE2EBE4);
const _soft = Color(0xFFEAF5EE);

class EventMonitoringPage extends StatefulWidget {
  const EventMonitoringPage({super.key});

  @override
  State<EventMonitoringPage> createState() => _EventMonitoringPageState();
}

class _EventMonitoringPageState extends State<EventMonitoringPage> {
  final _search = TextEditingController();
  List<OperationsEvent> _events = const [];
  bool _loading = true;
  bool _exporting = false;
  bool _calendarView = true;
  bool _initialMonth = true;
  String? _error;
  String? _status, _host, _category;
  String _sort = 'Soonest first';
  DateTime? _refreshedAt;
  late DateTime _month;
  late DateTime _day;
  int _request = 0;
  int _page = 0;
  static const _pageSize = 10;

  // The model exposes Manila wall-clock components in a UTC DateTime.
  // Use those components for display and calendar grouping, not as instants.
  DateTime get _today {
    final now = DateTime.now().toUtc().add(const Duration(hours: 8));
    return DateTime.utc(now.year, now.month, now.day);
  }

  @override
  void initState() {
    super.initState();
    _day = _today;
    _month = DateTime.utc(_day.year, _day.month);
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final request = ++_request;
    setState(() {
      _loading = true;
      _error = null;
      _events = const [];
      _refreshedAt = null;
    });
    try {
      final rows = await OperationsDataService.instance.fetchEvents();
      if (!mounted || request != _request) return;
      setState(() {
        _events = rows;
        _refreshedAt = DateTime.now().toUtc().add(const Duration(hours: 8));
        if (!rows.any((e) => e.scheduleStatus == _status)) _status = null;
        if (!rows.any((e) => e.organizationName == _host)) _host = null;
        if (!rows.any((e) => e.category == _category)) _category = null;
        _page = 0;
        if (_initialMonth) {
          final dates =
              rows.map((e) => e.startsAt).whereType<DateTime>().toList()
                ..sort();
          final today = _today;
          final current = dates
              .where((d) => d.year == today.year && d.month == today.month)
              .toList();
          if (current.isNotEmpty) {
            final date = current.firstWhere(
              (d) => !d.isBefore(today),
              orElse: () => current.last,
            );
            _day = DateTime.utc(date.year, date.month, date.day);
          } else if (dates.isNotEmpty) {
            final date = dates.firstWhere(
              (d) => !d.isBefore(today),
              orElse: () => dates.last,
            );
            _day = DateTime.utc(date.year, date.month, date.day);
          }
          _month = DateTime.utc(_day.year, _day.month);
          _initialMonth = false;
        }
        _loading = false;
      });
    } catch (error) {
      if (kDebugMode) debugPrint('Event monitoring: $error');
      if (!mounted || request != _request) return;
      setState(() {
        _error =
            'Unable to load live events. Check your Operations account and connection, then retry.';
        _loading = false;
      });
    }
  }

  static const _months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
  String _date(DateTime? d) => d == null
      ? 'Not provided'
      : '${_months[d.month - 1]} ${d.day}, ${d.year}';
  String _time(DateTime? d) => d == null
      ? 'Not provided'
      : '${d.hour % 12 == 0 ? 12 : d.hour % 12}:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';
  String _stamp(DateTime? d) =>
      d == null ? 'Not provided' : '${_date(d)} · ${_time(d)}';
  bool _sameDay(DateTime? a, DateTime b) =>
      a != null && a.year == b.year && a.month == b.month && a.day == b.day;
  Color _statusColor(String status) => switch (status) {
    'Upcoming' => const Color(0xFF2563A5),
    'Ongoing' => _green,
    'Completed' => const Color(0xFF65768B),
    'Cancelled' => const Color(0xFFB45309),
    _ => _muted,
  };
  String _statusLabel(String s) =>
      s == 'Completed' ? 'Completed by schedule' : s;
  String _attendance(OperationsEvent e) =>
      '${e.attendanceCount}${e.attendanceTracking == true ? '' : ' (tracking off/unknown)'}';
  String _link(OperationsEvent e) => switch (e.organizationLinkStatus) {
    'matched' => 'Unique name match',
    'ambiguous' => 'Ambiguous host name',
    'unmatched' => 'No matching organization',
    _ => 'Link unavailable',
  };

  List<OperationsEvent> get _filtered {
    final q = _search.text.trim().toLowerCase();
    final rows = _events
        .where(
          (e) =>
              (_status == null || e.scheduleStatus == _status) &&
              (_host == null || e.organizationName == _host) &&
              (_category == null || e.category == _category) &&
              [
                e.title,
                e.organizationName,
                e.location,
                e.description,
                e.id,
                e.category,
              ].any((s) => s.toLowerCase().contains(q)),
        )
        .toList();
    rows.sort((a, b) {
      if (_sort == 'Most registrations') {
        final cmp = b.registrationCount.compareTo(a.registrationCount);
        if (cmp != 0) return cmp;
      }
      if (_sort == 'Most check-ins') {
        final cmp = b.attendanceCount.compareTo(a.attendanceCount);
        if (cmp != 0) return cmp;
      }
      if (a.startsAt == null && b.startsAt != null) return 1;
      if (a.startsAt != null && b.startsAt == null) return -1;
      if (a.startsAt != null && b.startsAt != null) {
        final cmp = a.startsAt!.compareTo(b.startsAt!);
        if (cmp != 0) return _sort == 'Latest first' ? -cmp : cmp;
      }
      return a.id.compareTo(b.id);
    });
    return rows;
  }

  BoxDecoration _surface() => BoxDecoration(
    color: Colors.white,
    border: Border.all(color: _stroke),
    borderRadius: BorderRadius.circular(16),
  );
  Widget _panel(Widget child) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(20),
    decoration: _surface(),
    child: child,
  );
  Widget _pill(OperationsEvent e) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
    decoration: BoxDecoration(
      color: _statusColor(e.scheduleStatus).withValues(alpha: .1),
      borderRadius: BorderRadius.circular(7),
    ),
    child: Text(
      _statusLabel(e.scheduleStatus),
      style: TextStyle(
        color: _statusColor(e.scheduleStatus),
        fontSize: 11,
        fontWeight: FontWeight.w700,
      ),
    ),
  );

  Widget _hero() => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(26),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(20),
      gradient: const LinearGradient(
        colors: [Color(0xFF0B3024), _forest, Color(0xFF287D55)],
      ),
    ),
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 18,
      runSpacing: 18,
      children: [
        const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'KAISA / LGU OPERATIONS / EVENTS',
              style: TextStyle(
                color: _gold,
                fontSize: 11,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.2,
              ),
            ),
            SizedBox(height: 9),
            Text(
              'Event Monitoring',
              style: TextStyle(
                color: Colors.white,
                fontSize: 30,
                fontWeight: FontWeight.w900,
              ),
            ),
            SizedBox(height: 6),
            Text(
              'Community programs, schedules and resident engagement.',
              style: TextStyle(color: Color(0xFFE2F0E6), fontSize: 13),
            ),
          ],
        ),
        OutlinedButton.icon(
          onPressed: _loading || _exporting ? null : _load,
          icon: const Icon(Icons.refresh),
          label: const Text('Refresh'),
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.white,
            side: const BorderSide(color: Colors.white54),
          ),
        ),
      ],
    ),
  );

  Widget _metrics() {
    int count(String s) => _events.where((e) => e.scheduleStatus == s).length;
    final metrics = <(String, int, IconData)>[
      ('Total events', _events.length, Icons.event_note_outlined),
      ('Upcoming', count('Upcoming'), Icons.event_available_outlined),
      ('Ongoing', count('Ongoing'), Icons.play_circle_outline),
      ('Completed by schedule', count('Completed'), Icons.task_alt),
      (
        'Registration records',
        _events.fold<int>(0, (s, e) => s + e.registrationCount),
        Icons.groups_outlined,
      ),
      (
        'Recorded check-ins',
        _events.fold<int>(0, (s, e) => s + e.attendanceCount),
        Icons.qr_code_scanner,
      ),
    ];
    return LayoutBuilder(
      builder: (context, c) {
        final columns = c.maxWidth >= 1200
            ? 6
            : c.maxWidth >= 700
            ? 3
            : c.maxWidth >= 410
            ? 2
            : 1;
        final width = (c.maxWidth - (columns - 1) * 12) / columns;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final m in metrics)
              SizedBox(
                width: width,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 132),
                  padding: const EdgeInsets.all(15),
                  decoration: _surface(),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(m.$3, color: _green, size: 21),
                      const SizedBox(height: 9),
                      Text(
                        '${m.$2}',
                        style: const TextStyle(
                          color: _forest,
                          fontSize: 27,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      Text(
                        m.$1,
                        style: const TextStyle(color: _muted, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _select(
    String label,
    String? value,
    List<String> values,
    ValueChanged<String?> changed,
  ) => SizedBox(
    width: 225,
    child: DropdownButtonFormField<String>(
      key: ValueKey('$label-$value'),
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        isDense: true,
      ),
      items: [
        DropdownMenuItem<String>(
          value: null,
          child: Text('All ${label.toLowerCase()}'),
        ),
        for (final v in values)
          DropdownMenuItem<String>(
            value: v,
            child: Text(
              label == 'Statuses' ? _statusLabel(v) : v,
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: changed,
    ),
  );

  Widget _filters() {
    final hosts = _events.map((e) => e.organizationName).toSet().toList()
      ..sort();
    final categories = _events.map((e) => e.category).toSet().toList()..sort();
    final statuses = _events.map((e) => e.scheduleStatus).toSet().toList()
      ..sort();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _search,
          onChanged: (_) => setState(() => _page = 0),
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: 'Search event, host, category or venue',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 13),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _select(
              'Statuses',
              _status,
              statuses,
              (v) => setState(() {
                _status = v;
                _page = 0;
              }),
            ),
            _select(
              'Hosts',
              _host,
              hosts,
              (v) => setState(() {
                _host = v;
                _page = 0;
              }),
            ),
            _select(
              'Categories',
              _category,
              categories,
              (v) => setState(() {
                _category = v;
                _page = 0;
              }),
            ),
            SizedBox(
              width: 225,
              child: DropdownButtonFormField<String>(
                key: ValueKey(_sort),
                initialValue: _sort,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Sort by',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: [
                  for (final s in [
                    'Soonest first',
                    'Latest first',
                    'Most registrations',
                    'Most check-ins',
                  ])
                    DropdownMenuItem(value: s, child: Text(s)),
                ],
                onChanged: (v) => setState(() {
                  _sort = v ?? 'Soonest first';
                  _page = 0;
                }),
              ),
            ),
            TextButton.icon(
              onPressed: () => setState(() {
                _search.clear();
                _status = null;
                _host = null;
                _category = null;
                _sort = 'Soonest first';
                _page = 0;
              }),
              icon: const Icon(Icons.filter_alt_off_outlined),
              label: const Text('Clear filters'),
            ),
          ],
        ),
      ],
    );
  }

  void _moveMonth(int delta) => setState(() {
    _month = DateTime.utc(_month.year, _month.month + delta);
    _day = _month;
  });
  Widget _calendar(List<OperationsEvent> rows) {
    final offset = _month.weekday - 1;
    final days = DateTime.utc(_month.year, _month.month + 1, 0).day;
    final slots = ((offset + days + 6) ~/ 7) * 7;
    final start = _month.subtract(Duration(days: offset));
    final daily = rows.where((e) => _sameDay(e.startsAt, _day)).toList();
    final unscheduled = rows.where((e) => e.startsAt == null).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 8,
          children: [
            Text(
              '${_months[_month.month - 1]} ${_month.year}',
              style: const TextStyle(
                fontSize: 21,
                fontWeight: FontWeight.w900,
                color: _ink,
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                OutlinedButton(
                  onPressed: () => setState(() {
                    _day = _today;
                    _month = DateTime.utc(_day.year, _day.month);
                  }),
                  child: const Text('Today'),
                ),
                IconButton(
                  tooltip: 'Previous month',
                  onPressed: () => _moveMonth(-1),
                  icon: const Icon(Icons.chevron_left),
                ),
                IconButton(
                  tooltip: 'Next month',
                  onPressed: () => _moveMonth(1),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, c) => SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: c.maxWidth < 650 ? 650 : c.maxWidth,
              child: Column(
                children: [
                  Row(
                    children: [
                      for (final d in [
                        'MON',
                        'TUE',
                        'WED',
                        'THU',
                        'FRI',
                        'SAT',
                        'SUN',
                      ])
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Text(
                              d,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 10,
                                color: _muted,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  for (int w = 0; w < slots ~/ 7; w++)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (int d = 0; d < 7; d++)
                          Expanded(
                            child: _dayCell(
                              start.add(Duration(days: w * 7 + d)),
                              rows,
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 15,
          runSpacing: 6,
          children: [
            for (final s in [
              'Upcoming',
              'Ongoing',
              'Completed',
              'Cancelled',
              'Unpublished',
              'Schedule unavailable',
            ])
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(width: 9, height: 9, color: _statusColor(s)),
                  const SizedBox(width: 5),
                  Text(
                    _statusLabel(s),
                    style: const TextStyle(fontSize: 11, color: _muted),
                  ),
                ],
              ),
          ],
        ),
        const Divider(height: 30),
        Text(
          '${_date(_day)} · ${daily.length} event(s)',
          style: const TextStyle(
            fontSize: 18,
            color: _ink,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 10),
        if (daily.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 15),
            child: Text(
              'No matching events start on this date.',
              style: TextStyle(color: _muted),
            ),
          ),
        for (final e in daily) _eventTile(e),
        if (unscheduled > 0)
          Text(
            '$unscheduled event(s) have no start date. See List view.',
            style: const TextStyle(color: _muted),
          ),
      ],
    );
  }

  Widget _dayCell(DateTime day, List<OperationsEvent> rows) {
    final selected = _sameDay(day, _day);
    final onMonth = day.month == _month.month && day.year == _month.year;
    final matches = rows.where((e) => _sameDay(e.startsAt, day)).toList();
    return Padding(
      padding: const EdgeInsets.all(2),
      child: Material(
        color: selected
            ? _soft
            : onMonth
            ? Colors.white
            : _paper,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(9),
          side: BorderSide(color: selected ? _green : _stroke),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => setState(() {
            _day = day;
            _month = DateTime.utc(day.year, day.month);
          }),
          child: SizedBox(
            height: 110,
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: _sameDay(day, _today)
                          ? _forest
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      '${day.day}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: _sameDay(day, _today)
                            ? Colors.white
                            : onMonth
                            ? _ink
                            : _muted,
                      ),
                    ),
                  ),
                  const SizedBox(height: 3),
                  for (final e in matches.take(2))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: Tooltip(
                        message: e.title,
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: _statusColor(
                              e.scheduleStatus,
                            ).withValues(alpha: .1),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            e.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: _statusColor(e.scheduleStatus),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (matches.length > 2)
                    Text(
                      '+${matches.length - 2} more',
                      style: const TextStyle(fontSize: 10, color: _muted),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _eventTile(OperationsEvent e) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: _stroke),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _details(e),
        child: Padding(
          padding: const EdgeInsets.all(15),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 6,
                children: [
                  Text(
                    e.title,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 16,
                      color: _ink,
                    ),
                  ),
                  _pill(e),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                '${e.organizationName} · ${e.category}',
                style: const TextStyle(color: _muted, fontSize: 12),
              ),
              if (!e.hasMatchedOrganization)
                Text(
                  _link(e),
                  style: const TextStyle(
                    color: Color(0xFFB45309),
                    fontSize: 11,
                  ),
                ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 16,
                runSpacing: 8,
                children: [
                  Text(_stamp(e.startsAt)),
                  Text(e.location),
                  Text('Registrations: ${e.registrationCount}'),
                  Text('Check-ins: ${e.attendanceCount}'),
                ],
              ),
              const SizedBox(height: 8),
              const Align(
                alignment: Alignment.centerRight,
                child: Text(
                  'View details →',
                  style: TextStyle(
                    color: _green,
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _list(List<OperationsEvent> rows) {
    final pages = (rows.length / _pageSize).ceil();
    final page = _page.clamp(0, pages == 0 ? 0 : pages - 1).toInt();
    return Column(
      children: [
        if (rows.isEmpty)
          const Padding(
            padding: EdgeInsets.all(20),
            child: Text('No matching event records.'),
          ),
        for (final e in rows.skip(page * _pageSize).take(_pageSize))
          _eventTile(e),
        if (pages > 1)
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              IconButton(
                onPressed: page > 0
                    ? () => setState(() => _page = page - 1)
                    : null,
                icon: const Icon(Icons.chevron_left),
              ),
              Text('Page ${page + 1} of $pages'),
              IconButton(
                onPressed: page + 1 < pages
                    ? () => setState(() => _page = page + 1)
                    : null,
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
      ],
    );
  }

  void _details(OperationsEvent e) => showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(e.title),
      content: SizedBox(
        width: 600,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _pill(e),
              const SizedBox(height: 14),
              for (final f in <(String, String)>[
                ('Event ID', e.id),
                ('Host organization', e.organizationName),
                ('Registry link', _link(e)),
                ('Category', e.category),
                ('Publication status', e.publicationStatus),
                ('Starts (PHT)', _stamp(e.startsAt)),
                ('Ends (PHT)', _stamp(e.endsAt)),
                ('Venue', e.location),
                ('Capacity', e.capacity?.toString() ?? 'Not provided'),
                ('Registration mode', e.registrationMode),
                ('Registration opens', _stamp(e.registrationOpensAt)),
                ('Registration closes', _stamp(e.registrationClosesAt)),
                ('Registration records', '${e.registrationCount}'),
                (
                  'Attendance tracking',
                  e.attendanceTracking == null
                      ? 'Unknown'
                      : e.attendanceTracking!
                      ? 'Enabled'
                      : 'Disabled',
                ),
                ('Recorded check-ins', _attendance(e)),
                ('Description', e.description),
                if (e.cancellationReason.isNotEmpty)
                  ('Cancellation reason', e.cancellationReason),
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        f.$1,
                        style: const TextStyle(color: _muted, fontSize: 11),
                      ),
                      const SizedBox(height: 3),
                      SelectableText(f.$2, style: const TextStyle(color: _ink)),
                    ],
                  ),
                ),
              const Divider(),
              const Text(
                'Read-only database snapshot. Completed means the scheduled end has passed. Check-ins are recorded instances, not independent proof of attendance.',
                style: TextStyle(color: _muted, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Close'),
        ),
      ],
    ),
  );

  // Built-in PDF fonts do not cover all Unicode. Preserve layout and disclose substitutions.
  String _pdfText(String text) =>
      text.replaceAll(RegExp(r'[^\x20-\x7E\n\r\t]'), '?');
  Future<void> _export(List<OperationsEvent> rows) async {
    if (_exporting || rows.isEmpty || _loading || _error != null) return;
    final snapshot = List<OperationsEvent>.of(rows);
    final filterDescription =
        'Status: ${_status ?? 'All'} | Host: ${_host ?? 'All'} | Category: ${_category ?? 'All'} | Search: ${_search.text.trim().isEmpty ? 'None' : _search.text.trim()}';
    final refreshed = _stamp(_refreshedAt);
    setState(() => _exporting = true);
    try {
      final doc = pw.Document(title: 'KAISA Live Event Monitoring');
      final green = PdfColor.fromHex('#00492C');
      doc.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4.landscape,
          margin: const pw.EdgeInsets.all(28),
          maxPages: 250,
          header: (_) => pw.Container(
            padding: const pw.EdgeInsets.all(12),
            color: green,
            child: pw.Text(
              'KAISA / OPERATIONS / EVENT MONITORING',
              style: pw.TextStyle(
                color: PdfColors.white,
                fontWeight: pw.FontWeight.bold,
                fontSize: 16,
              ),
            ),
          ),
          footer: (c) => pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                'Read-only monitoring report | PHT (UTC+8)',
                style: const pw.TextStyle(fontSize: 8),
              ),
              pw.Text(
                'Page ${c.pageNumber} of ${c.pagesCount}',
                style: const pw.TextStyle(fontSize: 8),
              ),
            ],
          ),
          build: (_) => [
            pw.SizedBox(height: 10),
            pw.Text(
              'Database snapshot: ${_pdfText(refreshed)} PHT | ${snapshot.length} filtered event(s)',
              style: const pw.TextStyle(fontSize: 10),
            ),
            pw.Text(
              _pdfText(filterDescription),
              style: const pw.TextStyle(fontSize: 9),
            ),
            pw.SizedBox(height: 8),
            pw.Text(
              'Registration records: ${snapshot.fold<int>(0, (s, e) => s + e.registrationCount)} | Recorded check-ins: ${snapshot.fold<int>(0, (s, e) => s + e.attendanceCount)}',
              style: const pw.TextStyle(fontSize: 10),
            ),
            pw.SizedBox(height: 10),
            pw.TableHelper.fromTextArray(
              headers: const [
                'Event ID / title',
                'Host / registry link',
                'Start / end (PHT)',
                'Schedule / publication',
                'Venue',
                'Registrations',
                'Check-ins',
              ],
              data: [
                for (final e in snapshot)
                  [
                    _pdfText('${e.id}\n${e.title}'),
                    _pdfText('${e.organizationName}\n${_link(e)}'),
                    _pdfText('${_stamp(e.startsAt)}\n${_stamp(e.endsAt)}'),
                    _pdfText(
                      '${_statusLabel(e.scheduleStatus)}\n${e.publicationStatus}',
                    ),
                    _pdfText(e.location),
                    '${e.registrationCount}',
                    '${e.attendanceCount}',
                  ],
              ],
              headerDecoration: pw.BoxDecoration(color: green),
              headerStyle: pw.TextStyle(
                color: PdfColors.white,
                fontSize: 8,
                fontWeight: pw.FontWeight.bold,
              ),
              cellStyle: const pw.TextStyle(fontSize: 8),
              cellPadding: const pw.EdgeInsets.all(5),
              oddRowDecoration: pw.BoxDecoration(
                color: PdfColor.fromHex('#F0F7F2'),
              ),
            ),
            pw.SizedBox(height: 10),
            pw.Text(
              'Includes all filtered records across dates, not only the selected calendar day. Completed indicates scheduled end, not proof of completion. Check-ins are recorded instances; tracking may be disabled. Unsupported PDF font characters are replaced with ?. Not official attendance evidence.',
              style: const pw.TextStyle(fontSize: 8),
            ),
          ],
        ),
      );
      final bytes = await doc.save();
      if (!mounted) return;
      final stamp = DateTime.now().toUtc().add(const Duration(hours: 8));
      await FileSaver.instance.saveFile(
        name:
            'KAISA_Events_${stamp.year}${stamp.month.toString().padLeft(2, '0')}${stamp.day.toString().padLeft(2, '0')}',
        bytes: bytes,
        fileExtension: 'pdf',
        mimeType: MimeType.pdf,
      );
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Event monitoring PDF export completed.'),
          ),
        );
    } catch (e) {
      if (kDebugMode) debugPrint('Event report export: $e');
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Unable to export the PDF. Please try again.'),
          ),
        );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _filtered;
    final unmatched = _events.where((e) => !e.hasMatchedOrganization).length;
    return Material(
      color: _paper,
      child: LayoutBuilder(
        builder: (context, bounds) => ListView(
          padding: EdgeInsets.all(bounds.maxWidth < 650 ? 14 : 24),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1440),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _hero(),
                    const SizedBox(height: 18),
                    if (_loading)
                      const Center(
                        child: Padding(
                          padding: EdgeInsets.all(40),
                          child: CircularProgressIndicator(),
                        ),
                      )
                    else if (_error != null)
                      _panel(
                        Column(
                          children: [
                            const Icon(
                              Icons.cloud_off_outlined,
                              color: _muted,
                              size: 32,
                            ),
                            const SizedBox(height: 12),
                            Text(_error!),
                            const SizedBox(height: 12),
                            OutlinedButton(
                              onPressed: _load,
                              child: const Text('Retry'),
                            ),
                          ],
                        ),
                      )
                    else ...[
                      _panel(
                        Row(
                          children: [
                            const Icon(Icons.storage_outlined, color: _green),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Live database · Read only\nLast refreshed: ${_stamp(_refreshedAt)} PHT',
                                style: const TextStyle(
                                  color: _ink,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      _metrics(),
                      const SizedBox(height: 10),
                      Text(
                        'Totals cover all returned events. Registration counts exclude cancelled registrations. Check-ins count records, not unique residents. All dates are in Philippine time.',
                        style: const TextStyle(color: _muted, fontSize: 12),
                      ),
                      if (unmatched > 0)
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: _panel(
                            Text(
                              '$unmatched event(s) lack a unique matching organization name. They remain included in citywide totals.',
                              style: const TextStyle(
                                color: Color(0xFFB45309),
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ),
                      const SizedBox(height: 18),
                      _panel(
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 16,
                              runSpacing: 10,
                              children: [
                                const Text(
                                  'Community Events',
                                  style: TextStyle(
                                    color: _ink,
                                    fontSize: 21,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                                OutlinedButton.icon(
                                  onPressed: rows.isEmpty || _exporting
                                      ? null
                                      : () => _export(rows),
                                  icon: const Icon(
                                    Icons.picture_as_pdf_outlined,
                                  ),
                                  label: Text(
                                    _exporting
                                        ? 'Exporting...'
                                        : 'Export filtered PDF',
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            _filters(),
                            const SizedBox(height: 14),
                            Wrap(
                              spacing: 12,
                              runSpacing: 8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                ChoiceChip(
                                  label: const Text('Calendar view'),
                                  avatar: const Icon(
                                    Icons.calendar_month,
                                    size: 18,
                                  ),
                                  selected: _calendarView,
                                  onSelected: (_) =>
                                      setState(() => _calendarView = true),
                                ),
                                ChoiceChip(
                                  label: const Text('List view'),
                                  avatar: const Icon(Icons.list, size: 18),
                                  selected: !_calendarView,
                                  onSelected: (_) =>
                                      setState(() => _calendarView = false),
                                ),
                                Text(
                                  '${rows.length} matching event(s)',
                                  style: const TextStyle(
                                    color: _muted,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                            const Divider(height: 28),
                            if (_events.isEmpty)
                              const Padding(
                                padding: EdgeInsets.all(20),
                                child: Text('No event records are available.'),
                              )
                            else if (_calendarView)
                              _calendar(rows)
                            else
                              _list(rows),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      const Text(
                        'Schedule and counts reflect the last successful refresh. Event moderation is handled separately. No records are modified from this workspace.',
                        style: TextStyle(color: _muted, fontSize: 12),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
