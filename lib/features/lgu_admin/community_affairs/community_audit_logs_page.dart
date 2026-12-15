import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/database_reconciler.dart';

const _forest = Color(0xFF00492C);
const _paper = Color(0xFFF6F8F5);
const _mint = Color(0xFFEAF5EE);

// Retains the original router class name; all records are server sourced.
class VerificationAuditLogsPage extends StatefulWidget {
  const VerificationAuditLogsPage({super.key});
  @override
  State<VerificationAuditLogsPage> createState() =>
      _VerificationAuditLogsPageState();
}

class _VerificationAuditLogsPageState extends State<VerificationAuditLogsPage> {
  final _search = TextEditingController();
  final _client = Supabase.instance.client;
  List<Map<String, dynamic>> _rows = [];
  String _module = 'All';
  int _days = 0, _offset = 0, _total = 0, _registry = 0, _assignments = 0;
  int _request = 0;
  bool _loading = true, _failed = false, _identityAvailable = false;
  DatabaseReconciler? _reconciler;
  @override
  void initState() {
    super.initState();
    _load();
    _reconciler = DatabaseReconciler(
      client: _client,
      tables: const {},
      refresh: () async {
        if (!_loading) await _load(offset: _offset, background: true);
      },
      visible: () => mounted && ModalRoute.isCurrentOf(context) != false,
    );
  }

  @override
  void dispose() {
    _reconciler?.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({int offset = 0, bool background = false}) async {
    final request = ++_request;
    if (!background)
      setState(() {
        _loading = true;
        _failed = false;
        _rows = [];
        _total = 0;
        _registry = 0;
        _assignments = 0;
      });
    try {
      final data = Map<String, dynamic>.from(
        await _client.rpc(
              'kaisa_community_audit_logs',
              params: {
                'p_offset': offset,
                'p_module': _module,
                'p_query': _search.text.trim(),
                'p_days': _days,
              },
            )
            as Map,
      );
      if (!mounted || request != _request) return;
      setState(() {
        _rows = (data['rows'] as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _total = (data['total'] as num).toInt();
        _registry = (data['registry'] as num).toInt();
        _assignments = (data['assignments'] as num).toInt();
        _identityAvailable = data.containsKey('identity');
        _failed = false;
        _offset = offset;
        _loading = false;
      });
    } catch (e) {
      debugPrint(
        'Community audit retrieval failed: ${e is PostgrestException ? e.code : e.runtimeType}',
      );
      if (!mounted || request != _request) return;
      setState(() {
        _failed = true;
        _loading = false;
      });
    }
  }

  String _value(Map<String, dynamic> r, String key) =>
      r[key]?.toString() ?? '—';
  String _date(Map<String, dynamic> r) {
    final date = DateTime.tryParse(_value(r, 'created_at'))?.toLocal();
    return date == null ? '—' : date.toString().split('.').first;
  }

  String _csv(String value) {
    var s = value.replaceAll('\r', ' ').replaceAll('\n', ' ');
    if (RegExp(r'^\s*[=+@\-]').hasMatch(s)) s = "'$s";
    return '"${s.replaceAll('"', '""')}"';
  }

  Future<void> _copy() async {
    final lines = <List<String>>[
      [
        'Timestamp (server ISO)',
        'Module',
        'Action',
        'Organization',
        'Reference',
        'Actor',
        'Actor UUID',
        'Affected resident',
        'Previous',
        'New',
        'Details',
      ],
      for (final r in _rows)
        [
          for (final k in [
            'created_at',
            'category',
            'action',
            'subject',
            'reference',
            'actor',
            'performed_by',
            'affected_user',
            'previous_value',
            'new_value',
            'details',
          ])
            _value(r, k),
        ],
    ];
    try {
      await Clipboard.setData(
        ClipboardData(
          text: '\uFEFF${lines.map((r) => r.map(_csv).join(',')).join('\r\n')}',
        ),
      );
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Current page copied as CSV. Handle administrative records securely.',
            ),
          ),
        );
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Clipboard unavailable.')));
    }
  }

  void _details(Map<String, dynamic> r) => showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(_value(r, 'action')),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final entry in {
                'Organization': 'subject',
                'Module': 'category',
                'Administrator': 'actor',
                'Administrator UUID': 'performed_by',
                'Affected resident': 'affected_user',
                'Organization UUID': 'reference',
                'Previous value': 'previous_value',
                'New value': 'new_value',
                'Reason / details': 'details',
                'Server timestamp': 'created_at',
                'Audit record UUID': 'id',
              }.entries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.key,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          color: _forest,
                        ),
                      ),
                      SelectableText(_value(r, entry.value)),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Close'),
        ),
      ],
    ),
  );
  Widget _stat(String label, int value, IconData icon) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Icon(icon, color: _forest),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _loading || _failed ? '—' : '$value',
                  style: const TextStyle(
                    fontFamily: 'Outfit',
                    fontSize: 26,
                    fontWeight: FontWeight.bold,
                    color: _forest,
                  ),
                ),
                Text(label),
              ],
            ),
          ),
        ],
      ),
    ),
  );
  @override
  Widget build(BuildContext context) => Material(
    color: _paper,
    child: LayoutBuilder(
      builder: (context, c) => ListView(
        padding: EdgeInsets.all(c.maxWidth < 650 ? 16 : 26),
        children: [
          const Text(
            'KAISA / COMMUNITY AFFAIRS / GOVERNANCE',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: _forest,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 8,
            children: [
              const Text(
                'Audit Logs',
                style: TextStyle(
                  fontFamily: 'Outfit',
                  fontSize: 30,
                  fontWeight: FontWeight.bold,
                  color: _forest,
                ),
              ),
              OutlinedButton.icon(
                onPressed: _loading ? null : () => _load(),
                icon: const Icon(Icons.refresh),
                label: const Text('Refresh'),
              ),
            ],
          ),
          const Text(
            'Review persistent organization registry and administrator assignment activity.',
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, box) {
              final columns = box.maxWidth >= 780
                  ? 3
                  : box.maxWidth >= 480
                  ? 2
                  : 1;
              final width = (box.maxWidth - 12 * (columns - 1)) / columns;
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  SizedBox(
                    width: width,
                    child: _stat(
                      'Matching records',
                      _total,
                      Icons.receipt_long,
                    ),
                  ),
                  SizedBox(
                    width: width,
                    child: _stat('Registry actions', _registry, Icons.business),
                  ),
                  SizedBox(
                    width: width,
                    child: _stat(
                      'Assignment actions',
                      _assignments,
                      Icons.admin_panel_settings,
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 16,
                    runSpacing: 8,
                    children: [
                      const Text(
                        'Administrative activity',
                        style: TextStyle(
                          fontFamily: 'Outfit',
                          fontSize: 19,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: _loading || _failed || _rows.isEmpty
                            ? null
                            : _copy,
                        icon: const Icon(Icons.copy),
                        label: const Text('Copy page CSV'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _search,
                    maxLength: 200,
                    onSubmitted: (_) => _load(),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search),
                      hintText:
                          'Search organization, action, administrator or reference',
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        onPressed: () => _load(),
                        icon: const Icon(Icons.search),
                        tooltip: 'Apply search',
                      ),
                    ),
                  ),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SizedBox(
                        width: 220,
                        child: DropdownButtonFormField<String>(
                          initialValue: _module,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Module',
                            border: OutlineInputBorder(),
                          ),
                          items: [
                            for (final s in [
                              'All',
                              'Organization Registry',
                              'Admin Assignments',
                              if (_identityAvailable) 'Identity Verification',
                            ])
                              DropdownMenuItem(value: s, child: Text(s)),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              setState(() => _module = v);
                              _load();
                            }
                          },
                        ),
                      ),
                      SizedBox(
                        width: 160,
                        child: DropdownButtonFormField<int>(
                          initialValue: _days,
                          decoration: const InputDecoration(
                            labelText: 'Period',
                            border: OutlineInputBorder(),
                          ),
                          items: [
                            for (final d in [0, 7, 30, 90])
                              DropdownMenuItem(
                                value: d,
                                child: Text(
                                  d == 0 ? 'All time' : 'Last $d days',
                                ),
                              ),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              setState(() => _days = v);
                              _load();
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (_loading)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: CircularProgressIndicator(),
                      ),
                    )
                  else if (_failed)
                    Center(
                      child: Column(
                        children: [
                          const Text(
                            'Unable to retrieve audit records. Check Community Affairs access and SQL setup.',
                          ),
                          TextButton(
                            onPressed: () => _load(),
                            child: const Text('Retry'),
                          ),
                        ],
                      ),
                    )
                  else if (_rows.isEmpty)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Text('No matching audit records.'),
                      ),
                    )
                  else ...[
                    Text(
                      '${_offset + 1}–${_offset + _rows.length} of $_total records',
                    ),
                    const SizedBox(height: 8),
                    if (c.maxWidth < 900) ...[
                      for (final r in _rows)
                        ListTile(
                          leading: const Icon(Icons.history, color: _forest),
                          title: Text(_value(r, 'action')),
                          subtitle: Text(
                            '${_value(r, 'subject')}\n${_date(r)} · ${_value(r, 'actor')}',
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => _details(r),
                        ),
                    ] else
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: DataTable(
                          headingRowColor: const WidgetStatePropertyAll(_mint),
                          columns: const [
                            DataColumn(label: Text('TIME (LOCAL)')),
                            DataColumn(label: Text('MODULE')),
                            DataColumn(label: Text('ACTION')),
                            DataColumn(label: Text('ORGANIZATION')),
                            DataColumn(label: Text('ADMINISTRATOR')),
                            DataColumn(label: Text('DETAILS')),
                          ],
                          rows: [
                            for (final r in _rows)
                              DataRow(
                                cells: [
                                  DataCell(Text(_date(r))),
                                  DataCell(Text(_value(r, 'category'))),
                                  DataCell(Text(_value(r, 'action'))),
                                  DataCell(
                                    SizedBox(
                                      width: 200,
                                      child: Text(
                                        _value(r, 'subject'),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ),
                                  DataCell(
                                    SizedBox(
                                      width: 180,
                                      child: Text(
                                        _value(r, 'actor'),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ),
                                  DataCell(
                                    IconButton(
                                      icon: const Icon(
                                        Icons.visibility_outlined,
                                      ),
                                      tooltip: 'View audit details',
                                      onPressed: () => _details(r),
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ),
                    Wrap(
                      spacing: 12,
                      children: [
                        OutlinedButton(
                          onPressed: _offset == 0
                              ? null
                              : () => _load(offset: _offset - 50),
                          child: const Text('Previous'),
                        ),
                        OutlinedButton(
                          onPressed: _offset + _rows.length >= _total
                              ? null
                              : () => _load(offset: _offset + 50),
                          child: const Text('Next'),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'The audit trail records supported administrative actions and is read-only.',
            style: TextStyle(fontSize: 12),
          ),
        ],
      ),
    ),
  );
}
