import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/widgets/chart_details_dialog.dart';
import '../../resident/widgets/kaisa_resident_design.dart';
import 'community_analytics_charts.dart';
import 'community_report_visuals.dart';

class VerificationDashboardPage extends StatefulWidget {
  const VerificationDashboardPage({super.key});

  @override
  State<VerificationDashboardPage> createState() =>
      _VerificationDashboardPageState();
}

class _VerificationDashboardPageState extends State<VerificationDashboardPage> {
  static const _base = '/lgu-admin/verification';
  final _client = Supabase.instance.client;
  Map<String, dynamic>? _report;
  List<Map<String, dynamic>> _activity = [];
  bool _loading = true;
  bool _auditFailed = false;
  bool _failed = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  String _timestamp(Object? raw) {
    final ph = DateTime.tryParse('$raw')?.toUtc().add(const Duration(hours: 8));
    if (ph == null) return 'Time unavailable';
    return '${_dateLabel(ph)} · ${TimeOfDay.fromDateTime(ph).format(context)} PHT';
  }

  String _day(DateTime date) => date.toIso8601String().split('T').first;

  String _dateLabel(DateTime date) =>
      '${MaterialLocalizations.of(context).formatShortMonthDay(date)}, ${date.year}';

  String _number(int count) =>
      MaterialLocalizations.of(context).formatDecimal(count);

  String _reportDate(Object? raw) {
    final date = DateTime.tryParse('$raw');
    return date == null ? 'Date unavailable' : _dateLabel(date);
  }

  Future<void> _load() async {
    final token = ++_request;
    setState(() {
      _loading = true;
      _failed = false;
      _auditFailed = false;
      _report = null;
      _activity = [];
    });
    final userId = _client.auth.currentUser?.id;
    bool valid() =>
        mounted &&
        token == _request &&
        userId != null &&
        _client.auth.currentUser?.id == userId;
    try {
      final now = DateTime.now().toUtc().add(const Duration(hours: 8));
      final today = DateTime.utc(now.year, now.month, now.day);
      final raw = await _client.rpc(
        'kaisa_community_report',
        params: {
          'p_from': _day(today.subtract(const Duration(days: 89))),
          'p_to': _day(today),
          'p_barangay': null,
          'p_category': null,
        },
      );
      if (!valid()) return;
      final report = Map<String, dynamic>.from(raw as Map);
      setState(() => _report = report);

      try {
        final rawAudit = await _client.rpc(
          'kaisa_community_audit_logs',
          params: {
            'p_offset': 0,
            'p_module': 'All',
            'p_query': '',
            'p_days': 0,
          },
        );
        if (!valid()) return;
        final audit = Map<String, dynamic>.from(rawAudit as Map);
        final rows = (audit['rows'] as List)
            .take(5)
            .map((row) => Map<String, dynamic>.from(row as Map))
            .toList();
        setState(() => _activity = rows);
      } catch (error) {
        if (!valid()) return;
        debugPrint('Dashboard audit retrieval failed: ${error.runtimeType}');
        setState(() => _auditFailed = true);
      }
      if (valid()) setState(() => _loading = false);
    } catch (error) {
      if (!mounted || token != _request) return;
      debugPrint('Dashboard report retrieval failed: ${error.runtimeType}');
      setState(() {
        _failed = true;
        _loading = false;
        _report = null;
        _activity = [];
      });
    }
  }

  void _open(String route) => context.go('$_base/$route');

  Widget _section(BuildContext context, String title, String subtitle) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: KaisaTypography.heading(
            TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              color: colors.primary,
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(subtitle, style: TextStyle(color: colors.onSurfaceVariant)),
      ],
    );
  }

  Widget _header(BuildContext context, Map<String, dynamic>? report) {
    final colors = Theme.of(context).colorScheme;
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'KAISA / COMMUNITY AFFAIRS / OVERVIEW',
          style: TextStyle(
            color: colors.primary,
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 1,
          ),
        ),
        const SizedBox(height: 11),
        Text(
          'Community Affairs Dashboard',
          style: KaisaTypography.heading(
            TextStyle(
              fontSize: 32,
              fontWeight: FontWeight.w700,
              color: colors.onSurface,
            ),
          ),
        ),
        const SizedBox(height: 7),
        Text(
          'Manage resident records, organization governance and administrative activity.',
          style: TextStyle(color: colors.onSurfaceVariant, fontSize: 15),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, bounds) {
        final wide = bounds.maxWidth >= 760;
        final actions = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: wide
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
          children: [
            OutlinedButton.icon(
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh),
              label: const Text('Refresh data'),
            ),
            if (report != null) ...[
              const SizedBox(height: 7),
              Text(
                'Snapshot: ${_timestamp(report['generated_at'])}',
                style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
              ),
            ],
          ],
        );
        if (!wide) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [heading, const SizedBox(height: 14), actions],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(child: heading),
            const SizedBox(width: 24),
            actions,
          ],
        );
      },
    );
  }

  Widget _grid(
    List<Widget> children, {
    required int columns,
    double gap = 20,
  }) => LayoutBuilder(
    builder: (context, bounds) {
      final count = columns == 4
          ? (bounds.maxWidth >= 810
                ? 4
                : bounds.maxWidth >= 470
                ? 2
                : 1)
          : (bounds.maxWidth >= (columns == 2 ? 690 : 815) ? columns : 1);
      final width = (bounds.maxWidth - gap * (count - 1)) / count;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final child in children) SizedBox(width: width, child: child),
        ],
      );
    },
  );

  String _percent(int count, int total) =>
      total == 0 ? 'N/A' : '${(100 * count / total).toStringAsFixed(1)}%';

  Widget _metric(
    BuildContext context,
    String title,
    int value,
    String detail,
    IconData icon,
    String route, {
    bool gold = false,
  }) {
    final colors = Theme.of(context).colorScheme;
    final accent = gold ? colors.secondary : colors.primary;
    return _DashboardPanel(
      accent: accent,
      padding: const EdgeInsets.all(20),
      child: chartDrilldown(
        onTap: () => showChartDetails(
          context,
          title: title,
          subtitle: detail,
          result: _number(value),
          icon: icon,
          rows: [(title: title, value: _number(value), subtitle: null)],
          onOpen: (_) => _open(route),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 178),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: .16),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(9),
                      child: Icon(
                        icon,
                        color:
                            gold &&
                                Theme.of(context).brightness == Brightness.light
                            ? const Color(0xFF725500)
                            : accent,
                        size: 22,
                      ),
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Open $title details',
                    onPressed: () => _open(route),
                    icon: Icon(
                      Icons.arrow_outward,
                      size: 19,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                _number(value),
                style: KaisaTypography.metric(
                  TextStyle(
                    fontSize: 44,
                    height: 1.1,
                    fontWeight: FontWeight.w700,
                    color: colors.primary,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                detail,
                style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _attention(
    BuildContext context,
    String title,
    String detail,
    String value,
    IconData icon,
    String? route,
  ) {
    final colors = Theme.of(context).colorScheme;
    final accent = route != null ? colors.primary : colors.onSurfaceVariant;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 9),
      leading: Icon(icon, color: accent),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(detail),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            value,
            style: KaisaTypography.metric(
              TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: accent,
              ),
            ),
          ),
          if (route != null) ...[
            const SizedBox(width: 8),
            Icon(Icons.chevron_right, color: accent),
          ],
        ],
      ),
      onTap: route == null ? null : () => _open(route),
    );
  }

  Widget _activityRow(BuildContext context, Map<String, dynamic> row) {
    final colors = Theme.of(context).colorScheme;
    final summary = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${row['action'] ?? 'Recorded action'}',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 4),
        Text('${row['subject'] ?? 'Organization'}'),
        const SizedBox(height: 4),
        Text(
          _timestamp(row['created_at']),
          style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      child: LayoutBuilder(
        builder: (context, bounds) {
          final action = TextButton.icon(
            onPressed: () => _open('audit-logs'),
            iconAlignment: IconAlignment.end,
            icon: const Icon(Icons.arrow_forward, size: 18),
            label: const Text('View in Audit Log'),
          );
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.history, color: colors.primary, size: 21),
              const SizedBox(width: 14),
              Expanded(
                child: bounds.maxWidth >= 515
                    ? summary
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [summary, action],
                      ),
              ),
              if (bounds.maxWidth >= 515) action,
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final report = _report;
    final metrics = Map<String, dynamic>.from(report?['metrics'] as Map? ?? {});
    final groups = (report?['groups'] as List? ?? [])
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
    int metric(String key) => (metrics[key] as num?)?.toInt() ?? 0;
    List<Map<String, dynamic>> section(String name) =>
        groups.where((row) => row['section'] == name).toList();
    List<ReportCount> distribution(String name) => [
      for (final row in section(name))
        if (row['label'] case final String label)
          if (row['count'] case final num count)
            (
              label: name == 'Publication status' && label.isNotEmpty
                  ? '${label[0].toUpperCase()}${label.substring(1)}'
                  : label,
              count: count.toInt(),
            ),
    ];
    int status(String name) => section('Publication status')
        .where((row) => row['label'] == name)
        .fold(0, (sum, row) => sum + (row['count'] as num).toInt());
    final residents = metric('Resident profiles');
    final tier2 = metric('Tier 2 residents');
    final organizations = metric('Registered organizations');
    final assigned = metric('Organizations with assigned admin');
    final theme = KaisaTypography.homeTheme(context);

    return Theme(
      data: theme,
      child: Builder(
        builder: (context) {
          final colors = Theme.of(context).colorScheme;
          final background = Theme.of(context).brightness == Brightness.light
              ? const Color(0xFFF9F9FF)
              : theme.scaffoldBackgroundColor;
          return ColoredBox(
            color: background,
            child: LayoutBuilder(
              builder: (context, bounds) => RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.all(bounds.maxWidth < 640 ? 16 : 30),
                  children: [
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1320),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _header(context, report),
                            const SizedBox(height: 18),
                            const Divider(height: 1),
                            const SizedBox(height: 28),
                            if (_loading)
                              const Center(
                                child: Padding(
                                  padding: EdgeInsets.all(28),
                                  child: CircularProgressIndicator(),
                                ),
                              )
                            else if (_failed || report == null)
                              _DashboardPanel(
                                padding: const EdgeInsets.all(20),
                                child: Column(
                                  children: [
                                    Icon(
                                      Icons.error_outline,
                                      color: colors.error,
                                    ),
                                    const SizedBox(height: 10),
                                    const Text(
                                      'Unable to load the dashboard. Check your connection and Community Affairs access.',
                                    ),
                                    TextButton(
                                      onPressed: _load,
                                      child: const Text('Retry'),
                                    ),
                                  ],
                                ),
                              )
                            else ...[
                              _section(
                                context,
                                'Community at a glance',
                                'Current records across all barangays and organization categories.',
                              ),
                              const SizedBox(height: 18),
                              _grid([
                                _metric(
                                  context,
                                  'Resident profiles',
                                  residents,
                                  'Current profile records',
                                  Icons.people_outline,
                                  'residents',
                                ),
                                _metric(
                                  context,
                                  'Tier 2 residents',
                                  tier2,
                                  '${_percent(tier2, residents)} of profiles',
                                  Icons.verified_user_outlined,
                                  'residents',
                                  gold: true,
                                ),
                                _metric(
                                  context,
                                  'Published organizations',
                                  status('published'),
                                  'Of ${_number(organizations)} registered organizations',
                                  Icons.business_outlined,
                                  'organizations',
                                ),
                                _metric(
                                  context,
                                  'Organizations with assigned admin',
                                  assigned,
                                  '${_percent(assigned, organizations)} of registry',
                                  Icons.admin_panel_settings_outlined,
                                  'assignments',
                                  gold: true,
                                ),
                              ], columns: 4),
                              const SizedBox(height: 28),
                              _grid([
                                ReportChartPanel(
                                  title: 'Organizations by category',
                                  subtitle:
                                      'Share of registered organizations by category.',
                                  child: ReportDistribution(
                                    counts: distribution(
                                      'Organization categories',
                                    ),
                                  ),
                                ),
                                ReportChartPanel(
                                  title: 'Organization publication status',
                                  subtitle:
                                      'Share of registry records by publication status.',
                                  child: ReportDistribution(
                                    counts: distribution('Publication status'),
                                  ),
                                ),
                              ], columns: 2),
                              const SizedBox(height: 32),
                              _section(
                                context,
                                'Governance follow-up',
                                'Review records that may require administrative attention.',
                              ),
                              const SizedBox(height: 18),
                              _DashboardPanel(
                                child: Column(
                                  children: [
                                    _attention(
                                      context,
                                      'Organizations without assigned admin',
                                      'All registry statuses. Review assignment eligibility.',
                                      _number(organizations - assigned),
                                      Icons.manage_accounts_outlined,
                                      'assignments',
                                    ),
                                    const Divider(height: 1),
                                    _attention(
                                      context,
                                      'Unpublished organizations',
                                      'Review publication status in the organization registry.',
                                      _number(status('unpublished')),
                                      Icons.visibility_off_outlined,
                                      'organizations',
                                    ),
                                    const Divider(height: 1),
                                    _attention(
                                      context,
                                      'Identity review queue',
                                      'Queue totals are unavailable in this dashboard.',
                                      '—',
                                      Icons.fact_check_outlined,
                                      null,
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 32),
                              _section(
                                context,
                                'Registration activity',
                                'Last 90 calendar days · ${_reportDate(report['from'])} to ${_reportDate(report['to'])} (PHT)',
                              ),
                              const SizedBox(height: 18),
                              _grid([
                                for (final title in [
                                  'New resident profiles by month',
                                  'New organizations by month',
                                ])
                                  CommunityAggregateChart(
                                    title: title,
                                    rows: section(title),
                                    dashboardStyle: true,
                                  ),
                              ], columns: 2),
                              Align(
                                alignment: AlignmentDirectional.centerEnd,
                                child: TextButton.icon(
                                  onPressed: () => _open('reports'),
                                  iconAlignment: IconAlignment.end,
                                  icon: const Icon(Icons.arrow_forward),
                                  label: const Text('Open Reports & Analytics'),
                                ),
                              ),
                              const SizedBox(height: 27),
                              _section(
                                context,
                                'Recent administrative activity',
                                'Latest recorded registry and representative actions.',
                              ),
                              const SizedBox(height: 18),
                              _DashboardPanel(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    if (_auditFailed || _activity.isEmpty)
                                      Padding(
                                        padding: const EdgeInsets.all(18),
                                        child: Text(
                                          _auditFailed
                                              ? 'Unable to retrieve recent activity. Refresh to retry.'
                                              : 'No recorded administrative activity yet.',
                                        ),
                                      )
                                    else
                                      for (
                                        var index = 0;
                                        index < _activity.length;
                                        index++
                                      ) ...[
                                        if (index > 0) const Divider(height: 1),
                                        _activityRow(context, _activity[index]),
                                      ],
                                    Align(
                                      alignment: AlignmentDirectional.centerEnd,
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                        ),
                                        child: TextButton(
                                          onPressed: () => _open('audit-logs'),
                                          child: const Text('View audit logs'),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 32),
                            ],
                            _section(
                              context,
                              'Quick actions',
                              'Open your administrative workspaces.',
                            ),
                            const SizedBox(height: 14),
                            _grid(
                              [
                                for (final (label, detail, icon, path)
                                    in const [
                                      (
                                        'Resident Directory',
                                        'Review resident records',
                                        Icons.people_outline,
                                        'residents',
                                      ),
                                      (
                                        'Organization Registry',
                                        'Manage official records',
                                        Icons.business_outlined,
                                        'organizations',
                                      ),
                                      (
                                        'Admin Assignments',
                                        'Manage representatives',
                                        Icons.admin_panel_settings_outlined,
                                        'assignments',
                                      ),
                                      (
                                        'Reports & Analytics',
                                        'Analyze and export statistics',
                                        Icons.bar_chart,
                                        'reports',
                                      ),
                                      (
                                        'Audit Logs',
                                        'Review recorded actions',
                                        Icons.history,
                                        'audit-logs',
                                      ),
                                      (
                                        'Settings',
                                        'Administrative preferences',
                                        Icons.settings_outlined,
                                        'settings',
                                      ),
                                    ])
                                  _DashboardPanel(
                                    child: ListTile(
                                      leading: Icon(
                                        icon,
                                        color: colors.primary,
                                      ),
                                      title: Text(label),
                                      subtitle: Text(detail),
                                      trailing: const Icon(
                                        Icons.chevron_right,
                                        size: 18,
                                      ),
                                      onTap: () => _open(path),
                                    ),
                                  ),
                              ],
                              columns: 3,
                              gap: 12,
                            ),
                            const SizedBox(height: 18),
                            Text(
                              'Tier 2 counts reflect current entitlements. Assignment counts reflect approved admin memberships across all registry statuses.',
                              style: TextStyle(
                                fontSize: 12,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _DashboardPanel extends StatelessWidget {
  const _DashboardPanel({
    required this.child,
    this.padding = EdgeInsets.zero,
    this.accent,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(10);
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Padding(padding: padding, child: child),
          if (accent != null)
            PositionedDirectional(
              start: 0,
              top: 0,
              bottom: 0,
              width: 4,
              child: IgnorePointer(child: ColoredBox(color: accent!)),
            ),
        ],
      ),
    );
  }
}
