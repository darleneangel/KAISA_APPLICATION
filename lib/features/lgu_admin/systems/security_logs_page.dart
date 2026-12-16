import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class SecurityLogsPage extends StatefulWidget {
  const SecurityLogsPage({super.key, this.loadLogs});
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>)? loadLogs;

  @override
  State<SecurityLogsPage> createState() => _SecurityLogsPageState();
}

class _SecurityLogsPageState extends State<SecurityLogsPage> {
  final _searchController = TextEditingController();
  StreamSubscription<AuthState>? _auth;
  static const _pageSize = 25;
  int _days = 30, _page = 0, _request = 0;
  String _source = '', _search = '';
  bool _loading = true;
  String? _error;
  Map<String, dynamic>? _data;

  @override
  void initState() {
    super.initState();
    if (widget.loadLogs == null) {
      _auth = Supabase.instance.client.auth.onAuthStateChange.listen((_) {
        if (mounted) unawaited(_load());
      });
    }
    unawaited(_load());
  }

  @override
  void dispose() {
    _request++;
    _auth?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    final request = ++_request;
    setState(() { _loading = true; _error = null; _data = null; });
    try {
      final params = <String, dynamic>{
        'p_days': _days, 'p_source': _source.isEmpty ? null : _source,
        'p_search': _search.isEmpty ? null : _search,
        'p_limit': _pageSize, 'p_offset': _page * _pageSize,
      };
      final loader = widget.loadLogs;
      final client = loader == null ? Supabase.instance.client : null;
      final uid = client?.auth.currentUser?.id;
      final data = await (loader != null ? loader(params) :
        client!.rpc<Map<String, dynamic>>('kaisa_systems_security_logs', params: params))
          .timeout(const Duration(seconds: 30));
      if (!mounted || request != _request) return;
      if (client != null && (uid == null || client.auth.currentUser?.id != uid)) {
        throw StateError('Account changed');
      }
      if (data['total'] is! num || data['summary'] is! Map || data['rows'] is! List) {
        throw const FormatException('Invalid security log response');
      }
      final total = (data['total'] as num).toInt();
      if (_page > 0 && _page * _pageSize >= total) {
        _page = total == 0 ? 0 : (total - 1) ~/ _pageSize;
        await _load();
        return;
      }
      setState(() { _data = data; _loading = false; });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        _data = null; _loading = false;
        _error = 'Unable to load security logs. Check your Systems access and connection.';
      });
    }
  }

  void _searchNow() {
    setState(() { _search = _searchController.text.trim(); _page = 0; });
    unawaited(_load());
  }

  String _date(dynamic value) {
    final d = DateTime.tryParse(value?.toString() ?? '')?.toUtc().add(const Duration(hours: 8));
    if (d == null) return '—';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)} · ${two(d.hour)}:${two(d.minute)}:${two(d.second)} PHT';
  }

  String _label(dynamic value) {
    final text = value?.toString() ?? 'Unclassified';
    final words = text.replaceAll('_', ' ').replaceAll('.', ' ').split(' ');
    return words.map((w) => w.isEmpty ? '' : '${w[0].toUpperCase()}${w.substring(1)}').join(' ');
  }

  Widget _metric(String label, dynamic value, IconData icon) => SizedBox(
    width: 230,
    child: Card(child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: Theme.of(context).colorScheme.primary),
        const SizedBox(height: 8),
        Text(value?.toString() ?? '—', style: Theme.of(context).textTheme.headlineMedium),
        Text(label),
      ]),
    )),
  );

  Widget _event(Map<String, dynamic> row) {
    final isAuth = row['source'] == 'auth';
    final action = _label(row['action']);
    return Card(child: ExpansionTile(
      leading: Icon(isAuth ? Icons.lock_outline : Icons.admin_panel_settings_outlined),
      title: Text(action),
      subtitle: Text('${isAuth ? 'Authentication' : 'Organization staff'} · ${_date(row['created_at'])}'),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (label, key) in [
          ('Event ID', 'event_id'), ('Action key', 'action'),
          ('Actor account ID', 'actor_id'), ('Target account ID', 'target_id'),
          ('Organization ID', 'organization_id'),
        ])
          if (row[key] != null)
            Padding(padding: const EdgeInsets.only(top: 6),
              child: SelectableText('$label: ${row[key]}')),
      ],
    ));
  }

  @override
  Widget build(BuildContext context) {
    final summary = _data?['summary'] as Map?;
    final rows = (_data?['rows'] as List? ?? [])
        .map((r) => Map<String, dynamic>.from(r as Map)).toList();
    final total = (_data?['total'] as num?)?.toInt() ?? 0;
    return LayoutBuilder(builder: (context, constraints) => ListView(
      padding: EdgeInsets.all(constraints.maxWidth < 650 ? 16 : 24),
      children: [
        Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12, runSpacing: 8, children: [
            Text('Security & Audit Logs', style: Theme.of(context).textTheme.headlineMedium),
            OutlinedButton.icon(onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh), label: const Text('Refresh logs')),
          ]),
        const SizedBox(height: 6),
        const Text('Review recorded authentication and organization staff access activity.'),
        const SizedBox(height: 18),
        if (summary != null) ...[
          Wrap(spacing: 8, runSpacing: 8, children: [
            _metric('Recorded events', summary['total'], Icons.history),
            _metric('Authentication events', summary['auth'], Icons.lock_outline),
            _metric('Staff access events', summary['staff'], Icons.manage_accounts_outlined),
          ]),
          const SizedBox(height: 8),
          if (summary['auth'] == 0)
            const Card(child: Padding(
              padding: EdgeInsets.all(16),
              child: Text('No authentication rows are stored for this period. Check Auth audit database logging in Supabase. This does not establish that no authentication activity occurred.'),
            )),
        ],
        const SizedBox(height: 12),
        Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
          SizedBox(width: constraints.maxWidth < 400 ? constraints.maxWidth - 32 : 300,
            child: TextField(controller: _searchController, maxLength: 100,
              onSubmitted: (_) => _searchNow(),
              decoration: InputDecoration(labelText: 'Search action key or actor ID', counterText: '',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(tooltip: 'Search logs', onPressed: _searchNow, icon: const Icon(Icons.search))))),
          SizedBox(width: 210, child: DropdownButtonFormField<int>(
            initialValue: _days, isExpanded: true,
            decoration: const InputDecoration(labelText: 'Date range', border: OutlineInputBorder()),
            items: [for (final days in [7,30,90]) DropdownMenuItem(value: days, child: Text('Last $days days'))],
            onChanged: (v) { if (v == null) return; setState(() { _days = v; _page = 0; }); unawaited(_load()); },
          )),
          SizedBox(width: 230, child: DropdownButtonFormField<String>(
            initialValue: _source, isExpanded: true,
            decoration: const InputDecoration(labelText: 'Source', border: OutlineInputBorder()),
            items: const [
              DropdownMenuItem(value: '', child: Text('All sources')),
              DropdownMenuItem(value: 'auth', child: Text('Authentication')),
              DropdownMenuItem(value: 'staff', child: Text('Organization staff')),
            ],
            onChanged: (v) { if (v == null) return; setState(() { _source = v; _page = 0; }); unawaited(_load()); },
          )),
        ]),
        const SizedBox(height: 20),
        if (_loading) const LinearProgressIndicator()
        else if (_error != null)
          Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(
            crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_error!), TextButton(onPressed: _load, child: const Text('Retry')),
            ])))
        else ...[
          Text('$total matching events', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          if (rows.isEmpty) const Card(child: Padding(
            padding: EdgeInsets.all(32), child: Center(child: Text('No recorded events match these filters.')))),
          for (final row in rows) _event(row),
          Wrap(alignment: WrapAlignment.end, crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, children: [
            Text(total == 0 ? '0 events' : '${_page * _pageSize + 1}–${_page * _pageSize + rows.length} of $total'),
            IconButton(tooltip: 'Previous page', onPressed: _page == 0 ? null : () {
              setState(() => _page--); unawaited(_load());
            }, icon: const Icon(Icons.chevron_left)),
            IconButton(tooltip: 'Next page', onPressed: (_page + 1) * _pageSize >= total ? null : () {
              setState(() => _page++); unawaited(_load());
            }, icon: const Icon(Icons.chevron_right)),
          ]),
        ],
        const SizedBox(height: 16),
        const Text('Read-only records from Auth audit storage and organization staff audit logs. Raw payloads, IP addresses and credentials are not displayed. Not a complete incident detection or platform audit system.'),
      ],
    ));
  }
}
