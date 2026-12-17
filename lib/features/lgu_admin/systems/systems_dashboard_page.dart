import 'dart:async';
import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/kaisa_design_tokens.dart';
import 'system_health_page.dart';
import 'systems_dashboard_source.dart';

const _accountsPath = '/lgu-admin/it/accounts';
const _rolesPath = '/lgu-admin/it/roles';
const _healthPath = '/lgu-admin/it/system-health';
const _securityPath = '/lgu-admin/it/security';
const _auditPath = '/lgu-admin/it/security-logs';
const _pht = Duration(hours: 8);
const _day = Duration(days: 1);
const _gap = 16.0;
const _unavailable = 'Data unavailable';

DateTime _calendarDay(DateTime time) {
  final local = time.toUtc().add(_pht);
  return DateTime.utc(local.year, local.month, local.day);
}

String _label(String key) => key
    .split(RegExp(r'[_. -]+'))
    .where((word) => word.isNotEmpty)
    .map((word) => '${word[0].toUpperCase()}${word.substring(1)}')
    .join(' ');

class LguItDashboardPage extends StatefulWidget {
  const LguItDashboardPage({super.key, this.source});

  final SystemsDashboardSource? source;

  @override
  State<LguItDashboardPage> createState() => _LguItDashboardPageState();
}

class _LguItDashboardPageState extends State<LguItDashboardPage> {
  late final _source = widget.source ?? SystemsDashboardSource();
  DashboardAccounts? _accounts;
  DashboardIncidents? _incidents;
  DashboardAudit? _audit;
  DashboardAudit? _authAudit;
  DashboardRoleOverview? _roles;
  DateTime? _synced;
  DateTimeRange? _custom;
  int _days = 7;
  int _growthInterval = 0;
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    final now = DateTime.now().toUtc();
    setState(() => _loading = true);
    final cutoff = _calendarDay(now).subtract(const Duration(days: 29) + _pht);
    final results = await (
      _attempt(() => _source.accounts(cutoff)),
      _attempt(_source.roleOverview),
      _attempt(() => _source.incidents(since: cutoff)),
      _attempt(() => _source.audit(since: cutoff)),
      _attempt(() => _source.audit(source: 'auth', since: cutoff)),
    ).wait;
    if (!mounted) return;
    setState(() {
      _accounts = results.$1;
      _roles = results.$2;
      _incidents = results.$3;
      _audit = results.$4;
      _authAudit = results.$5;
      _failed =
          _accounts == null ||
          _roles == null ||
          _incidents == null ||
          _audit == null ||
          _authAudit == null;
      if (_accounts != null ||
          _roles != null ||
          _incidents != null ||
          _audit != null ||
          _authAudit != null) {
        _synced = DateTime.now();
      }
      _loading = false;
    });
  }

  Future<T?> _attempt<T>(Future<T> Function() load) async {
    try {
      return await load();
    } catch (_) {
      return null;
    }
  }

  DateTimeRange get _range {
    final end = _calendarDay(_synced ?? DateTime.now());
    return _custom ??
        DateTimeRange(
          start: end.subtract(Duration(days: _days - 1)),
          end: end,
        );
  }

  DateTime get _from => _range.start.subtract(_pht);
  DateTime get _until => _range.end.add(_day).subtract(_pht);

  bool _inRange(DateTime time) =>
      !time.isBefore(_from) && time.isBefore(_until);

  Future<void> _pickRange() async {
    final today = _calendarDay(_synced ?? DateTime.now());
    final first = today.subtract(const Duration(days: 29));
    final picked = await showDateRangePicker(
      context: context,
      firstDate: first,
      lastDate: today,
      currentDate: today,
      initialDateRange:
          _range.start.isBefore(first) || _range.end.isAfter(today)
          ? null
          : _range,
    );
    if (!mounted || picked == null) return;
    DateTime utcDay(DateTime date) =>
        DateTime.utc(date.year, date.month, date.day);
    setState(
      () => _custom = DateTimeRange(
        start: utcDay(picked.start),
        end: utcDay(picked.end),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: KaisaDesignTokens.canvas,
      child: LayoutBuilder(
        builder: (context, constraints) => ListView(
          padding: EdgeInsets.all(constraints.maxWidth < 600 ? 12 : 24),
          children: [
            Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1440),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _header(),
                    if (_loading) const LinearProgressIndicator(),
                    if (_failed && !_loading)
                      const Padding(
                        padding: EdgeInsets.only(bottom: _gap),
                        child: Text(
                          'Some dashboard data could not be loaded. Refresh to retry.',
                        ),
                      ),
                    _summary(),
                    const SizedBox(height: _gap),
                    _attention(),
                    const SizedBox(height: _gap),
                    _grid([_authentication(), _distribution()]),
                    const SizedBox(height: _gap),
                    _grid([_growth(), _health()]),
                    const SizedBox(height: _gap),
                    _security(),
                    const SizedBox(height: _gap),
                    _activity(),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header() => Padding(
    padding: const EdgeInsets.only(bottom: _gap),
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: _gap,
      runSpacing: 10,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Systems Dashboard',
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                color: KaisaDesignTokens.forest,
                fontWeight: FontWeight.w700,
              ),
            ),
            const Text('Platform access, system health and security'),
          ],
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _badge('Health not monitored', KaisaDesignTokens.muted),
            Text(
              _synced == null
                  ? 'Last synced: ${_loading ? 'Loading…' : _unavailable}'
                  : 'Last synced${_failed ? ' (partial)' : ''}: ${_stamp(_synced!)}',
            ),
            OutlinedButton.icon(
              onPressed: _loading ? null : _refresh,
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('Refresh'),
            ),
          ],
        ),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final days in [1, 7, 30])
              ChoiceChip(
                label: Text(days == 1 ? 'Today' : 'Last $days Days'),
                showCheckmark: false,
                selectedColor: KaisaDesignTokens.forest,
                labelStyle: TextStyle(
                  color: _custom == null && _days == days
                      ? Colors.white
                      : KaisaDesignTokens.muted,
                ),
                selected: _custom == null && _days == days,
                onSelected: (_) => setState(() {
                  _days = days;
                  _custom = null;
                }),
              ),
            ChoiceChip(
              showCheckmark: false,
              selectedColor: KaisaDesignTokens.forest,
              labelStyle: TextStyle(
                color: _custom != null ? Colors.white : KaisaDesignTokens.muted,
              ),
              label: Text(
                _custom == null
                    ? 'Custom Range'
                    : '${_shortDate(_custom!.start)} – ${_shortDate(_custom!.end)}',
              ),
              selected: _custom != null,
              onSelected: (_) => _pickRange(),
            ),
          ],
        ),
      ],
    ),
  );

  Widget _grid(List<Widget> children, {bool metrics = false}) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final columns = metrics && width >= 920
          ? 4
          : width >= (metrics ? 540 : 830)
          ? 2
          : 1;
      return Wrap(
        spacing: _gap,
        runSpacing: _gap,
        children: [
          for (final child in children)
            SizedBox(
              width: (width - _gap * (columns - 1)) / columns,
              child: child,
            ),
        ],
      );
    },
  );

  String _shortDate(DateTime date) =>
      MaterialLocalizations.of(context).formatShortDate(date);

  String _stamp(DateTime time) {
    final local = time.toUtc().add(_pht);
    final localization = MaterialLocalizations.of(context);
    final date = localization.formatShortMonthDay(local);
    final clock = localization.formatTimeOfDay(TimeOfDay.fromDateTime(local));
    return '$date, ${local.year} • $clock PHT';
  }

  String _count(int? value) => value == null
      ? (_loading ? 'Loading…' : _unavailable)
      : MaterialLocalizations.of(context).formatDecimal(value);

  Widget _summary() {
    final counts = _accounts?.counts;
    final incidents = _incidents?.counts;
    return _grid(metrics: true, [
      _metric(
        'Total Accounts',
        _count(counts?['total']),
        Icons.groups_outlined,
        counts == null
            ? 'Account directory'
            : '${_count(counts['enabled'])} enabled · ${_count(counts['suspended'])} suspended · '
                  '${_count(counts['unconfirmed'])} unconfirmed · ${_count(counts['archived'])} archived',
        _accountsPath,
      ),
      _metric(
        'Privileged Accounts',
        _unavailable,
        Icons.admin_panel_settings_outlined,
        _roles == null
            ? 'Roles & Permissions'
            : '${_count(_roles!.lguAssigned)} assigned LGU administrators. '
                  'Effective organization privileges are unavailable.',
        _rolesPath,
      ),
      _metric(
        'Unresolved Incidents',
        _count(
          incidents == null
              ? null
              : incidents['open']! + incidents['investigating']!,
        ),
        Icons.warning_amber_rounded,
        'Open and investigating',
        _securityPath,
        color: Theme.of(context).colorScheme.error,
      ),
      _metric(
        'Monitored Services',
        'Not monitored',
        Icons.dns_outlined,
        'Service health telemetry',
        _healthPath,
        color: KaisaDesignTokens.muted,
      ),
    ]);
  }

  Widget _metric(
    String label,
    String value,
    IconData icon,
    String caption,
    String path, {
    Color color = KaisaDesignTokens.forest,
  }) => _card(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(label.toUpperCase(), style: _muted)),
            Padding(
              padding: const EdgeInsets.only(left: 6),
              child: _badgeIcon(icon, color),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Text(
                value,
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            _link('View', path, tooltip: 'View $label'),
          ],
        ),
        Text(caption, style: _muted),
      ],
    ),
  );

  Widget _attention() {
    final incidents = _incidents;
    final mismatches = _roles?.mismatches;
    final serviceIssues = systemServiceHealth.where(
      (service) =>
          service.status == SystemHealthStatus.degraded ||
          service.status == SystemHealthStatus.unavailable,
    );
    return _panel(
      'Attention Required',
      'Recorded incidents and role checks. Live service health and sign-in outcome coverage is unavailable.',
      children: [
        if (incidents == null)
          _empty(_count(null))
        else ...[
          for (final issue in incidents.attention)
            _entry(
              '${_label(issue.severity)} security incident',
              _stamp(issue.time),
              _badge(_label(issue.status), _severity(issue.severity)),
              _link('Review incidents', _securityPath),
            ),
          if (incidents.counts['open'] == 0 &&
              incidents.counts['investigating'] == 0 &&
              mismatches == 0 &&
              serviceIssues.isEmpty)
            _empty('No recorded issues'),
          if (incidents.attention.isEmpty &&
              incidents.counts['open']! + incidents.counts['investigating']! >
                  0)
            _entry(
              'Unresolved security incidents',
              'Incident details unavailable',
              _badge('Review', Theme.of(context).colorScheme.error),
              _link('Review incidents', _securityPath),
            ),
        ],
        for (final service in serviceIssues)
          _entry(
            service.name,
            service.status.definition,
            _badge(service.status.label, service.status.color),
            _link('View System Health', _healthPath),
          ),
        if (mismatches != null && mismatches > 0)
          _entry(
            'LGU role assignment mismatches',
            '${_count(mismatches)} to review',
            _badge('Review', KaisaDesignTokens.forest),
            _link('Review roles', _rolesPath),
          ),
        if (mismatches == null && !_loading)
          const Text('Role assignment checks unavailable'),
      ],
    );
  }

  Widget _entry(String title, String subtitle, Widget status, Widget action) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Divider(),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(context).textTheme.titleSmall),
                  Text(subtitle, style: _muted),
                ],
              ),
              status,
              action,
            ],
          ),
        ],
      );

  Widget _distribution() {
    final roles = _accounts?.roles;
    final total = roles?.values.fold<int>(0, (sum, count) => sum + count);
    const colors = [
      KaisaDesignTokens.forest,
      KaisaDesignTokens.green,
      KaisaDesignTokens.yellow,
      KaisaDesignTokens.muted,
      Color(0xFF667F98),
      Color(0xFF829B88),
      Color(0xFFB5C5BD),
      Color(0xFF966A56),
    ];
    return _panel(
      'Account Distribution',
      'Current Account Management classifications. The directory groups missing, incomplete and unrecognized assignments in its fallback category.',
      link: _link('View accounts', _accountsPath),
      children: [
        if (roles == null)
          _empty(_count(null))
        else if (total == 0)
          _empty('No accounts recorded')
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final chart = SizedBox(
                width: 154,
                height: 154,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    PieChart(
                      PieChartData(
                        centerSpaceRadius: 49,
                        sectionsSpace: 0,
                        sections: [
                          for (final (index, key)
                              in dashboardRoles.keys.indexed)
                            if (roles[key]! > 0)
                              PieChartSectionData(
                                value: roles[key]!.toDouble(),
                                color: colors[index],
                                radius: 19,
                                showTitle: false,
                              ),
                        ],
                      ),
                    ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _count(total),
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const Text('Accounts'),
                      ],
                    ),
                  ],
                ),
              );
              final legend = Column(
                children: [
                  for (final (index, role) in dashboardRoles.entries.indexed)
                    if (roles[role.key]! > 0)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          children: [
                            Icon(
                              Icons.square_rounded,
                              size: 11,
                              color: colors[index],
                            ),
                            const SizedBox(width: 7),
                            Expanded(child: Text(role.value)),
                            const SizedBox(width: 8),
                            Text(
                              '${_count(roles[role.key])} (${(roles[role.key]! / total! * 100).toStringAsFixed(1)}%)',
                              style: _muted,
                            ),
                          ],
                        ),
                      ),
                ],
              );
              return constraints.maxWidth >= 465
                  ? Row(
                      children: [
                        chart,
                        const SizedBox(width: _gap),
                        Expanded(child: legend),
                      ],
                    )
                  : Column(
                      children: [chart, const SizedBox(height: 10), legend],
                    );
            },
          ),
      ],
    );
  }

  Widget _authentication() {
    final audit = _authAudit;
    final covered =
        audit != null &&
        !_from.isBefore(
          audit.asOf.subtract(const Duration(days: dashboardAuditDays)),
        ) &&
        (audit.complete ||
            (audit.events.isNotEmpty &&
                audit.events.last.time.isBefore(_from)));
    final events = audit?.events
        .where((event) => event.action == 'login' && _inRange(event.time))
        .toList();
    return _panel(
      'Authentication Activity',
      'Sign-in attempts recorded by Supabase Auth',
      link: _link('View audit logs', _auditPath),
      children: [
        if (audit == null)
          _empty(_count(null))
        else if (!covered)
          _empty('Data unavailable for the full selected range.')
        else if (events!.isEmpty)
          _empty('No sign-in attempts recorded in this range.')
        else
          _chart(_buckets(events.map((event) => event.time), 0), bars: false),
        Text(
          'Successful and failed sign-in counts are unavailable.',
          style: _muted,
        ),
      ],
    );
  }

  Widget _growth() {
    final accounts = _accounts;
    return _panel(
      'Account Growth',
      'Account creation dates from the directory',
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final (index, title) in ['Day', 'Week', 'Month'].indexed)
              ChoiceChip(
                label: Text(title),
                selected: _growthInterval == index,
                onSelected: (_) => setState(() => _growthInterval = index),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (accounts == null)
          _empty(_count(null))
        else if (!accounts.created.any(_inRange))
          _empty('No accounts created in this range.')
        else
          _chart(
            _buckets(accounts.created.where(_inRange), _growthInterval),
            bars: true,
          ),
      ],
    );
  }

  Map<DateTime, int> _buckets(Iterable<DateTime> times, int interval) {
    DateTime bucket(DateTime date) => switch (interval) {
      1 => date.subtract(Duration(days: date.weekday - 1)),
      2 => DateTime.utc(date.year, date.month),
      _ => date,
    };
    final counts = <DateTime, int>{};
    for (
      var day = _range.start;
      !day.isAfter(_range.end);
      day = day.add(_day)
    ) {
      counts[bucket(day)] = 0;
    }
    for (final time in times) {
      final key = bucket(_calendarDay(time));
      counts[key] = (counts[key] ?? 0) + 1;
    }
    return counts;
  }

  Widget _chart(Map<DateTime, int> points, {required bool bars}) {
    final values = points.values.toList();
    final labels = points.keys.map(_shortDate).toList();
    final max = values.reduce(math.max);
    return LayoutBuilder(
      builder: (context, constraints) {
        final slots = math.max(2, (constraints.maxWidth / 56).floor());
        final step = math.max(1, (values.length / slots).ceil());
        final titles = FlTitlesData(
          topTitles: const AxisTitles(),
          rightTitles: const AxisTitles(),
          leftTitles: const AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 30,
              minIncluded: false,
              maxIncluded: false,
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 28,
              interval: 1,
              getTitlesWidget: (value, meta) {
                final i = value.toInt();
                return i >= 0 && i < labels.length && i % step == 0
                    ? Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          labels[i],
                          style: _muted?.copyWith(fontSize: 10),
                        ),
                      )
                    : const SizedBox.shrink();
              },
            ),
          ),
        );
        const grid = FlGridData(drawVerticalLine: false);
        const color = KaisaDesignTokens.green;
        return SizedBox(
          height: 205,
          child: bars
              ? BarChart(
                  BarChartData(
                    maxY: max * 1.18,
                    titlesData: titles,
                    gridData: grid,
                    borderData: FlBorderData(show: false),
                    barGroups: [
                      for (final (index, count) in values.indexed)
                        BarChartGroupData(
                          x: index,
                          barRods: [
                            BarChartRodData(
                              toY: count.toDouble(),
                              color: color,
                              width: math.min(
                                28,
                                constraints.maxWidth / (values.length * 2),
                              ),
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(4),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                )
              : LineChart(
                  LineChartData(
                    minY: 0,
                    maxY: max * 1.18,
                    minX: 0,
                    maxX: math.max(1, values.length - 1).toDouble(),
                    titlesData: titles,
                    gridData: grid,
                    borderData: FlBorderData(show: false),
                    lineBarsData: [
                      LineChartBarData(
                        spots: [
                          for (final (index, count) in values.indexed)
                            FlSpot(index.toDouble(), count.toDouble()),
                        ],
                        color: color,
                        barWidth: 2,
                        dotData: FlDotData(show: values.length <= 15),
                      ),
                    ],
                  ),
                ),
        );
      },
    );
  }

  Widget _health() => _panel(
    'Service Health',
    'Current service monitoring coverage',
    link: _link('View System Health', _healthPath),
    children: [
      for (final service in systemServiceHealth) ...[
        const Divider(height: 16),
        Row(
          children: [
            Expanded(child: Text(service.name)),
            const SizedBox(width: 6),
            _badge(service.status.label, service.status.color),
          ],
        ),
      ],
    ],
  );

  Color _severity(String severity) => switch (severity) {
    'critical' || 'high' => Theme.of(context).colorScheme.error,
    'medium' => const Color(0xFF946100),
    _ => KaisaDesignTokens.green,
  };

  Widget _security() {
    final incidents = _incidents;
    return _panel(
      'Security Overview',
      'Unresolved incidents by severity and current resolution status',
      link: _link('View Security Management', _securityPath),
      children: [
        if (incidents == null)
          _empty(_count(null))
        else
          _grid([
            Column(
              children: [
                for (final severity in ['critical', 'high', 'medium', 'low'])
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        SizedBox(width: 64, child: Text(_label(severity))),
                        if (incidents.severities[severity]
                            case final count?) ...[
                          Expanded(
                            child: LinearProgressIndicator(
                              value:
                                  count /
                                  math.max(
                                    1,
                                    incidents.counts['open']! +
                                        incidents.counts['investigating']!,
                                  ),
                              color: _severity(severity),
                              minHeight: 8,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(_count(count)),
                        ] else
                          const Expanded(child: Text(_unavailable)),
                      ],
                    ),
                  ),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final status in [
                  'open',
                  'investigating',
                  'resolved',
                  'dismissed',
                ])
                  _badge(
                    '${_label(status)}  ${_count(incidents.counts[status])}',
                    _severity(
                      status == 'open'
                          ? 'critical'
                          : status == 'investigating'
                          ? 'medium'
                          : 'low',
                    ),
                  ),
              ],
            ),
          ]),
      ],
    );
  }

  Widget _activity() {
    final audit = _audit;
    final incidents = _incidents;
    final merged = <DashboardEvent>[
      if (audit != null) ...audit.events.where(_isAdministrativeEvent),
      ...?incidents?.updates,
    ]..sort((a, b) => b.time.compareTo(a.time));
    final events = merged
        .where((event) => _inRange(event.time))
        .take(6)
        .toList();
    final requestedSince = events.length == 6 ? events.last.time : _from;
    final covered =
        audit != null &&
        incidents != null &&
        !requestedSince.isBefore(
          audit.asOf.subtract(const Duration(days: dashboardAuditDays)),
        ) &&
        (audit.complete ||
            (audit.events.isNotEmpty &&
                audit.events.last.time.isBefore(requestedSince))) &&
        incidents.updatesComplete;
    final theme = Theme.of(context);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border.all(color: KaisaDesignTokens.stroke),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 6,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Recent Administrative Activity',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      'Read-only preview of recent governance and system actions',
                      style: _muted,
                    ),
                  ],
                ),
                _link('View All Audit Logs', _auditPath),
              ],
            ),
          ),
          if (!covered && !_loading)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Text(
                'Activity coverage is limited for the selected range.',
                style: _muted,
              ),
            ),
          const Divider(height: 1, color: KaisaDesignTokens.stroke),
          LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              primary: false,
              child: SizedBox(
                width: math.max(940, constraints.maxWidth),
                child: Table(
                  defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                  columnWidths: const {
                    0: FlexColumnWidth(2.6),
                    1: FlexColumnWidth(1.6),
                    2: FlexColumnWidth(1.45),
                    3: FlexColumnWidth(1.73),
                    4: FlexColumnWidth(1.18),
                    5: FlexColumnWidth(1.18),
                  },
                  border: const TableBorder(
                    horizontalInside: BorderSide(
                      color: KaisaDesignTokens.stroke,
                    ),
                  ),
                  children: [
                    TableRow(
                      decoration: BoxDecoration(
                        color: Color.alphaBlend(
                          KaisaDesignTokens.stroke.withValues(alpha: .32),
                          theme.colorScheme.surface,
                        ),
                      ),
                      children: [
                        for (final (index, label) in [
                          'Activity',
                          'Performed By',
                          'Affected Module',
                          'Date and Time',
                          'Status',
                          'Action',
                        ].indexed)
                          _activityCell(
                            index,
                            Text(
                              label.toUpperCase(),
                              style: _muted?.copyWith(
                                fontWeight: FontWeight.w700,
                                fontSize: 11,
                                letterSpacing: .55,
                              ),
                            ),
                          ),
                      ],
                    ),
                    for (final event in events)
                      TableRow(
                        children: [
                          _activityCell(
                            0,
                            Text(
                              _label(event.action),
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          _activityCell(
                            1,
                            Tooltip(
                              message:
                                  'Actor identity is not displayed in the dashboard',
                              child: Text('—', style: _muted),
                            ),
                          ),
                          _activityCell(2, Text(_activityModule(event))),
                          _activityCell(
                            3,
                            Text(_stamp(event.time), style: _muted),
                          ),
                          _activityCell(
                            4,
                            Align(
                              alignment: Alignment.centerLeft,
                              child: _activityStatus(event),
                            ),
                          ),
                          _activityCell(
                            5,
                            TextButton(
                              style: TextButton.styleFrom(
                                minimumSize: const Size(0, 36),
                                padding: EdgeInsets.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                textStyle: theme.textTheme.bodySmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              onPressed: () => _showActivity(event),
                              child: const Text(
                                'View Details',
                                textAlign: TextAlign.end,
                              ),
                            ),
                            vertical: 2,
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),
          if (events.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: _empty(
                covered ? 'No audit events in this range.' : _count(null),
              ),
            ),
        ],
      ),
    );
  }

  Widget _activityCell(int column, Widget child, {double vertical = 11}) =>
      Padding(
        padding: EdgeInsets.fromLTRB(
          column == 0 ? 20 : 14,
          vertical,
          column == 5 ? 20 : 12,
          vertical,
        ),
        child: Align(
          alignment: column == 5 ? Alignment.centerRight : Alignment.centerLeft,
          child: child,
        ),
      );

  bool _isAdministrativeEvent(DashboardEvent event) =>
      event.source == 'staff' ||
      (event.source == 'auth' &&
          const {
            'user_invited',
            'user_deleted',
            'user_modified',
          }.contains(event.action));

  String _activityModule(DashboardEvent event) => switch (event.source) {
    'auth' => 'Account Management',
    'incident' => 'Security Management',
    _ => 'Organization staff',
  };

  Widget _activityStatus(DashboardEvent event) {
    final status = switch (event.action) {
      'security_incident_open' || 'security_incident_recorded' => 'Open',
      'security_incident_investigating' => 'Investigating',
      'security_incident_resolved' => 'Resolved',
      'security_incident_dismissed' => 'Dismissed',
      _ => 'Recorded',
    };
    final color = switch (status) {
      'Open' => Theme.of(context).colorScheme.error,
      'Investigating' => _severity('medium'),
      'Dismissed' => KaisaDesignTokens.muted,
      _ => KaisaDesignTokens.green,
    };
    return _badge(status, color);
  }

  Future<void> _showActivity(DashboardEvent event) => showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(_label(event.action)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_activityModule(event)),
          const SizedBox(height: 6),
          Text(_stamp(event.time)),
          const SizedBox(height: 8),
          _activityStatus(event),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('Close'),
        ),
        TextButton(
          onPressed: () {
            Navigator.of(dialogContext).pop();
            context.go(event.source == 'incident' ? _securityPath : _auditPath);
          },
          child: const Text('Open Source Module'),
        ),
      ],
    ),
  );

  TextStyle? get _muted => Theme.of(
    context,
  ).textTheme.bodySmall?.copyWith(color: KaisaDesignTokens.muted);

  Widget _link(String label, String path, {String? tooltip}) => Tooltip(
    message: tooltip ?? label,
    child: TextButton(
      onPressed: () => context.go(path),
      child: Wrap(
        spacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [Text(label), const Icon(Icons.arrow_forward, size: 15)],
      ),
    ),
  );

  Widget _badge(String label, Color color) => DecoratedBox(
    decoration: BoxDecoration(
      color: color.withValues(alpha: .09),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      child: Text(
        label,
        style: _muted?.copyWith(color: color, fontWeight: FontWeight.w600),
      ),
    ),
  );

  Widget _badgeIcon(IconData icon, Color color) => DecoratedBox(
    decoration: BoxDecoration(
      color: color.withValues(alpha: .09),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Padding(
      padding: const EdgeInsets.all(7),
      child: Icon(icon, size: 19, color: color),
    ),
  );

  Widget _empty(String message) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 20),
    child: Text(message, style: _muted),
  );

  Widget _panel(
    String title,
    String subtitle, {
    Widget? link,
    required List<Widget> children,
  }) => _card(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.titleMedium),
                Text(subtitle, style: _muted),
              ],
            ),
            ?link,
          ],
        ),
        const SizedBox(height: 12),
        ...children,
      ],
    ),
  );

  Widget _card({required Widget child}) => DecoratedBox(
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      border: Border.all(color: KaisaDesignTokens.stroke),
      borderRadius: BorderRadius.circular(KaisaDesignTokens.cornerRadius - 6),
    ),
    child: Padding(padding: const EdgeInsets.all(_gap), child: child),
  );
}
