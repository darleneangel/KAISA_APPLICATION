import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'community_analytics_charts.dart';

// Retain the existing router class name and backend role identifiers.
class VerificationDashboardPage extends StatefulWidget {
  const VerificationDashboardPage({super.key});
  @override
  State<VerificationDashboardPage> createState() => _VerificationDashboardPageState();
}

class _VerificationDashboardPageState extends State<VerificationDashboardPage> {
  static const forest = Color(0xFF00492C);
  static const gold = Color(0xFFFBBA16);
  static const paper = Color(0xFFF6F8F5);
  static const mint = Color(0xFFEAF5EE);
  static const muted = Color(0xFF687B70);
  static const base = '/lgu-admin/verification';
  final _client = Supabase.instance.client;
  Map<String, dynamic>? _report;
  List<Map<String, dynamic>> _activity = [];
  bool _loading = true, _auditFailed = false, _failed = false;
  int _request = 0;

  String _day(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  String _timestamp(dynamic raw) {
    final t = DateTime.tryParse('$raw')?.toUtc().add(const Duration(hours: 8));
    if (t == null) return 'Time unavailable';
    return '${_day(t)} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')} PHT';
  }
  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    final token = ++_request;
    setState(() { _loading = true; _failed = false; _auditFailed = false; _report = null; _activity = []; });
    final userId = _client.auth.currentUser?.id;
    bool valid() => mounted && token == _request && userId != null && _client.auth.currentUser?.id == userId;
    try {
      final now = DateTime.now().toUtc().add(const Duration(hours: 8));
      final today = DateTime.utc(now.year, now.month, now.day);
      final raw = await _client.rpc('kaisa_community_report', params: {
        'p_from': _day(today.subtract(const Duration(days: 89))),
        'p_to': _day(today), 'p_barangay': null, 'p_category': null,
      });
      if (!valid()) return;
      final report = Map<String, dynamic>.from(raw as Map);
      setState(() { _report = report; });
      try {
        final audit = Map<String, dynamic>.from(await _client.rpc('kaisa_community_audit_logs', params: {
          'p_offset': 0, 'p_module': 'All', 'p_query': '', 'p_days': 0,
        }) as Map);
        if (!valid()) return;
        final rows = (audit['rows'] as List).map((r) => Map<String, dynamic>.from(r as Map)).take(5).toList();
        setState(() { _activity = rows; });
      } catch (e) {
        if (!valid()) return;
        debugPrint('Dashboard audit retrieval failed: ${e.runtimeType}');
        setState(() => _auditFailed = true);
      }
      if (valid()) setState(() => _loading = false);
    } catch (e) {
      if (!mounted || token != _request) return;
      debugPrint('Dashboard report retrieval failed: ${e.runtimeType}');
      setState(() { _failed = true; _loading = false; _report = null; _activity = []; });
    }
  }

  Widget _panel(Widget child) => Container(
    width: double.infinity, padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: const Color(0xFFE1EAE4))), child: child,
  );
  Widget _section(String title, String subtitle) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: forest)),
    const SizedBox(height: 4), Text(subtitle, style: const TextStyle(fontSize: 12, color: muted)),
  ]);
  Widget _grid(List<Widget> children, {double minWidth = 240, int maxColumns = 4}) => LayoutBuilder(builder: (_, c) {
    final columns = (c.maxWidth / minWidth).floor().clamp(1, maxColumns).toInt();
    final width = (c.maxWidth - 12 * (columns - 1)) / columns;
    return Wrap(spacing: 12, runSpacing: 12, children: [for (final child in children) SizedBox(width: width, child: child)]);
  });
  String _percent(int count, int total) => total == 0 ? 'N/A' : '${(100 * count / total).toStringAsFixed(1)}%';
  Widget _metric(String title, int value, String detail, IconData icon, String route) => _panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Row(children: [Icon(icon, color: forest, size: 26), const Spacer(), IconButton(tooltip: 'Open $title details', onPressed: () => context.go('$base/$route'), icon: const Icon(Icons.arrow_outward, size: 19, color: forest))]),
    Text('$value', style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w800, color: forest)),
    Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
    const SizedBox(height: 5), Text(detail, style: const TextStyle(color: muted, fontSize: 12)),
  ]));
  Widget _attention(String title, String detail, String value, IconData icon, String? route) => ListTile(
    contentPadding: EdgeInsets.zero, leading: Icon(icon, color: forest), title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)), subtitle: Text(detail),
    trailing: Row(mainAxisSize: MainAxisSize.min, children: [Text(value, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.bold, color: forest)), if (route != null) const Icon(Icons.chevron_right)]),
    onTap: route == null ? null : () => context.go('$base/$route'),
  );
  Widget _shortcut(String title, String detail, IconData icon, String route) => _panel(ListTile(
    contentPadding: EdgeInsets.zero, leading: Icon(icon, color: forest), title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text(detail), trailing: const Icon(Icons.chevron_right, size: 18), onTap: () => context.go('$base/$route'),
  ));

  @override
  Widget build(BuildContext context) {
    final report = _report;
    final metrics = Map<String, dynamic>.from(report?['metrics'] as Map? ?? {});
    final groups = (report?['groups'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    int metric(String key) => (metrics[key] as num).toInt();
    List<Map<String, dynamic>> section(String name) => groups.where((r) => r['section'] == name).toList();
    int status(String name) => section('Publication status').where((r) => r['label'] == name).fold<int>(0, (sum, r) => sum + (r['count'] as num).toInt());
    return ColoredBox(color: paper, child: LayoutBuilder(builder: (_, bounds) => RefreshIndicator(onRefresh: _load, child: ListView(
      physics: const AlwaysScrollableScrollPhysics(), padding: EdgeInsets.all(bounds.maxWidth < 640 ? 14 : 26), children: [
        Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1260), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(width: double.infinity, padding: const EdgeInsets.all(24), decoration: BoxDecoration(color: forest, borderRadius: BorderRadius.circular(20)), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('KAISA / COMMUNITY AFFAIRS / OVERVIEW', style: TextStyle(color: gold, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1)),
            const SizedBox(height: 12), const Text('Community Affairs Dashboard', style: TextStyle(color: Colors.white, fontSize: 29, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8), const Text('Manage resident records, organization governance and administrative activity.', style: TextStyle(color: Colors.white70)),
            const SizedBox(height: 16), Wrap(spacing: 12, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
              FilledButton.icon(style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: forest), onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh), label: const Text('Refresh data')),
              if (report != null) Text('Snapshot: ${_timestamp(report['generated_at'])}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
            ]),
          ])),
          const SizedBox(height: 20),
          if (_loading) const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()))
          else if (_failed || report == null) _panel(Column(children: [const Icon(Icons.error_outline, color: forest, size: 30), const SizedBox(height: 10), const Text('Unable to load the dashboard. Check your connection and Community Affairs access.'), TextButton(onPressed: _load, child: const Text('Retry'))]))
          else ...[
            _section('Community at a glance', 'Current records across all barangays and organization categories.'), const SizedBox(height: 12),
            _grid([
              _metric('Resident profiles', metric('Resident profiles'), 'Current profile records', Icons.people_outline, 'residents'),
              _metric('Tier 2 residents', metric('Tier 2 residents'), '${_percent(metric('Tier 2 residents'), metric('Resident profiles'))} of profiles', Icons.verified_user_outlined, 'residents'),
              _metric('Published organizations', status('published'), 'Of ${metric('Registered organizations')} registered organizations', Icons.business_outlined, 'organizations'),
              _metric('Organizations with assigned admin', metric('Organizations with assigned admin'), '${_percent(metric('Organizations with assigned admin'), metric('Registered organizations'))} of registry', Icons.admin_panel_settings_outlined, 'assignments'),
            ]), const SizedBox(height: 24),
            _section('Governance follow-up', 'Review records that may require administrative attention.'), const SizedBox(height: 12),
            _panel(Column(children: [
              _attention('Organizations without assigned admin', 'All registry statuses; review assignment eligibility.', '${metric('Registered organizations') - metric('Organizations with assigned admin')}', Icons.person_search, 'assignments'), const Divider(),
              _attention('Unpublished organizations', 'Review publication status; not necessarily an issue.', '${status('unpublished')}', Icons.visibility_off_outlined, 'organizations'), const Divider(),
              _attention('Identity review queue', 'Live verification workflow not connected yet.', '—', Icons.fact_check_outlined, null),
            ])), const SizedBox(height: 24),
            _section('Registration activity', 'Last 90 calendar days · ${report['from']} to ${report['to']} (PHT).'), const SizedBox(height: 12),
            _grid([for (final name in ['New resident profiles by month', 'New organizations by month']) CommunityAggregateChart(title: name, rows: section(name))], minWidth: 330, maxColumns: 2),
            const SizedBox(height: 10), Align(alignment: Alignment.centerRight, child: TextButton.icon(onPressed: () => context.go('$base/reports'), icon: const Icon(Icons.arrow_forward), label: const Text('Open Reports & Analytics'))), const SizedBox(height: 24),
            _section('Recent administrative activity', 'Latest recorded registry and representative actions.'), const SizedBox(height: 12),
            _panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (_auditFailed) const Text('Unable to retrieve recent activity. Refresh to retry.')
              else if (_activity.isEmpty) const Text('No recorded administrative activity yet.')
              else for (final row in _activity) ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.history, color: forest), title: Text('${row['action'] ?? 'Recorded action'}'), subtitle: Text('${row['subject'] ?? 'Organization'}\n${_timestamp(row['created_at'])}')),
              Align(alignment: Alignment.centerRight, child: TextButton(onPressed: () => context.go('$base/audit-logs'), child: const Text('View audit logs'))),
            ])), const SizedBox(height: 24),
          ],
          _section('Quick actions', 'Open your administrative workspaces.'), const SizedBox(height: 12),
          _grid([
            _shortcut('Resident Directory', 'Review resident records', Icons.people_outline, 'residents'),
            _shortcut('Organization Registry', 'Manage official records', Icons.business_outlined, 'organizations'),
            _shortcut('Admin Assignments', 'Manage representatives', Icons.admin_panel_settings_outlined, 'assignments'),
            _shortcut('Reports & Analytics', 'Analyze and export statistics', Icons.bar_chart, 'reports'),
            _shortcut('Audit Logs', 'Review recorded actions', Icons.history, 'audit-logs'),
            _shortcut('Settings', 'Administrative preferences', Icons.settings_outlined, 'settings'),
          ], minWidth: 280, maxColumns: 3),
          const SizedBox(height: 20), const Text('Tier 2 counts reflect current entitlements, not verification decisions. Assignment counts reflect approved Admin memberships across all registry statuses. Audit history is limited to recorded actions.', style: TextStyle(fontSize: 12, color: muted)),
        ]))),
      ],
    ))));
  }
}
