import '../../../core/widgets/chart_details_dialog.dart';
import '../../../core/search/search_query.dart';
import '../../../core/services/kaisa_pdf_report.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:file_saver/file_saver.dart';

import 'package:fl_chart/fl_chart.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/database_reconciler.dart';
import '../community_affairs/verification_review_design.dart';
import 'operations_event_details_dialog.dart';
import 'operations_data_service.dart';
import 'operations_event_model.dart';

const _forest = Color(0xFF00492C);
const _green = Color(0xFF237A50);
const _paper = Color(0xFFF6F8F5);
const _ink = Color(0xFF173D2B);
const _muted = Color(0xFF687B70);
const _stroke = Color(0xFFE2EBE4);
const _soft = Color(0xFFEAF5EE);

class EventMonitoringPage extends StatefulWidget {
  const EventMonitoringPage({
    super.key,
    this.loadEvents,
    this.loadDetails,
    this.loadFeedback,
  });
  final Future<List<OperationsEvent>> Function()? loadEvents;
  final OperationsEventDetailLoader? loadDetails;
  final OperationsEventFeedbackLoader? loadFeedback;

  @override
  State<EventMonitoringPage> createState() => _EventMonitoringPageState();
}

class _EventMonitoringPageState extends State<EventMonitoringPage> {
  final _search = TextEditingController();
  final _dialogRevision = ValueNotifier<int>(0);
  DatabaseReconciler? _reconciler;
  bool _dayOpen = false;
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
    if (widget.loadEvents == null) {
      _reconciler = DatabaseReconciler(
        client: Supabase.instance.client,
        tables: const {
          'kaisa_events': null,
          'kaisa_organizations': null,
          'kaisa_event_registrations': null,
          'kaisa_event_attendance': null,
        },
        refresh: () async {
          if (!_loading) await _load(background: true);
        },
        visible: () =>
            mounted && (_dayOpen || ModalRoute.isCurrentOf(context) != false),
      );
    }
  }

  @override
  void dispose() {
    _reconciler?.dispose();
    _dialogRevision.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool background = false}) async {
    final request = ++_request;
    if (!background) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final rows =
          await (widget.loadEvents ??
              OperationsDataService.instance.fetchEvents)();
      if (!mounted || request != _request) return;
      setState(() {
        _events = rows;
        _error = null;
        _refreshedAt = DateTime.now().toUtc().add(const Duration(hours: 8));
        if (!rows.any((e) => e.scheduleStatus == _status)) _status = null;
        if (!rows.any((e) => e.organizationName == _host)) _host = null;
        if (!rows.any((e) => e.category == _category)) _category = null;
        if (!background) _page = 0;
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
      _dialogRevision.value++;
    } catch (error) {
      if (kDebugMode) debugPrint('Event monitoring: $error');
      if (!mounted || request != _request) return;
      setState(() {
        _events = const [];
        _refreshedAt = null;
        _error =
            'Unable to load live events. Check your Operations account and connection, then retry.';
        _loading = false;
      });
      _dialogRevision.value++;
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
    'Cancelled' => const Color(0xFFB42318),
    'On Hold' => const Color(0xFFB45309),
    'Unpublished' => const Color(0xFF896300),
    _ => _muted,
  };
  String _statusLabel(String s) =>
      s == 'Completed' ? 'Completed by schedule' : s;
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
              SearchQuery(q).matches([
                e.title,
                e.organizationName,
                e.location,
                e.description,
                e.id,
                e.category,
              ]),
        )
        .toList();
    rows.sort((a, b) {
      if (_sort == 'Most registrations') {
        final cmp = b.registrationCount.compareTo(a.registrationCount);
        if (cmp != 0) return cmp;
      }
      if (_sort == 'Highest attendance') {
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
  Widget _panel(Widget child) => Material(
    color: Colors.white,
    shape: RoundedRectangleBorder(
      side: const BorderSide(color: _stroke),
      borderRadius: BorderRadius.circular(9),
    ),
    clipBehavior: Clip.antiAlias,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: SizedBox(width: double.infinity, child: child),
    ),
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

  Widget _actions(List<OperationsEvent> rows) => Wrap(
    spacing: 10,
    runSpacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      OutlinedButton.icon(
        onPressed: _loading || _exporting ? null : _load,
        icon: const Icon(Icons.refresh),
        label: const Text('Refresh'),
      ),
      FilledButton.icon(
        onPressed: _loading || _exporting || rows.isEmpty || _error != null
            ? null
            : () => _export(rows),
        icon: const Icon(Icons.picture_as_pdf_outlined),
        label: const Text('Export Filtered PDF'),
      ),
      if (_refreshedAt != null)
        Text(
          'Last refreshed ${_stamp(_refreshedAt)} PHT',
          style: Theme.of(context).textTheme.bodySmall,
        ),
    ],
  );

  Widget _metrics() {
    int count(String s) => _events.where((e) => e.scheduleStatus == s).length;
    final metrics = <(String, int)>[
      ('Total events', _events.length),
      ('Upcoming', count('Upcoming')),
      ('Ongoing', count('Ongoing')),
      ('Completed', count('Completed')),
      (
        'Registrations',
        _events.fold<int>(0, (sum, event) => sum + event.registrationCount),
      ),
    ];
    return LayoutBuilder(
      builder: (context, c) {
        final columns = c.maxWidth >= 850
            ? 5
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
                  constraints: const BoxConstraints(minHeight: 80),
                  padding: const EdgeInsets.all(15),
                  decoration: _surface(),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        m.$1,
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                      Text(
                        '${m.$2}',
                        style: const TextStyle(
                          color: _forest,
                          fontSize: 27,
                          fontWeight: FontWeight.w900,
                        ),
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
              'Organizations',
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
                    'Highest attendance',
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
              width: c.maxWidth < 360 ? 360 : c.maxWidth,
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
              'On Hold',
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
    final held = matches.any((event) => event.scheduleStatus == 'On Hold');
    final cancelled = matches.any((event) => event.scheduleStatus == 'Cancelled');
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
          key: ValueKey('operations-day-${day.year}-${day.month}-${day.day}'),
          onTap: () => _openDay(day),
          child: SizedBox(
            height: 76,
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
                  if (matches.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: selected ? _forest : _soft,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '${matches.length} ${matches.length == 1 ? 'event' : 'events'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: selected ? Colors.white : _forest,
                        ),
                      ),
                    ),
                  if (held || cancelled)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (held) Icon(Icons.circle, size: 7, color: _statusColor('On Hold')),
                        if (held && cancelled) const SizedBox(width: 4),
                        if (cancelled) Icon(Icons.circle, size: 7, color: _statusColor('Cancelled')),
                      ],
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
      color: e.scheduleStatus == 'Cancelled' || e.scheduleStatus == 'On Hold'
          ? Color.alphaBlend(_statusColor(e.scheduleStatus).withValues(alpha: .05), Colors.white)
          : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: e.scheduleStatus == 'Cancelled' || e.scheduleStatus == 'On Hold'
              ? _statusColor(e.scheduleStatus)
              : _stroke,
        ),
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
                  Text('Attended: ${e.attendanceCount}'),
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

  Future<void> _details(OperationsEvent event, {bool fromDay = false}) async {
    final close = await showDialog<bool>(
      context: context,
      builder: (_) => OperationsEventDetailsDialog(
        eventId: event.id,
        title: event.title,
        loadDetails: widget.loadDetails,
        loadFeedback: widget.loadFeedback,
        allowUnpublished: true,
        onDecision: () => _load(background: true),
        backLabel: fromDay ? 'Back to Day Schedule' : null,
        exportReport: (current) => _export(
          [current],
          scope: 'Event report',
          filePrefix: 'Event_Report',
        ),
      ),
    );
    if (mounted && fromDay && close == true)
      Navigator.of(context, rootNavigator: true).pop();
  }

  Future<void> _openDay(DateTime day) async {
    if (_dayOpen) return;
    setState(() {
      _day = day;
      _month = DateTime.utc(day.year, day.month);
      _dayOpen = true;
    });
    try {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => ValueListenableBuilder<int>(
          valueListenable: _dialogRevision,
          builder: (_, revision, child) {
            final events = _filtered
                .where((e) => _sameDay(e.startsAt, day))
                .toList();
            final hosts = events.map((e) => e.organizationName).toSet().length;
            return VerificationReviewDialog(
              width: 760,
              icon: Icons.calendar_month_outlined,
              title: MaterialLocalizations.of(
                dialogContext,
              ).formatFullDate(day),
              subtitle:
                  '${events.length} scheduled ${events.length == 1 ? 'event' : 'events'} across $hosts ${hosts == 1 ? 'organization' : 'organizations'}',
              onClose: () => Navigator.of(dialogContext).pop(),
              actions: [
                OutlinedButton.icon(
                  onPressed: events.isEmpty || _exporting
                      ? null
                      : () => _export(
                          events,
                          scope: 'Day schedule · ${_date(day)}',
                          filePrefix: 'Day_Schedule',
                        ),
                  icon: const Icon(Icons.picture_as_pdf_outlined),
                  label: const Text('Export Day Sheet (PDF)'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('Close'),
                ),
              ],
              body: _error != null
                  ? Text(_error!)
                  : events.isEmpty
                  ? const Text('No matching events start on this date.')
                  : Column(
                      children: [
                        for (final event in events) ...[
                          ListTile(
                            title: Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [Text(event.title), _pill(event)],
                            ),
                            contentPadding: EdgeInsets.zero,
                            subtitle: Text(
                              '${event.organizationName} · ${event.category}\n'
                              '${_time(event.startsAt)} · ${event.location} · ${event.registrationCount} registered',
                            ),
                            trailing: TextButton(
                              onPressed: () => _details(event, fromDay: true),
                              child: const Text('View details'),
                            ),
                            onTap: () => _details(event, fromDay: true),
                          ),
                          const Divider(height: 1),
                        ],
                      ],
                    ),
            );
          },
        ),
      );
    } finally {
      if (mounted) setState(() => _dayOpen = false);
    }
  }

  Future<void> _export(
    List<OperationsEvent> rows, {
    String scope = 'Filtered events',
    String filePrefix = 'Events',
  }) async {
    if (_exporting || rows.isEmpty || _loading || _error != null) return;
    final snapshot = List<OperationsEvent>.of(rows);
    final filterDescription =
        'Status: ${_status ?? 'All'} | Host: ${_host ?? 'All'} | Category: ${_category ?? 'All'} | Search: ${_search.text.trim().isEmpty ? 'None' : _search.text.trim()}';
    setState(() => _exporting = true);
    _dialogRevision.value++;
    try {
      final bytes = await KaisaPdfReport.build(
        category: 'LGU Operations Administration',
        title: 'Live Event Monitoring',
        preparedBy: KaisaPdfReport.preparedBy(
          Supabase.instance.client.auth.currentUser,
          'Operations Administrator',
        ),
        scope: '$scope | $filterDescription',
        headings: const [
          'Event ID / title',
          'Host / registry link',
          'Start / end (PHT)',
          'Schedule / publication',
          'Venue',
          'Registrations',
          'Attendance',
        ],
        rows: [
          for (final e in snapshot)
            [
              '${e.id}\n${e.title}',
              '${e.organizationName}\n${_link(e)}',
              '${KaisaPdfReport.date(e.startsAt, withTime: true)}\n${KaisaPdfReport.date(e.endsAt, withTime: true)}',
              '${_statusLabel(e.scheduleStatus)}\n${e.publicationStatus}',
              e.location,
              '${e.registrationCount}',
              '${e.attendanceCount}',
            ],
        ],
        summary: {
          'Filtered events': '${snapshot.length}',
          'Registration records':
              '${snapshot.fold<int>(0, (s, e) => s + e.registrationCount)}',
          'Recorded attendance':
              '${snapshot.fold<int>(0, (s, e) => s + e.attendanceCount)}',
        },
        notes: [
          if (_refreshedAt != null)
            'Database snapshot: ${KaisaPdfReport.date(_refreshedAt, withTime: true)} PHT.',
          'Attendance counts recorded attendance instances. Completed events are past their scheduled end.',
        ],
      );
      if (!mounted) return;
      final stamp = DateTime.now().toUtc().add(const Duration(hours: 8));
      await FileSaver.instance.saveFile(
        name:
            'KAISA_${filePrefix}_${stamp.year}${stamp.month.toString().padLeft(2, '0')}${stamp.day.toString().padLeft(2, '0')}',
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
      if (mounted) {
        setState(() => _exporting = false);
        _dialogRevision.value++;
      }
    }
  }

  Widget _insights(List<OperationsEvent> rows) {
    final statuses = <String, int>{};
    final hosts = <String, int>{};
    for (final event in rows) {
      statuses.update(
        event.scheduleStatus,
        (count) => count + 1,
        ifAbsent: () => 1,
      );
      if (event.hasMatchedOrganization) {
        hosts.update(
          event.organizationName,
          (count) => count + 1,
          ifAbsent: () => 1,
        );
      }
    }

    void openStatus(String status) {
      final matched = rows
          .where((event) => event.scheduleStatus == status)
          .toList();
      showChartDetails(
        context,
        title: status,
        subtitle: 'Events in the current calendar and filters.',
        rows: [
          for (final event in matched)
            (
              title: event.title,
              value: event.scheduleStatus,
              subtitle: event.organizationName,
            ),
        ],
        icon: Icons.event_outlined,
        onOpen: (index) => _details(matched[index]),
      );
    }

    final leadingHosts = hosts.entries.toList()
      ..sort((a, b) {
        final rank = b.value.compareTo(a.value);
        return rank == 0 ? a.key.compareTo(b.key) : rank;
      });
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        _panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              Text('Event Status Breakdown', style: textTheme.titleLarge),
              if (rows.isEmpty)
                const Text('No events match these filters.')
              else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 12,
                  children: [
                    SizedBox(
                      width: 80,
                      height: 80,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          PieChart(
                            PieChartData(
                              centerSpaceRadius: 24,
                              sectionsSpace: 1,
                              pieTouchData: PieTouchData(
                                touchCallback: (event, response) {
                                  final index = response
                                      ?.touchedSection
                                      ?.touchedSectionIndex;
                                  if (event is FlTapUpEvent &&
                                      index != null &&
                                      index >= 0 &&
                                      index < statuses.length) {
                                    openStatus(statuses.keys.elementAt(index));
                                  }
                                },
                              ),
                              sections: [
                                for (final status in statuses.entries)
                                  PieChartSectionData(
                                    value: status.value.toDouble(),
                                    color: _statusColor(status.key),
                                    radius: 9,
                                    showTitle: false,
                                  ),
                              ],
                            ),
                          ),
                          Text('${rows.length}', style: textTheme.titleMedium),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Column(
                        spacing: 9,
                        children: [
                          for (final status in statuses.entries)
                            chartDrilldown(
                              onTap: () => openStatus(status.key),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                spacing: 4,
                                children: [
                                  Text(
                                    '${status.key} · ${status.value} (${(100 * status.value / rows.length).round()}%)',
                                    style: textTheme.labelSmall,
                                  ),
                                  LinearProgressIndicator(
                                    value: status.value / rows.length,
                                    color: _statusColor(status.key),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
        _panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              Text('Top Hosting Organizations', style: textTheme.titleLarge),
              if (leadingHosts.isEmpty)
                const Text('No uniquely matched hosts in these results.'),
              for (final host in leadingHosts.take(3))
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(host.key),
                  trailing: Text(
                    '${host.value} ${host.value == 1 ? 'event' : 'events'}',
                    style: textTheme.labelMedium,
                  ),
                  onTap: () => setState(() {
                    _host = host.key;
                    _page = 0;
                  }),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _scheduleWorkspace(List<OperationsEvent> rows) {
    final calendar = _panel(_calendar(rows));
    final insights = _insights(rows);
    return LayoutBuilder(
      builder: (context, bounds) {
        if (bounds.maxWidth < 790) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [calendar, insights],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 14,
          children: [
            Expanded(flex: 3, child: calendar),
            Expanded(flex: 2, child: insights),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = _filtered;
    final daily = rows.where((e) => _sameDay(e.startsAt, _day)).toList();
    return Material(
      color: const Color(0xfff9f9ff),
      child: LayoutBuilder(
        builder: (context, bounds) => ListView(
          padding: EdgeInsets.all(bounds.maxWidth < 650 ? 14 : 24),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1440),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 16,
                  children: [
                    _actions(rows),
                    if (_loading) const LinearProgressIndicator(),
                    if (_error != null)
                      _panel(
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 8,
                          children: [
                            Text(_error!),
                            OutlinedButton(
                              onPressed: _load,
                              child: const Text('Retry'),
                            ),
                          ],
                        ),
                      )
                    else if (!_loading) ...[
                      _metrics(),
                      _panel(
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 10,
                          children: [
                            _filters(),
                            Wrap(
                              spacing: 10,
                              runSpacing: 8,
                              children: [
                                ChoiceChip(
                                  label: const Text('Calendar'),
                                  avatar: const Icon(
                                    Icons.calendar_month_outlined,
                                    size: 17,
                                  ),
                                  selected: _calendarView,
                                  onSelected: (_) =>
                                      setState(() => _calendarView = true),
                                ),
                                ChoiceChip(
                                  label: const Text('List'),
                                  avatar: const Icon(
                                    Icons.view_list_outlined,
                                    size: 17,
                                  ),
                                  selected: !_calendarView,
                                  onSelected: (_) =>
                                      setState(() => _calendarView = false),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      if (_calendarView) ...[
                        _scheduleWorkspace(rows),
                        Text(
                          '${_date(_day)} · ${daily.length} ${daily.length == 1 ? 'event' : 'events'}',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        if (daily.isEmpty)
                          const Text('No matching events start on this date.'),
                        LayoutBuilder(
                          builder: (context, available) {
                            final width = available.maxWidth >= 680
                                ? (available.maxWidth - 12) / 2
                                : available.maxWidth;
                            return Wrap(
                              spacing: 12,
                              children: [
                                for (final event in daily)
                                  SizedBox(
                                    width: width,
                                    child: _eventTile(event),
                                  ),
                              ],
                            );
                          },
                        ),
                      ] else
                        _panel(_list(rows)),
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
