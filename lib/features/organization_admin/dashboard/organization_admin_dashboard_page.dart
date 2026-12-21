import '../invitations/kaisa_org_admin_gate.dart';
import '../../../core/services/kaisa_pdf_report.dart';
import '../../../core/widgets/chart_details_dialog.dart';
import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:printing/printing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/database_reconciler.dart';
import '../../resident/events/kaisa_events_repository.dart';
import '../../resident/widgets/kaisa_resident_design.dart';

typedef _EventReview = ({
  String title,
  int rating,
  String comment,
  DateTime createdAt,
});

class KaisaOrgAdminDashboardPage extends StatefulWidget {
  const KaisaOrgAdminDashboardPage({super.key});
  @override
  State<KaisaOrgAdminDashboardPage> createState() =>
      _KaisaOrgAdminDashboardPageState();
}

class _KaisaOrgAdminDashboardPageState
    extends State<KaisaOrgAdminDashboardPage> {
  static const gold = Color(0xFFFDBC19);
  static const blue = Color(0xFFB5C3DA);
  static const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  Color get ink => Theme.of(context).colorScheme.onSurface;
  Color get muted => Theme.of(context).colorScheme.onSurfaceVariant;
  ColorScheme get colors => Theme.of(context).colorScheme;
  bool get isDark => colors.brightness == Brightness.dark;
  Color get canvas => isDark
      ? Theme.of(context).scaffoldBackgroundColor
      : const Color(0xFFF9F9FF);
  Color get soft =>
      isDark ? colors.surfaceContainerLow : const Color(0xFFF0F3FF);
  Color get line => isDark ? colors.outlineVariant : const Color(0xFFD3DAEA);
  Color get green => isDark ? colors.primary : KaisaResidentDesign.forest;
  Color get onGreen => isDark ? colors.onPrimary : Colors.white;
  final db = Supabase.instance.client;
  List<Map<String, dynamic>> orgs = [], schedule = [];
  Map<String, dynamic>? data;
  String? orgId, error, scheduleError, _routeId;
  bool loading = true, exporting = false, _started = false;
  int _request = 0, period = 1;
  DateTime? updatedAt;
  String? selectedReportEvent;
  int reportMonthOffset = 0;
  bool categoryByAttendance = false;
  List<_EventReview> feedback = [];
  bool feedbackLoading = false, feedbackUnavailable = false;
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
        'kaisa_organization_memberships': null,
      },
      refresh: () async {
        if (!loading && !exporting && !feedbackLoading) await _refresh();
      },
      visible: () => mounted && ModalRoute.isCurrentOf(context) != false,
    );
  }

  @override
  void dispose() {
    _reconciler?.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final requested = GoRouterState.of(
      context,
    ).uri.queryParameters['organizationId'];
    if (!_started || requested != _routeId) {
      _started = true;
      _routeId = requested;
      // Invalidate requests immediately and hide the previous organization's data.
      final token = ++_request;
      loading = true;
      data = null;
      schedule = [];
      error = null;
      scheduleError = null;
      feedback = [];
      feedbackLoading = false;
      feedbackUnavailable = false;
      updatedAt = null;
      selectedReportEvent = null;
      reportMonthOffset = 0;
      orgId = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && token == _request) _init(requested, token);
      });
    }
  }

  List<Map<String, dynamic>> _rows(Object? raw) =>
      (raw as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();

  Future<void> _init(String? requested, int token) async {
    try {
      final items = _rows(await db.rpc('kaisa_admin_my_organizations'));
      if (!mounted || token != _request) return;
      final chosen = items.isEmpty
          ? null
          : items.any((e) => '${e['id']}' == requested)
          ? requested
          : items.first['id'].toString();
      setState(() {
        orgs = items;
        orgId = chosen;
        loading = chosen != null;
      });
      if (chosen != null) await _refresh();
    } catch (e) {
      if (!mounted || token != _request) return;
      debugPrint('KAISA organization lookup: $e');
      setState(() {
        error = 'Unable to load organizations.';
        loading = false;
        orgs = [];
      });
    }
  }

  void _retry() {
    if (orgId != null) {
      _refresh();
      return;
    }
    final token = ++_request;
    setState(() {
      loading = true;
      error = null;
    });
    _init(_routeId, token);
  }

  Future<void> _refresh() async {
    final id = orgId;
    if (id == null) return;
    final token = ++_request;
    setState(() {
      loading = true;
      error = null;
      scheduleError = null;
      data = null;
      schedule = [];
      feedback = [];
      feedbackLoading = true;
      feedbackUnavailable = false;
    });
    try {
      final raw = await db.rpc(
        'kaisa_admin_overview',
        params: {'p_organization_id': id},
      );
      if (!mounted || token != _request) return;
      final overview = Map<String, dynamic>.from(raw as Map);
      List<Map<String, dynamic>> rows = [];
      String? warning;
      try {
        rows = _rows(
          await db.rpc(
            'kaisa_admin_event_schedule',
            params: {'p_organization_id': id},
          ),
        );
      } catch (e) {
        debugPrint('KAISA schedule: $e');
        warning =
            'Schedule data unavailable. Overview records are used where possible.';
      }
      if (!mounted || token != _request) return;
      setState(() {
        data = overview;
        schedule = rows;
        scheduleError = warning;
        updatedAt = DateTime.now();
        loading = false;
      });
      await _loadFeedback(token);
    } catch (e) {
      if (!mounted || token != _request) return;
      debugPrint('KAISA dashboard: $e');
      setState(() {
        error = 'Unable to load organization analytics.';
        loading = false;
      });
    }
  }

  Future<void> _loadFeedback(int token) async {
    final now = _now;
    final recent =
        events
            .where(
              (e) =>
                  _identified(e) &&
                  e['status'] == 'published' &&
                  _complete(e, now),
            )
            .toList()
          ..sort(
            (a, b) => _date(b, 'ends_at')!.compareTo(_date(a, 'ends_at')!),
          );
    final batches = await Future.wait(
      recent.take(6).map((event) async {
        final id = _id(event)!;
        try {
          final rows = await KaisaEventsRepository.instance.getVerifiedFeedback(
            id,
          );
          return rows
              ?.map<_EventReview>(
                (row) => (
                  title: _name(event),
                  rating: row['rating'] as int,
                  comment: (row['feedback'] as String).trim(),
                  createdAt: DateTime.parse(row['created_at'] as String),
                ),
              )
              .toList();
        } catch (_) {
          return null;
        }
      }),
    );
    if (!mounted || token != _request) return;
    final reviews = [
      for (final batch in batches)
        if (batch != null) ...batch,
    ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    setState(() {
      feedback = reviews;
      feedbackUnavailable =
          scheduleError != null || batches.any((batch) => batch == null);
      feedbackLoading = false;
    });
  }

  String get orgName {
    for (final org in orgs) {
      if ('${org['id']}' == orgId) return '${org['name'] ?? 'Organization'}';
    }
    return 'Organization';
  }

  void _go(String path, {String? eventId}) {
    final id = orgId;
    if (id == null) return;
    context.go(
      Uri(
        path: path,
        queryParameters: {
          'organizationId': id,
          if (eventId != null && eventId.isNotEmpty) 'eventId': eventId,
        },
      ).toString(),
    );
  }

  String? _id(Map<String, dynamic> e) => e['event_id']?.toString();
  String _name(Map<String, dynamic> e) =>
      '${e['title'] ?? e['event'] ?? 'Untitled event'}';
  DateTime? _date(Map<String, dynamic> e, String field) =>
      DateTime.tryParse('${e[field] ?? ''}')?.toLocal();
  int? _count(Object? value) {
    final n = num.tryParse('${value ?? ''}');
    return n == null || !n.isFinite || n < 0 || n != n.roundToDouble()
        ? null
        : n.toInt();
  }

  String _fmt(Object? v) => _count(v)?.toString() ?? '—';
  String _day(DateTime? d) =>
      d == null ? 'Date TBA' : '${months[d.month - 1]} ${d.day}, ${d.year}';
  String _month(DateTime d) => '${months[d.month - 1]} ${d.year}';
  DateTime get _now => DateTime.now();
  DateTime get _from => DateTime(_now.year, _now.month - period + 1);
  String get _range => '${_month(_from)} – ${_month(_now)}';
  bool _cancelled(Map<String, dynamic> e) =>
      ['cancelled', 'canceled'].contains('${e['status'] ?? ''}'.toLowerCase());
  bool _complete(Map<String, dynamic> e, DateTime now) {
    final s = _date(e, 'starts_at'), end = _date(e, 'ends_at');
    return !_cancelled(e) &&
        e['status'] != 'draft' &&
        s != null &&
        end != null &&
        !end.isBefore(s) &&
        !now.isBefore(end);
  }

  bool _inRange(Map<String, dynamic> e, DateTime start, DateTime now) {
    final d = _date(e, 'starts_at');
    return !_cancelled(e) &&
        e['status'] != 'draft' &&
        d != null &&
        !d.isBefore(start) &&
        !d.isAfter(now);
  }

  List<Map<String, dynamic>> get events {
    // Merge by event_id, preferring non-null schedule fields. Do not sum the same event twice.
    final merged = <String, Map<String, dynamic>>{};
    final unkeyedOverview = <Map<String, dynamic>>[];
    final unkeyedSchedule = <Map<String, dynamic>>[];
    final raw = data?['event_summary'];
    if (raw is List) {
      for (final e in _rows(raw)) {
        final id = _id(e);
        if (id == null || id.isEmpty) {
          unkeyedOverview.add(e);
        } else {
          merged[id] = e;
        }
      }
    }
    for (final e in schedule) {
      final id = _id(e);
      if (id == null || id.isEmpty) {
        unkeyedSchedule.add(e);
        continue;
      }
      merged[id] = {
        ...?merged[id],
        for (final p in e.entries)
          if (p.value != null) p.key: p.value,
      };
    }
    // Rows without identifiers cannot be reliably deduplicated across sources.
    // Prefer schedule rows, if present; they are never included in numerical totals.
    return [
      ...merged.values,
      ...(schedule.isNotEmpty ? unkeyedSchedule : unkeyedOverview),
    ];
  }

  List<Map<String, dynamic>> get periodEvents {
    final now = _now, from = _from;
    return events.where((e) => _inRange(e, from, now)).toList();
  }

  bool _identified(Map<String, dynamic> e) => (_id(e) ?? '').isNotEmpty;
  int? _sum(List<Map<String, dynamic>> rows, String field) {
    if (rows.any((e) => !_identified(e) || _count(e[field]) == null))
      return null;
    return rows.fold<int>(0, (sum, e) => sum + _count(e[field])!);
  }

  ({int registered, int attended, int included, int excluded}) _turnout(
    List<Map<String, dynamic>> rows,
  ) {
    var registered = 0, attended = 0, included = 0, excluded = 0;
    final now = _now;
    for (final e in rows) {
      if (!_complete(e, now)) {
        // Ongoing events are not part of final turnout; unknown end dates are excluded.
        final end = _date(e, 'ends_at'), start = _date(e, 'starts_at');
        if (end == null || (start != null && end.isBefore(start))) excluded++;
        continue;
      }
      final r = _count(e['registered']), a = _count(e['present']);
      if (!_identified(e) || r == null || a == null || a > r) {
        excluded++;
        continue;
      }
      registered += r;
      attended += a;
      included++;
    }
    return (
      registered: registered,
      attended: attended,
      included: included,
      excluded: excluded,
    );
  }

  String _rate(List<Map<String, dynamic>> rows) {
    final t = _turnout(rows);
    return t.registered == 0
        ? '—'
        : '${(100 * t.attended / t.registered).toStringAsFixed(1)}%';
  }

  String _status(Map<String, dynamic> e) {
    if (_cancelled(e)) return 'Cancelled';
    if (e['status'] == 'draft') return 'Draft';
    final now = _now, start = _date(e, 'starts_at'), end = _date(e, 'ends_at');
    if (start == null) return 'Date TBA';
    if (_complete(e, now)) return 'Completed';
    if (!now.isBefore(start))
      return end == null || end.isBefore(start) ? 'End time TBA' : 'Ongoing';
    final cap = _count(e['capacity']), registered = _count(e['registered']);
    if (cap != null && cap > 0 && registered != null && registered >= cap)
      return 'Full';
    // A future event does not necessarily have open registration.
    final opens = _date(e, 'registration_opens_at'),
        closes = _date(e, 'registration_closes_at');
    if (opens != null &&
        closes != null &&
        !now.isBefore(opens) &&
        now.isBefore(closes))
      return 'Open';
    return 'Upcoming';
  }

  TextStyle _heading(double size) => KaisaTypography.heading(
    TextStyle(color: ink, fontSize: size, fontWeight: FontWeight.w600),
  );
  BoxDecoration _surface() => BoxDecoration(
    color: isDark ? colors.surface : Colors.white,
    borderRadius: BorderRadius.circular(8),
    border: Border.all(color: line),
    boxShadow: const [
      BoxShadow(color: Color(0x09000000), blurRadius: 8, offset: Offset(0, 2)),
    ],
  );
  ButtonStyle _primary() => FilledButton.styleFrom(
    backgroundColor: green,
    foregroundColor: onGreen,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
  );
  Widget _panel(
    String title,
    String subtitle,
    Widget child, {
    Widget? action,
  }) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(24),
    decoration: _surface(),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: _heading(20)),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: TextStyle(color: muted, fontSize: 13, height: 1.4),
                  ),
                ],
              ),
            ),
            if (action != null) ...[const SizedBox(width: 8), action],
          ],
        ),
        const SizedBox(height: 20),
        child,
      ],
    ),
  );
  Widget _pairedPanels(Widget first, Widget second) => LayoutBuilder(
    builder: (_, constraints) {
      if (constraints.maxWidth < 860) {
        return Column(children: [first, const SizedBox(height: 24), second]);
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: first),
          const SizedBox(width: 24),
          Expanded(child: second),
        ],
      );
    },
  );

  Widget _metric(
    String label,
    String value,
    String hint,
    IconData icon, {
    Widget? footer,
    bool warm = false,
    VoidCallback? onTap,
  }) => chartDrilldown(
    onTap: onTap,
    child: Container(
      constraints: const BoxConstraints(minHeight: 184),
      padding: const EdgeInsets.all(20),
      decoration: _surface().copyWith(
        border: Border(top: BorderSide(color: warm ? gold : green, width: 3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 14,
                    color: muted,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: warm
                      ? gold.withValues(alpha: .23)
                      : green.withValues(alpha: .14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  icon,
                  color: warm && isDark ? gold : green,
                  size: 20,
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Text(value, style: _heading(36)),
          const SizedBox(height: 4),
          Text(
            hint,
            style: TextStyle(color: muted, fontSize: 13, height: 1.45),
          ),
          const SizedBox(height: 14),
          if (footer != null) footer,
        ],
      ),
    ),
  );
  Widget _smallNote(String s) =>
      Text(s, style: TextStyle(color: muted, fontSize: 11, height: 1.35));
  Widget _snapshot() {
    final rows = periodEvents;
    final turnout = _turnout(rows);
    final rated = feedback.length;
    final average = rated == 0
        ? '—'
        : '${(feedback.fold<int>(0, (total, row) => total + row.rating) / rated).toStringAsFixed(1)} / 5';
    final cards = [
      _metric(
        'Recorded Attendances',
        _fmt(_sum(rows, 'present')),
        'Event check-ins in the selected period',
        Icons.groups_outlined,
        footer: _smallNote(_range),
        onTap: () =>
            _eventChartDetails('Recorded Attendances', rows, 'present'),
      ),
      _metric(
        'Attendance Turnout Rate',
        _rate(rows),
        '${turnout.attended} of ${turnout.registered} registered attended',
        Icons.how_to_reg_outlined,
        footer: _smallNote('Across ${turnout.included} completed events'),
      ),
      _metric(
        'Events with Attendance',
        _fmt(
          _sum(rows, 'present') == null
              ? null
              : rows.where((row) => (_count(row['present']) ?? 0) > 0).length,
        ),
        'Events with at least one recorded check-in',
        Icons.event_available_outlined,
        footer: _smallNote(_range),
        onTap: _sum(rows, 'present') == null
            ? null
            : () => _eventChartDetails(
                'Events with Attendance',
                rows.where((row) => (_count(row['present']) ?? 0) > 0).toList(),
                null,
              ),
      ),
      _metric(
        'Recent Event Rating',
        average,
        'Verified reviews from up to 6 recent events',
        Icons.star_border_rounded,
        warm: true,
        footer: _smallNote(
          feedbackLoading
              ? 'Loading reviews…'
              : feedbackUnavailable
              ? 'Review data may be incomplete'
              : '$rated verified reviews',
        ),
      ),
    ];
    return LayoutBuilder(
      builder: (_, c) {
        final n = c.maxWidth >= 960
            ? 4
            : c.maxWidth >= 470
            ? 2
            : 1;
        final width = (c.maxWidth - (n - 1) * 24) / n;
        return Wrap(
          spacing: 24,
          runSpacing: 16,
          children: [
            for (final card in cards) SizedBox(width: width, child: card),
          ],
        );
      },
    );
  }

  Widget _indicatorStrip() => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: green.withValues(alpha: .10),
      borderRadius: BorderRadius.circular(8),
    ),
    child: LayoutBuilder(
      builder: (_, c) {
        final n = c.maxWidth >= 840
            ? 4
            : c.maxWidth >= 360
            ? 2
            : 1;
        final entries = <(String, String, Color)>[
          ('Approved members', _fmt(data?['approved_members']), green),
          ('Pending membership requests', _fmt(data?['pending_members']), gold),
          ('Total events tracked', _fmt(data?['events']), green),
          ('Recorded check-ins', _fmt(data?['checked_in']), gold),
        ];
        return Wrap(
          spacing: 16,
          runSpacing: 16,
          children: [
            for (final e in entries)
              SizedBox(
                width: (c.maxWidth - (n - 1) * 16) / n,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: DecoratedBox(
                    decoration: _surface().copyWith(
                      border: Border(top: BorderSide(color: e.$3, width: 3)),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              e.$1,
                              style: TextStyle(fontSize: 13, color: muted),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(e.$2, style: _heading(20)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );
  Widget _notice(String title, String description, IconData icon) => Container(
    constraints: const BoxConstraints(minHeight: 185),
    width: double.infinity,
    padding: const EdgeInsets.all(19),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(KaisaResidentDesign.cardRadius),
      border: Border.all(color: line),
    ),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(icon, size: 28, color: Theme.of(context).colorScheme.primary),
        const SizedBox(height: 10),
        Text(
          title,
          textAlign: TextAlign.center,
          style: TextStyle(color: ink, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 5),
        Text(
          description,
          textAlign: TextAlign.center,
          style: TextStyle(color: muted, fontSize: 12, height: 1.45),
        ),
      ],
    ),
  );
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
        child: Text(label, style: TextStyle(color: muted, fontSize: 12)),
      ),
    ],
  );

  Widget _monthlyChart() {
    final now = _now;
    final dates = List.generate(
      period,
      (i) => DateTime(now.year, now.month - period + 1 + i),
    );
    final rows = periodEvents;
    final bins = dates
        .map(
          (m) => rows.where((e) {
            final d = _date(e, 'starts_at')!;
            return d.year == m.year && d.month == m.month;
          }).toList(),
        )
        .toList();
    final reg = bins.map((b) => _sum(b, 'registered')).toList();
    final att = bins.map((b) => _sum(b, 'present')).toList();
    final values = [...reg, ...att].whereType<int>();
    final highest = values.fold<int>(0, (a, b) => math.max(a, b));
    final step = math.max(1, (highest / 4).ceil()).toDouble();
    final ceiling = step * 4;
    // Minimum horizontal spacing per month prevents x-axis text collisions.
    // Long event names never appear on chart axes.
    return _panel(
      'Monthly Participation',
      'Comparison of registered vs. actual attended participants ($_range). Started events only; counts from loaded records.',
      rows.isEmpty
          ? _notice(
              'No dated events in this period',
              'The trend appears after event records are available.',
              Icons.show_chart_rounded,
            )
          : !values.any((v) => v >= 0)
          ? _notice(
              'Counts unavailable',
              'Event records lack usable registration and attendance counts.',
              Icons.show_chart_rounded,
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 20,
                  runSpacing: 8,
                  children: [
                    chartDrilldown(
                      onTap: () => _eventChartDetails(
                        'Registrations',
                        rows,
                        'registered',
                      ),
                      child: _legend(blue, 'Registered participants'),
                    ),
                    chartDrilldown(
                      onTap: () =>
                          _eventChartDetails('Attendance', rows, 'present'),
                      child: _legend(
                        Theme.of(context).colorScheme.primary,
                        'Verified Attendance',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                LayoutBuilder(
                  builder: (_, c) {
                    final width = math.max(c.maxWidth, period * 65.0 + 90);
                    return SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: SizedBox(
                        width: width,
                        height: 250,
                        child: Padding(
                          padding: const EdgeInsets.only(right: 20),
                          child: LineChart(
                            LineChartData(
                              lineTouchData: LineTouchData(
                                touchCallback: (event, response) {
                                  final spots = response?.lineBarSpots;
                                  if (event is! FlTapUpEvent ||
                                      spots == null ||
                                      spots.isEmpty)
                                    return;
                                  final spot = spots.first;
                                  final index = spot.x.toInt();
                                  if (index < 0 || index >= bins.length) return;
                                  final registrations = spot.bar.color == blue;
                                  _eventChartDetails(
                                    '${registrations ? 'Registrations' : 'Attendance'} · ${months[dates[index].month - 1]} ${dates[index].year}',
                                    bins[index],
                                    registrations ? 'registered' : 'present',
                                  );
                                },
                              ),
                              minX: 0,
                              maxX: period == 1 ? 1 : (period - 1).toDouble(),
                              minY: 0,
                              maxY: ceiling,
                              gridData: FlGridData(
                                show: true,
                                drawVerticalLine: false,
                                horizontalInterval: step,
                                getDrawingHorizontalLine: (_) =>
                                    FlLine(color: line, strokeWidth: 1),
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
                                    reservedSize: 56,
                                    interval: step,
                                    getTitlesWidget: (v, _) => Padding(
                                      padding: const EdgeInsets.only(right: 6),
                                      child: Text(
                                        v.toInt().toString(),
                                        textAlign: TextAlign.right,
                                        style: TextStyle(
                                          fontSize: 10,
                                          color: muted,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                bottomTitles: AxisTitles(
                                  sideTitles: SideTitles(
                                    showTitles: true,
                                    reservedSize: 36,
                                    interval: 1,
                                    getTitlesWidget: (v, _) {
                                      final i = v.round();
                                      if (i < 0 ||
                                          i >= dates.length ||
                                          (v - i).abs() > .001)
                                        return const SizedBox.shrink();
                                      return Padding(
                                        padding: const EdgeInsets.only(top: 7),
                                        child: Text(
                                          '${months[dates[i].month - 1]}\n${dates[i].year}',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            color: muted,
                                            fontSize: 10,
                                            height: 1.1,
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              ),
                              lineBarsData: [
                                for (final series in [
                                  (reg, blue),
                                  (att, Theme.of(context).colorScheme.primary),
                                ])
                                  if (series.$1.any((v) => v != null))
                                    LineChartBarData(
                                      spots: [
                                        for (
                                          var i = 0;
                                          i < series.$1.length;
                                          i++
                                        )
                                          if (series.$1[i] != null)
                                            FlSpot(
                                              i.toDouble(),
                                              series.$1[i]!.toDouble(),
                                            )
                                          else
                                            FlSpot.nullSpot,
                                      ],
                                      isCurved: false,
                                      color: series.$2,
                                      barWidth: 2.5,
                                      dotData: const FlDotData(show: true),
                                    ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
                if (reg.contains(null) || att.contains(null))
                  Text(
                    'Gaps indicate incomplete event counts, not zero.',
                    style: TextStyle(color: muted, fontSize: 11),
                  ),
                const SizedBox(height: 8),
                Text(
                  'Loaded totals: ${_fmt(_sum(rows, 'registered'))} registrations · ${_fmt(_sum(rows, 'present'))} attendance records',
                  style: TextStyle(color: muted, fontSize: 12),
                ),
              ],
            ),
    );
  }

  void _eventChartDetails(
    String title,
    List<Map<String, dynamic>> rows,
    String? field,
  ) {
    if (rows.isEmpty) {
      showChartDetails(
        context,
        title: title,
        subtitle: 'Current dashboard period.',
        rows: const [],
      );
      return;
    }
    final total = field == null ? rows.length : _sum(rows, field);
    final access = KaisaOrgAdminAccessScope.maybeOf(context);
    final canOpen =
        access != null &&
        (access.isAdmin || access.permissions.contains('events.view')) &&
        rows.every(_identified);
    showChartDetails(
      context,
      title: title,
      subtitle: 'Event-level breakdown for the current dashboard period.',
      result: total == null
          ? 'Total unavailable'
          : '$total ${field == null ? 'events' : 'records'}',
      icon: Icons.event_available_outlined,
      onOpen: canOpen
          ? (index) =>
                _go('/organization-admin/events', eventId: _id(rows[index]))
          : null,
      rows: [
        for (final row in rows)
          (
            title: _name(row),
            value: field == null ? _status(row) : _fmt(_count(row[field])),
            subtitle: _dateTime(row),
          ),
      ],
    );
  }

  Widget _categoryChart() {
    final rows = periodEvents;
    final groups = <String, List<Map<String, dynamic>>>{};
    for (final e in rows) {
      final name = '${e['category'] ?? ''}'.trim();
      if (name.isNotEmpty) groups.putIfAbsent(name, () => []).add(e);
    }
    final complete =
        rows.isNotEmpty &&
        rows.every(_identified) &&
        groups.values.fold<int>(0, (a, b) => a + b.length) == rows.length;
    final validAttendance = complete && _sum(rows, 'present') != null;
    final entries = groups.entries.toList()
      ..sort((a, b) => b.value.length.compareTo(a.value.length));
    final byAttendance = categoryByAttendance && validAttendance;
    final values = entries
        .map((e) => byAttendance ? _sum(e.value, 'present')! : e.value.length)
        .toList();
    final total = values.fold<int>(0, (a, b) => a + b);
    final slices = [
      for (final (i, count) in values.indexed)
        if (count > 0) i,
    ];
    void open(int i) => _eventChartDetails(
      entries[i].key,
      entries[i].value,
      byAttendance ? 'present' : null,
    );
    final colors = [
      Theme.of(context).colorScheme.primary,
      Color(0xFF95D4AD),
      gold,
      blue,
      Color(0xFF8C75A9),
      Color(0xFF8C694D),
    ];
    // No text is drawn inside pie slices. Full names are in a wrapping legend.
    return _panel(
      'Program & Advocacy Breakdown',
      'Distribution across civic initiatives',
      !complete
          ? _notice(
              'Category data not available',
              'Event categories must be returned for all events in the selected period.',
              Icons.donut_large_rounded,
            )
          : Column(
              children: [
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('Events'),
                      selected: !byAttendance,
                      onSelected: (_) =>
                          setState(() => categoryByAttendance = false),
                    ),
                    ChoiceChip(
                      label: const Text('Attended'),
                      selected: byAttendance,
                      onSelected: validAttendance
                          ? (_) => setState(() => categoryByAttendance = true)
                          : null,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (total > 0)
                  SizedBox(
                    height: 185,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        PieChart(
                          PieChartData(
                            pieTouchData: PieTouchData(
                              touchCallback: (event, response) {
                                final index = response
                                    ?.touchedSection
                                    ?.touchedSectionIndex;
                                if (event is FlTapUpEvent &&
                                    index != null &&
                                    index >= 0 &&
                                    index < slices.length) {
                                  open(slices[index]);
                                }
                              },
                            ),
                            centerSpaceRadius: 51,
                            sectionsSpace: 2,
                            sections: [
                              for (var i = 0; i < values.length; i++)
                                if (values[i] > 0)
                                  PieChartSectionData(
                                    value: values[i].toDouble(),
                                    color: colors[i % colors.length],
                                    radius: 27,
                                    showTitle: false,
                                  ),
                            ],
                          ),
                        ),
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '$total',
                              style: TextStyle(
                                fontFamily: 'Outfit',
                                color: ink,
                                fontSize: 25,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              byAttendance ? 'Attended' : 'Events',
                              style: TextStyle(color: muted, fontSize: 11),
                            ),
                          ],
                        ),
                      ],
                    ),
                  )
                else
                  const Text('No attendance recorded for these categories.'),
                for (var i = 0; i < entries.length; i++)
                  chartDrilldown(
                    onTap: () => open(i),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Row(
                        children: [
                          Container(
                            width: 10,
                            height: 10,
                            color: colors[i % colors.length],
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              entries[i].key,
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '${values[i]}',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
    );
  }

  Widget _eventPerformance() {
    final events =
        periodEvents.where((event) => _turnout([event]).registered > 0).toList()
          ..sort(
            (a, b) => _date(b, 'ends_at')!.compareTo(_date(a, 'ends_at')!),
          );
    return _panel(
      'Organization Event Performance',
      'Turnout for completed events in the selected period',
      events.isEmpty
          ? _notice(
              'No turnout records for this period',
              'Choose a longer period or review your event schedule.',
              Icons.analytics_outlined,
            )
          : Column(
              children: [
                for (final event in events.take(4))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: _turnoutRow(event),
                  ),
              ],
            ),
      action: Icon(Icons.analytics_outlined, color: green),
    );
  }

  Widget _turnoutRow(Map<String, dynamic> event) {
    final turnout = _turnout([event]);
    final ratio = turnout.attended / turnout.registered;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => _go('/organization-admin/events', eventId: _id(event)),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _name(event),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 12),
                Text('${(ratio * 100).toStringAsFixed(1)}%'),
              ],
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: ratio,
              minHeight: 7,
              color: green,
              backgroundColor: soft,
              borderRadius: BorderRadius.circular(12),
              semanticsLabel: '${_name(event)} turnout',
            ),
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: _smallNote(
                '${turnout.attended} of ${turnout.registered} attended',
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _venueReach() {
    final totals = <String, int>{};
    for (final event in periodEvents) {
      final location = (event['location'] as String?)?.trim();
      final attended = _count(event['present']);
      if (location == null ||
          location.isEmpty ||
          attended == null ||
          attended == 0) {
        continue;
      }
      totals.update(
        location,
        (count) => count + attended,
        ifAbsent: () => attended,
      );
    }
    final venues = totals.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return _panel(
      'Community Reach',
      'Recorded check-ins by event venue during the selected period',
      venues.isEmpty
          ? _notice(
              'No attendance by venue yet',
              'Venue attendance appears when scheduled events have check-ins.',
              Icons.place_outlined,
            )
          : Column(
              children: [
                for (final venue in venues.take(4))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.place_outlined, color: green),
                    title: Text(venue.key),
                    trailing: Text('${venue.value}', style: _heading(20)),
                  ),
              ],
            ),
      action: Icon(Icons.place_outlined, color: green),
    );
  }

  Widget _residentFeedback() => _panel(
    'Recent Resident Feedback',
    'Verified reviews from up to 6 recently completed events',
    feedbackLoading
        ? const Center(child: CircularProgressIndicator())
        : feedback.isEmpty
        ? _notice(
            feedbackUnavailable
                ? 'Unable to load feedback'
                : 'No verified reviews yet',
            feedbackUnavailable
                ? 'Refresh to try loading reviews again.'
                : 'Reviews from verified attendees will appear here.',
            Icons.reviews_outlined,
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (feedbackUnavailable)
                _smallNote('Some event reviews could not be loaded.'),
              for (final review in feedback.take(3))
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Material(
                    color: soft,
                    borderRadius: BorderRadius.circular(8),
                    child: ListTile(
                      title: Text(
                        review.title,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${review.rating} / 5',
                            style: TextStyle(
                              color: green,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (review.comment.isNotEmpty)
                            Text(
                              review.comment,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                            ),
                        ],
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _showReview(review),
                    ),
                  ),
                ),
            ],
          ),
    action: Icon(Icons.reviews_outlined, color: green),
  );

  void _showReview(_EventReview review) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(review.title),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${review.rating} / 5 · ${_day(review.createdAt.toLocal())}',
              ),
              if (review.comment.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(review.comment),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  int? _slots(Map<String, dynamic> e) {
    final cap = _count(e['capacity']), r = _count(e['registered']);
    return cap == null || cap <= 0 || r == null ? null : math.max(0, cap - r);
  }

  String _dateTime(Map<String, dynamic> e) {
    final d = _date(e, 'starts_at');
    return d == null
        ? 'Date TBA'
        : '${_day(d)} • ${TimeOfDay.fromDateTime(d).format(context)}';
  }

  Widget _statusTag(String status) {
    final color = switch (status) {
      'Full' => const Color(0xFFFFDAD6),
      'Ongoing' => const Color(0xFFFFDEA4),
      'Open' => const Color(0xFFB0F1C8),
      _ => line,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        status == 'Open' ? 'Registration Open' : status,
        style: TextStyle(fontSize: 11, color: ink),
      ),
    );
  }

  List<Map<String, dynamic>> _trackedEvents() {
    final now = _now;
    final active =
        events.where((e) {
          final d = _date(e, 'starts_at'), end = _date(e, 'ends_at');
          return !_cancelled(e) &&
              d != null &&
              (d.isAfter(now) ||
                  (end != null && end.isAfter(now) && !end.isBefore(d)));
        }).toList()..sort(
          (a, b) => _date(a, 'starts_at')!.compareTo(_date(b, 'starts_at')!),
        );
    final completed = events.where((e) => _complete(e, now)).toList()
      ..sort(
        (a, b) => _date(b, 'starts_at')!.compareTo(_date(a, 'starts_at')!),
      );
    return [...active, ...completed].take(5).toList();
  }

  Widget _capacity(Map<String, dynamic> e) {
    final r = _count(e['registered']), cap = _count(e['capacity']);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('${_fmt(r)} / ${_fmt(cap)}'),
        if (r != null && cap != null && cap > 0) ...[
          const SizedBox(height: 5),
          SizedBox(
            width: 90,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(5),
              child: LinearProgressIndicator(
                value: (r / cap).clamp(0.0, 1.0).toDouble(),
                color: _status(e) == 'Ongoing'
                    ? gold
                    : Theme.of(context).colorScheme.primary,
                backgroundColor: line,
                minHeight: 5,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _tracker() => LayoutBuilder(
    builder: (_, c) {
      if (c.maxWidth < 820) return _mobileTracker();
      final scale = math.max(
        1.0,
        MediaQuery.textScalerOf(context).scale(14) / 14,
      );
      final rows = _trackedEvents();
      return _panel(
        'Upcoming & Ongoing Events Tracker',
        'Registration capacity and event status · active events first, then recent completed events',
        rows.isEmpty
            ? _notice(
                'No events available',
                'Manage your schedules in Events Management.',
                Icons.event_outlined,
              )
            : LayoutBuilder(
                builder: (context, bounds) => SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  key: const ValueKey('tracker-scroll'),
                  child: SizedBox(
                    width: math.max(bounds.maxWidth, 1040 * scale),
                    child: DataTable(
                      key: const ValueKey('tracker-table'),
                      headingRowColor: WidgetStateProperty.all(soft),
                      headingTextStyle: TextStyle(
                        fontFamily: 'Inter',
                        color: muted,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                      dataTextStyle: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 13,
                        color: ink,
                      ),
                      columnSpacing: 18,
                      horizontalMargin: 12,
                      dataRowMinHeight: 76,
                      dataRowMaxHeight: double.infinity,
                      showCheckboxColumn: false,
                      dividerThickness: 1,
                      columns: const [
                        DataColumn(
                          label: Flexible(child: Text('Event Name')),
                          columnWidth: FlexColumnWidth(1.6),
                        ),
                        DataColumn(
                          label: Flexible(child: Text('Scheduled Date & Time')),
                          columnWidth: FlexColumnWidth(1.5),
                        ),
                        DataColumn(
                          label: Flexible(child: Text('Venue / Barangay')),
                          columnWidth: FlexColumnWidth(1.25),
                        ),
                        DataColumn(
                          label: Flexible(child: Text('Registered / Capacity')),
                          columnWidth: FlexColumnWidth(1.1),
                        ),
                        DataColumn(
                          label: Flexible(child: Text('Available Slots')),
                          columnWidth: FlexColumnWidth(0.8),
                        ),
                        DataColumn(
                          label: Flexible(child: Text('Status')),
                          columnWidth: FlexColumnWidth(1.05),
                        ),
                        DataColumn(
                          label: Flexible(child: Text('Quick Action')),
                          columnWidth: FlexColumnWidth(0.8),
                        ),
                      ],
                      rows: [
                        for (final e in rows)
                          DataRow(
                            cells: [
                              DataCell(
                                Text(
                                  _name(e),
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              DataCell(Text(_dateTime(e))),
                              DataCell(
                                Text(
                                  '${e['location'] ?? 'Venue TBA'}',
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              DataCell(_capacity(e)),
                              DataCell(Text(_fmt(_slots(e)))),
                              DataCell(_statusTag(_status(e))),
                              DataCell(
                                TextButton(
                                  onPressed: !_identified(e)
                                      ? null
                                      : () => _go(
                                          '/organization-admin/events',
                                          eventId: _id(e),
                                        ),
                                  child: const Text('View'),
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
              ),
        action: FilledButton(
          style: _primary(),
          onPressed: () => _go('/organization-admin/events'),
          child: const Text('Manage Events'),
        ),
      );
    },
  );
  Widget _mobileTracker() {
    final rows = _trackedEvents();
    return _panel(
      'Upcoming & Ongoing Events Tracker',
      'Up to 5 activities across all dates; active events first.',
      rows.isEmpty
          ? _notice(
              'No upcoming or ongoing events found',
              'Open Events Management to view the complete schedule.',
              Icons.event_outlined,
            )
          : Column(
              children: [
                for (final e in rows.take(5)) ...[
                  InkWell(
                    borderRadius: BorderRadius.circular(9),
                    onTap: () =>
                        _go('/organization-admin/events', eventId: _id(e)),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 48,
                            padding: const EdgeInsets.symmetric(vertical: 7),
                            decoration: BoxDecoration(
                              color: soft,
                              borderRadius: BorderRadius.circular(9),
                            ),
                            child: Column(
                              children: [
                                Text(
                                  months[_date(e, 'starts_at')!.month - 1],
                                  style: TextStyle(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.primary,
                                    fontSize: 11,
                                  ),
                                ),
                                Text(
                                  '${_date(e, 'starts_at')!.day}',
                                  style: TextStyle(
                                    fontFamily: 'Outfit',
                                    color: ink,
                                    fontSize: 21,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _name(e),
                                  style: TextStyle(
                                    color: ink,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${e['location'] ?? 'Venue TBA'} · ${_day(_date(e, 'starts_at'))}',
                                  style: TextStyle(color: muted, fontSize: 12),
                                ),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 12,
                                  runSpacing: 6,
                                  children: [
                                    Text(
                                      '${_fmt(e['registered'])} / ${_fmt(e['capacity'])} slots',
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                    _statusTag(_status(e)),
                                    Text(
                                      '${_fmt(_slots(e))} available',
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                  ],
                                ),
                                if ((_count(e['capacity']) ?? 0) > 0 &&
                                    _count(e['registered']) != null) ...[
                                  const SizedBox(height: 6),
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(5),
                                    child: LinearProgressIndicator(
                                      value:
                                          (_count(e['registered'])! /
                                                  _count(e['capacity'])!)
                                              .clamp(0.0, 1.0)
                                              .toDouble(),
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.primary,
                                      backgroundColor: soft,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: 6),
                          Icon(
                            Icons.chevron_right_rounded,
                            color: Theme.of(
                              context,
                            ).colorScheme.onSurfaceVariant,
                          ),
                        ],
                      ),
                    ),
                  ),
                  Divider(color: line, height: 1),
                ],
              ],
            ),
      action: TextButton(
        onPressed: () => _go('/organization-admin/events'),
        child: const Text('Manage Events'),
      ),
    );
  }

  Future<void> _export(
    List<Map<String, dynamic>> rows,
    String title,
    String scope,
  ) async {
    if (exporting || orgId == null || data == null) return;
    final organization = orgName;
    final t = _turnout(rows);
    final r = _sum(rows, 'registered'), a = _sum(rows, 'present');
    // Capture the selected scope before asynchronous printing.
    final records = rows
        .map(
          (e) => [
            _name(e),
            KaisaPdfReport.date(_date(e, 'starts_at')),
            '${e['location'] ?? 'TBA'}',
            _count(e['registered'])?.toString() ?? 'N/A',
            _count(e['present'])?.toString() ?? 'N/A',
            _status(e),
          ],
        )
        .toList();
    setState(() => exporting = true);
    try {
      final bytes = await KaisaPdfReport.build(
        category: 'Organization Administration',
        title: title,
        preparedBy: KaisaPdfReport.preparedBy(
          Supabase.instance.client.auth.currentUser,
          KaisaOrgAdminAccessScope.maybeOf(context)?.isAdmin == false
              ? 'Organization Officer'
              : 'Organization Administrator',
        ),
        scope: '$organization | $scope',
        headings: const [
          'Event',
          'Date',
          'Venue',
          'Registered',
          'Attended',
          'Status',
        ],
        rows: records,
        summary: {
          'Event records': '${rows.length}',
          'Registrations': '${r ?? 'N/A'}',
          'Recorded attendance': '${a ?? 'N/A'}',
          'Completed-event turnout': t.registered == 0
              ? 'N/A'
              : '${(100 * t.attended / t.registered).toStringAsFixed(1)}%',
        },
        notes: [
          'Completed events included: ${t.included}; incomplete records excluded: ${t.excluded}.',
          'Attendance totals count event participations. Upcoming events and incomplete schedules are excluded from final turnout.',
          'Unique participants, demographic breakdowns, and verified service hours are outside this summary.',
        ],
      );
      await Printing.layoutPdf(onLayout: (_) async => bytes);
    } catch (e) {
      debugPrint('KAISA summary export: $e');
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Unable to prepare summary PDF.')),
        );
    } finally {
      if (mounted) setState(() => exporting = false);
    }
  }

  Widget _reportTile(
    String title,
    Widget selection,
    VoidCallback? export, {
    String status = 'Partial',
    Widget? extra,
  }) => Container(
    padding: const EdgeInsets.all(20),
    decoration: _surface(),
    constraints: const BoxConstraints(minHeight: 180),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              title,
              style: TextStyle(
                color: ink,
                fontWeight: FontWeight.w600,
                fontSize: 14,
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFFFFDEA4),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                status,
                style: const TextStyle(color: Color(0xFF6C4D00), fontSize: 11),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        selection,
        const SizedBox(height: 12),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(108, 40),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          ),
          onPressed: exporting ? null : export,
          icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
          label: Text(exporting ? 'Preparing…' : 'View PDF', softWrap: false),
        ),
        if (extra != null) extra,
      ],
    ),
  );
  InputDecoration _selectDecoration() => InputDecoration(
    isDense: true,
    filled: true,
    fillColor: soft,
    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(5),
      borderSide: BorderSide.none,
    ),
  );
  Widget _reportPanel() {
    final now = _now;
    final completed =
        events.where((e) => _identified(e) && _complete(e, now)).toList()..sort(
          (a, b) => _date(b, 'starts_at')!.compareTo(_date(a, 'starts_at')!),
        );
    final chosen = completed.any((e) => _id(e) == selectedReportEvent)
        ? selectedReportEvent
        : completed.isEmpty
        ? null
        : _id(completed.first);
    final chosenMonth = DateTime(now.year, now.month - reportMonthOffset);
    final nextMonth = DateTime(chosenMonth.year, chosenMonth.month + 1);
    final monthRows = events.where((e) {
      final date = _date(e, 'starts_at');
      return _inRange(e, chosenMonth, now) && date!.isBefore(nextMonth);
    }).toList();
    final venueRows = periodEvents.where((event) {
      final location = event['location']?.toString().trim();
      return location != null &&
          location.isNotEmpty &&
          _count(event['present']) != null;
    }).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Reports & Documentation', style: _heading(24)),
                  const SizedBox(height: 4),
                  Text(
                    'LGU summary preparation and attendance records',
                    style: TextStyle(color: muted, fontSize: 13),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: () => _go('/organization-admin/reports'),
              child: const Text('All reports'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (_, c) {
            final n = c.maxWidth >= 960
                ? 4
                : c.maxWidth >= 470
                ? 2
                : 1;
            final width = (c.maxWidth - (n - 1) * 24) / n;
            final cards = [
              _reportTile(
                'Post-Event Summary',
                DropdownButtonFormField<String>(
                  key: ValueKey('event-$chosen'),
                  initialValue: chosen,
                  isExpanded: true,
                  decoration: _selectDecoration(),
                  hint: const Text(
                    'No completed events',
                    style: TextStyle(fontSize: 12),
                  ),
                  items: [
                    for (final e in completed)
                      DropdownMenuItem(
                        value: _id(e),
                        child: Text(
                          _name(e),
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                  ],
                  onChanged: (v) => setState(() => selectedReportEvent = v),
                ),
                chosen == null
                    ? null
                    : () {
                        final e = completed.firstWhere((e) => _id(e) == chosen);
                        _export([e], 'Post-event summary', _name(e));
                      },
                extra: TextButton(
                  onPressed: chosen == null
                      ? null
                      : () =>
                            _go('/organization-admin/reports', eventId: chosen),
                  child: const Text('View attendance report'),
                ),
              ),
              _reportTile(
                'Monthly Organization Summary',
                DropdownButtonFormField<int>(
                  initialValue: reportMonthOffset,
                  decoration: _selectDecoration(),
                  isExpanded: true,
                  items: [
                    for (var i = 0; i < 12; i++)
                      DropdownMenuItem(
                        value: i,
                        child: Text(
                          _month(DateTime(now.year, now.month - i)),
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => reportMonthOffset = v);
                  },
                ),
                monthRows.isEmpty
                    ? null
                    : () => _export(
                        monthRows,
                        'Monthly organization summary',
                        _month(chosenMonth),
                      ),
              ),
              _reportTile(
                'Community Reach Report',
                _smallNote('Event venues and recorded attendance for $_range.'),
                venueRows.isEmpty
                    ? null
                    : () => _export(
                        venueRows,
                        'Community reach by event venue',
                        _range,
                      ),
              ),
              _reportTile(
                'Volunteer Service Report',
                _smallNote('Requires verified service-hour records.'),
                null,
                status: 'Incomplete',
              ),
            ];
            return Wrap(
              spacing: 24,
              runSpacing: 16,
              children: [
                for (final card in cards) SizedBox(width: width, child: card),
              ],
            );
          },
        ),
        const SizedBox(height: 8),
        _smallNote(
          'Available PDFs contain loaded event and attendance totals; unavailable indicators are disclosed. Detailed attendance reports remain in Reports & Exports.',
        ),
      ],
    );
  }

  Widget _periodControl() => Container(
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(
      color: soft,
      borderRadius: BorderRadius.circular(8),
    ),
    child: Wrap(
      spacing: 3,
      runSpacing: 4,
      children: [
        for (final entry in const [
          (1, 'This Month'),
          (6, 'Last 6 Months'),
          (12, 'Last 12 Months'),
        ])
          TextButton(
            style: TextButton.styleFrom(
              backgroundColor: period == entry.$1 ? green : Colors.transparent,
              foregroundColor: period == entry.$1 ? onGreen : muted,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              minimumSize: const Size(0, 36),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              textStyle: const TextStyle(
                fontFamily: 'Plus Jakarta Sans',
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            onPressed: () => setState(() => period = entry.$1),
            child: Text(entry.$2),
          ),
      ],
    ),
  );
  Widget _header() => LayoutBuilder(
    builder: (_, c) {
      final title = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'ORGANIZATION INSIGHTS',
            style: TextStyle(
              color: muted,
              fontSize: 11,
              letterSpacing: 1,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text('Dashboard & Analytics', style: _heading(32)),
          const SizedBox(height: 5),
          Text(
            'Understand your reach. Measure your impact.',
            style: TextStyle(color: muted, fontSize: 16, height: 1.4),
          ),
        ],
      );
      final controls = Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (orgId != null && orgs.isNotEmpty)
            SizedBox(
              width: math.min(280.0, c.maxWidth),
              child: Container(
                decoration: _surface(),
                child: DropdownButtonFormField<String>(
                  key: ValueKey(orgId),
                  initialValue: orgId,
                  isExpanded: true,
                  decoration: InputDecoration(
                    isDense: true,
                    prefixIcon: Icon(
                      Icons.corporate_fare_outlined,
                      color: Theme.of(context).colorScheme.onSurface,
                      size: 18,
                    ),
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 10,
                    ),
                  ),
                  items: [
                    for (final org in orgs)
                      DropdownMenuItem(
                        value: '${org['id']}',
                        child: Text(
                          '${org['name'] ?? 'Organization'}',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                  ],
                  onChanged: (id) {
                    if (id != null && id != orgId)
                      context.go(
                        Uri(
                          path: '/organization-admin/dashboard',
                          queryParameters: {'organizationId': id},
                        ).toString(),
                      );
                  },
                ),
              ),
            ),
          _periodControl(),
          OutlinedButton.icon(
            onPressed: loading ? null : _retry,
            icon: const Icon(Icons.refresh, size: 18),
            label: const Text('Refresh'),
          ),
          OutlinedButton.icon(
            onPressed: data == null || exporting || loading
                ? null
                : () => _export(periodEvents, 'Participation summary', _range),
            icon: const Icon(Icons.download_outlined, size: 18),
            label: const Text('Export Report'),
          ),
          FilledButton.icon(
            style: _primary(),
            onPressed: orgId == null
                ? null
                : () => _go('/organization-admin/attendance'),
            icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
            label: const Text('Attendance Scanner'),
          ),
        ],
      );
      return c.maxWidth >= 900
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                SizedBox(width: c.maxWidth * .27, child: title),
                const SizedBox(width: 24),
                Expanded(child: controls),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [title, const SizedBox(height: 16), controls],
            );
    },
  );
  @override
  Widget build(BuildContext context) => ColoredBox(
    color: canvas,
    child: LayoutBuilder(
      builder: (_, c) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          c.maxWidth < 600 ? 16 : 32,
          24,
          c.maxWidth < 600 ? 16 : 32,
          32,
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1400),
            child: DefaultTextStyle.merge(
              style: TextStyle(fontFamily: 'Inter', color: ink),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _header(),
                  const SizedBox(height: 12),
                  if (updatedAt != null)
                    Align(
                      alignment: Alignment.centerRight,
                      child: Text(
                        '● Updated ${_day(updatedAt)} • ${TimeOfDay.fromDateTime(updatedAt!).format(context)}',
                        style: TextStyle(color: muted, fontSize: 11),
                      ),
                    ),
                  const SizedBox(height: 24),
                  if (loading)
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.all(50),
                        child: CircularProgressIndicator(
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                    )
                  else if (error != null)
                    _panel(
                      'Unable to load dashboard',
                      error!,
                      TextButton(
                        onPressed: _retry,
                        child: const Text('Try again'),
                      ),
                    )
                  else if (orgId == null)
                    _panel(
                      'No organization selected',
                      'No approved organization admin assignment was found.',
                      TextButton(onPressed: _retry, child: const Text('Retry')),
                    )
                  else if (data != null) ...[
                    if (scheduleError != null) ...[
                      Text(scheduleError!, style: TextStyle(color: muted)),
                      const SizedBox(height: 12),
                    ],
                    _snapshot(),
                    const SizedBox(height: 16),
                    _indicatorStrip(),
                    const SizedBox(height: 32),
                    _monthlyChart(),
                    const SizedBox(height: 32),
                    _pairedPanels(_eventPerformance(), _categoryChart()),
                    const SizedBox(height: 24),
                    _tracker(),
                    const SizedBox(height: 24),
                    _pairedPanels(_venueReach(), _residentFeedback()),
                    const SizedBox(height: 24),
                    _reportPanel(),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
