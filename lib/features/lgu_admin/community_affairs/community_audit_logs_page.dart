import '../../../core/search/search_query.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _forest = Color(0xFF00492C);
const _paper = Color(0xFFF6F8F5);
const _mint = Color(0xFFEAF5EE);
const _gold = Color(0xFFFDBC19);
const _ink = Color(0xFF173D2B);
const _muted = Color(0xFF687B70);
const _line = Color(0xFFE2EBE4);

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
  String _actionFilter = 'All';
  String _adminFilter = 'All';
  bool _sortDescending = true;
  int _days = 0, _offset = 0, _total = 0, _registry = 0, _assignments = 0;
  int _request = 0;
  bool _loading = true,
      _failed = false,
      _identityAvailable = false,
      _authAvailable = false;
  bool _realtimeConnected = false;
  bool _queryInFlight = false;
  DateTime? _lastUpdated;
  RealtimeChannel? _realtimeChannel;
  Timer? _refreshDebounce, _reconcileTimer, _searchDebounce;

  @override
  void initState() {
    super.initState();
    _load();
    _watchRealtime();
    _reconcileTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (_isVisible && !_queryInFlight) {
        _load(offset: _offset, background: true);
      }
    });
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _reconcileTimer?.cancel();
    _refreshDebounce?.cancel();
    final channel = _realtimeChannel;
    if (channel != null) unawaited(_client.removeChannel(channel));
    _search.dispose();
    super.dispose();
  }

  bool get _isVisible => mounted && ModalRoute.isCurrentOf(context) != false;

  void _watchRealtime() {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return;

    final channel = _client.channel('community-audit:$userId');
    for (final table in const [
      'kaisa_organizations',
      'kaisa_organization_memberships',
      'kaisa_entitlements',
      'kaisa_community_admin_settings',
    ]) {
      channel.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: table,
        callback: (_) => _scheduleRefresh(),
      );
    }
    _realtimeChannel = channel.subscribe((status, _) {
      final connected = status == RealtimeSubscribeStatus.subscribed;
      if (mounted && connected != _realtimeConnected) {
        setState(() => _realtimeConnected = connected);
      }
      if (connected) _scheduleRefresh();
    });
  }

  void _scheduleRefresh() {
    if (!_isVisible) return;
    _refreshDebounce?.cancel();
    _refreshDebounce = Timer(const Duration(milliseconds: 400), () {
      if (_isVisible && !_queryInFlight) {
        _load(offset: _offset, background: true);
      }
    });
  }

  Future<void> _load({
    int offset = 0,
    bool background = false,
    bool supersede = false,
  }) async {
    if (_queryInFlight && !supersede) return;
    _queryInFlight = true;
    final request = ++_request;
    if (!background) {
      setState(() {
        _loading = true;
        _failed = false;
        _rows = [];
        _total = 0;
        _registry = 0;
        _assignments = 0;
      });
    }
    try {
      final data = Map<String, dynamic>.from(
        await _client.rpc(
              'kaisa_community_audit_logs',
              params: {
                'p_offset': offset,
                'p_module': _module,
                'p_query': SearchQuery(_search.text).text,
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
        _authAvailable = data.containsKey('authentication');
        if (!_availableActions.contains(_actionFilter)) {
          _actionFilter = 'All';
        }
        if (!_availableAdmins.contains(_adminFilter)) {
          _adminFilter = 'All';
        }
        _failed = false;
        _offset = offset;
        _loading = false;
        _lastUpdated = DateTime.now();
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
    } finally {
      if (request == _request) _queryInFlight = false;
    }
  }

  String _value(Map<String, dynamic> r, String key) {
    final v = r[key]?.toString().trim();
    return (v == null || v.isEmpty) ? '—' : v;
  }

  String? _optionalValue(Map<String, dynamic> r, String key) {
    final v = r[key]?.toString().trim();
    return (v == null || v.isEmpty) ? null : v;
  }

  List<String> get _availableActions {
    final items = <String>{
      for (final r in _rows)
        if ((r['action']?.toString().trim() ?? '').isNotEmpty)
          r['action'].toString().trim(),
    }.toList()..sort();
    return ['All', ...items];
  }

  List<String> get _availableAdmins {
    final items = <String>{
      for (final r in _rows)
        if ((r['actor']?.toString().trim() ?? '').isNotEmpty)
          r['actor'].toString().trim(),
    }.toList()..sort();
    return ['All', ...items];
  }

  List<Map<String, dynamic>> get _visibleRows {
    final list = _rows.where((r) {
      if (_actionFilter != 'All' && _value(r, 'action') != _actionFilter) {
        return false;
      }
      if (_adminFilter != 'All' && _value(r, 'actor') != _adminFilter) {
        return false;
      }
      return true;
    }).toList();
    list.sort((a, b) {
      final da = DateTime.tryParse(a['created_at']?.toString() ?? '');
      final db = DateTime.tryParse(b['created_at']?.toString() ?? '');
      if (da == null && db == null) return 0;
      if (da == null) return 1;
      if (db == null) return -1;
      return _sortDescending ? db.compareTo(da) : da.compareTo(db);
    });
    return list;
  }

  static const _fullMonths = [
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

  String _date(Map<String, dynamic> r) {
    final parsed = DateTime.tryParse(r['created_at']?.toString() ?? '');
    if (parsed == null) return '—';
    final manila = parsed.toUtc().add(const Duration(hours: 8));
    final month = _fullMonths[manila.month - 1];
    final hour12 = manila.hour % 12 == 0 ? 12 : manila.hour % 12;
    final minute = manila.minute.toString().padLeft(2, '0');
    final period = manila.hour >= 12 ? 'PM' : 'AM';
    return '$month ${manila.day}, ${manila.year} $hour12:$minute $period';
  }

  String _csv(String value) {
    var s = value.replaceAll('\r', ' ').replaceAll('\n', ' ');
    if (RegExp(r'^\s*[=+@\-]').hasMatch(s)) s = "'$s";
    return '"${s.replaceAll('"', '""')}"';
  }

  Future<void> _copy() async {
    final exportRows = _visibleRows;
    final lines = <List<String>>[
      [
        'Administrator',
        'Administrator Role',
        'Action',
        'Subject',
        'Date & Time (Asia/Manila)',
        'Timestamp (server ISO)',
        'Activity Type',
        'Reference',
        'Actor UUID',
        'Affected Resident',
        'Previous State',
        'Resulting State',
        'Details',
      ],
      for (final r in exportRows)
        [
          _value(r, 'actor'),
          _value(r, 'actor_role'),
          _value(r, 'action'),
          _value(r, 'subject'),
          _date(r),
          _value(r, 'created_at'),
          _value(r, 'category'),
          _value(r, 'reference'),
          _value(r, 'performed_by'),
          _value(r, 'affected_user'),
          _value(r, 'previous_value'),
          _value(r, 'new_value'),
          _value(r, 'details'),
        ],
    ];
    try {
      await Clipboard.setData(
        ClipboardData(
          text: '\uFEFF${lines.map((r) => r.map(_csv).join(',')).join('\r\n')}',
        ),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Current page copied as CSV. Handle administrative records securely.',
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Clipboard unavailable.')));
      }
    }
  }

  void _details(Map<String, dynamic> r) {
    final detailItems = <(String, String)>[
      ('Administrator', _value(r, 'actor')),
      if (_optionalValue(r, 'actor_role') != null)
        ('Administrator role', _optionalValue(r, 'actor_role')!),
      ('Action performed', _value(r, 'action')),
      ('Subject', _value(r, 'subject')),
      ('Date & time (Asia/Manila)', _date(r)),
      ('Action description', _value(r, 'details')),
      if (_optionalValue(r, 'previous_value') != null)
        ('Previous state', _optionalValue(r, 'previous_value')!),
      if (_optionalValue(r, 'new_value') != null)
        ('Resulting state', _optionalValue(r, 'new_value')!),
      if (_optionalValue(r, 'affected_user') != null)
        ('Affected resident', _optionalValue(r, 'affected_user')!),
      if (_optionalValue(r, 'category') != null)
        ('Activity type', _optionalValue(r, 'category')!),
      if (_optionalValue(r, 'reference') != null)
        ('Reference ID', _optionalValue(r, 'reference')!),
      if (_optionalValue(r, 'id') != null)
        ('Audit record ID', _optionalValue(r, 'id')!),
    ];

    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Expanded(
              child: Text(
                _value(r, 'action'),
                style: const TextStyle(
                  fontFamily: 'Outfit',
                  fontWeight: FontWeight.w700,
                  color: _ink,
                ),
              ),
            ),
            _actionPill(_value(r, 'action')),
          ],
        ),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (label, val) in detailItems)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: _forest,
                          ),
                        ),
                        const SizedBox(height: 2),
                        SelectableText(
                          val,
                          style: const TextStyle(fontSize: 13, color: _ink),
                        ),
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
  }

  Widget _stat(String label, int value, IconData icon) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: _line),
      boxShadow: const [
        BoxShadow(
          color: Color(0x0800492C),
          blurRadius: 18,
          offset: Offset(0, 6),
        ),
      ],
    ),
    child: Row(
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: _mint,
            borderRadius: BorderRadius.circular(13),
          ),
          child: Icon(icon, color: _forest),
        ),
        const SizedBox(width: 14),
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
              Text(label, style: const TextStyle(color: _muted, fontSize: 12)),
            ],
          ),
        ),
      ],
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
            'KAISA  /  COMMUNITY AFFAIRS  /  GOVERNANCE',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.1,
              color: _forest,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 12,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: _mint,
                      borderRadius: BorderRadius.circular(15),
                    ),
                    child: const Icon(
                      Icons.history_rounded,
                      color: _forest,
                      size: 25,
                    ),
                  ),
                  const SizedBox(width: 14),
                  const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Audit Logs',
                        style: TextStyle(
                          fontFamily: 'Outfit',
                          fontSize: 30,
                          fontWeight: FontWeight.bold,
                          color: _forest,
                        ),
                      ),
                      Text(
                        'Governance activity and administrative history',
                        style: TextStyle(color: _muted, fontSize: 12),
                      ),
                    ],
                  ),
                ],
              ),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: _realtimeConnected
                          ? _mint
                          : const Color(0xFFFFF6DC),
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(
                        color: _realtimeConnected ? _line : _gold,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _realtimeConnected
                              ? Icons.wifi_tethering_rounded
                              : Icons.sync_rounded,
                          size: 16,
                          color: _realtimeConnected ? _forest : _muted,
                        ),
                        const SizedBox(width: 7),
                        Text(
                          _realtimeConnected
                              ? 'Live signals · 15s reconciliation'
                              : 'Auto-refresh · 15s',
                          style: TextStyle(
                            color: _realtimeConnected ? _forest : _muted,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: _loading || _queryInFlight
                        ? null
                        : () => _load(),
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('Refresh'),
                  ),
                ],
              ),
            ],
          ),
          if (_lastUpdated != null) ...[
            const SizedBox(height: 6),
            Text(
              'Last checked ${_lastUpdated!.toLocal().toString().split('.').first}',
              style: const TextStyle(color: _muted, fontSize: 11),
            ),
          ],
          const SizedBox(height: 18),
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
                      Icons.receipt_long_rounded,
                    ),
                  ),
                  SizedBox(
                    width: width,
                    child: _stat(
                      'Registry actions',
                      _registry,
                      Icons.apartment_rounded,
                    ),
                  ),
                  SizedBox(
                    width: width,
                    child: _stat(
                      'Assignment actions',
                      _assignments,
                      Icons.admin_panel_settings_rounded,
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 18),
          Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: _line),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x0900492C),
                  blurRadius: 22,
                  offset: Offset(0, 8),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                Container(
                  height: 5,
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      colors: [_forest, Color(0xFF2D8A5E), _gold],
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.all(c.maxWidth < 650 ? 14 : 22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: double.infinity,
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 16,
                          runSpacing: 10,
                          children: [
                            const Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Administrative activity',
                                  style: TextStyle(
                                    fontFamily: 'Outfit',
                                    fontSize: 20,
                                    fontWeight: FontWeight.bold,
                                    color: _ink,
                                  ),
                                ),
                                SizedBox(height: 3),
                                Text(
                                  'Persistent, read-only governance records',
                                  style: TextStyle(fontSize: 12, color: _muted),
                                ),
                              ],
                            ),
                            OutlinedButton.icon(
                              onPressed:
                                  _loading || _failed || _visibleRows.isEmpty
                                  ? null
                                  : _copy,
                              icon: const Icon(Icons.content_copy_rounded),
                              label: const Text('Copy page CSV'),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),
                      TextField(
                        controller: _search,
                        maxLength: 200,
                        onChanged: (_) {
                          _searchDebounce?.cancel();
                          _searchDebounce = Timer(
                            const Duration(milliseconds: 300),
                            () => _load(supersede: true),
                          );
                        },
                        onSubmitted: (_) {
                          _searchDebounce?.cancel();
                          _load(supersede: true);
                        },
                        decoration: InputDecoration(
                          prefixIcon: const Icon(Icons.search_rounded),
                          hintText:
                              'Search administrator, action, subject or reference',
                          filled: true,
                          fillColor: const Color(0xFFFAFCFA),
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 13,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(color: _line),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(color: _line),
                          ),
                          suffixIcon: IconButton(
                            onPressed: _queryInFlight ? null : () => _load(),
                            icon: const Icon(Icons.search_rounded),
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
                              decoration: InputDecoration(
                                labelText: 'Activity type',
                                filled: true,
                                fillColor: const Color(0xFFFAFCFA),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: const BorderSide(color: _line),
                                ),
                              ),
                              items: [
                                for (final s in [
                                  'All',
                                  'Organization Registry',
                                  'Admin Assignments',
                                  if (_identityAvailable)
                                    'Identity Verification',
                                  if (_authAvailable) 'Authentication',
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
                            width: 200,
                            child: DropdownButtonFormField<String>(
                              key: ValueKey(
                                'action-filter-$_actionFilter-${_availableActions.length}',
                              ),
                              initialValue: _actionFilter,
                              isExpanded: true,
                              decoration: InputDecoration(
                                labelText: 'Action',
                                filled: true,
                                fillColor: const Color(0xFFFAFCFA),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: const BorderSide(color: _line),
                                ),
                              ),
                              items: [
                                for (final action in _availableActions)
                                  DropdownMenuItem(
                                    value: action,
                                    child: Text(
                                      action == 'All' ? 'All actions' : action,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: (v) {
                                if (v != null) {
                                  setState(() => _actionFilter = v);
                                }
                              },
                            ),
                          ),
                          SizedBox(
                            width: 220,
                            child: DropdownButtonFormField<String>(
                              key: ValueKey(
                                'admin-filter-$_adminFilter-${_availableAdmins.length}',
                              ),
                              initialValue: _adminFilter,
                              isExpanded: true,
                              decoration: InputDecoration(
                                labelText: 'Administrator',
                                filled: true,
                                fillColor: const Color(0xFFFAFCFA),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: const BorderSide(color: _line),
                                ),
                              ),
                              items: [
                                for (final admin in _availableAdmins)
                                  DropdownMenuItem(
                                    value: admin,
                                    child: Text(
                                      admin == 'All'
                                          ? 'All administrators'
                                          : admin,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: (v) {
                                if (v != null) {
                                  setState(() => _adminFilter = v);
                                }
                              },
                            ),
                          ),
                          SizedBox(
                            width: 160,
                            child: DropdownButtonFormField<int>(
                              initialValue: _days,
                              isExpanded: true,
                              decoration: InputDecoration(
                                labelText: 'Period',
                                filled: true,
                                fillColor: const Color(0xFFFAFCFA),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: const BorderSide(color: _line),
                                ),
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
                          SizedBox(
                            width: 170,
                            child: DropdownButtonFormField<bool>(
                              initialValue: _sortDescending,
                              isExpanded: true,
                              decoration: InputDecoration(
                                labelText: 'Sort by date',
                                filled: true,
                                fillColor: const Color(0xFFFAFCFA),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: const BorderSide(color: _line),
                                ),
                              ),
                              items: const [
                                DropdownMenuItem(
                                  value: true,
                                  child: Text('Newest first'),
                                ),
                                DropdownMenuItem(
                                  value: false,
                                  child: Text('Oldest first'),
                                ),
                              ],
                              onChanged: (v) {
                                if (v != null) {
                                  setState(() => _sortDescending = v);
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      if (_failed)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(13),
                          margin: const EdgeInsets.only(bottom: 12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFF1F0),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFFF1C7C4)),
                          ),
                          child: Row(
                            children: [
                              const Expanded(
                                child: Text(
                                  'Could not refresh audit records. Existing rows may be out of date.',
                                  style: TextStyle(color: Color(0xFF8A3028)),
                                ),
                              ),
                              TextButton(
                                onPressed: _queryInFlight
                                    ? null
                                    : () => _load(offset: _offset),
                                child: const Text('Retry'),
                              ),
                            ],
                          ),
                        ),
                      if (_loading)
                        const Center(
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: CircularProgressIndicator(),
                          ),
                        )
                      else if (_failed && _rows.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(24),
                          child: Center(
                            child: Text(
                              'Unable to retrieve audit records. Check Community Affairs access and try again.',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        )
                      else if (_visibleRows.isEmpty)
                        const Center(
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: Text('No matching audit records.'),
                          ),
                        )
                      else ...[
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            '${_offset + 1}–${_offset + _visibleRows.length} of $_total records',
                            style: const TextStyle(
                              color: _muted,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(height: 9),
                        if (c.maxWidth < 900) ...[
                          for (final r in _visibleRows)
                            Card(
                              margin: const EdgeInsets.only(bottom: 8),
                              elevation: 0,
                              color: const Color(0xFFFAFCFA),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                                side: const BorderSide(color: _line),
                              ),
                              child: ListTile(
                                leading: Container(
                                  width: 40,
                                  height: 40,
                                  decoration: BoxDecoration(
                                    color: _mint,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: const Icon(
                                    Icons.history_rounded,
                                    color: _forest,
                                  ),
                                ),
                                title: Text(
                                  '${_value(r, 'actor')} · ${_value(r, 'action')}',
                                  style: const TextStyle(
                                    color: _ink,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                subtitle: Padding(
                                  padding: const EdgeInsets.only(top: 5),
                                  child: Text(
                                    '${_value(r, 'subject')}\n${_date(r)}',
                                  ),
                                ),
                                trailing: const Icon(
                                  Icons.chevron_right_rounded,
                                  color: _muted,
                                ),
                                onTap: () => _details(r),
                              ),
                            ),
                        ] else
                          LayoutBuilder(
                            builder: (context, tableBox) =>
                                SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: ConstrainedBox(
                                    constraints: BoxConstraints(
                                      minWidth: tableBox.maxWidth,
                                    ),
                                    child: DataTable(
                                      headingRowColor:
                                          const WidgetStatePropertyAll(_mint),
                                      headingTextStyle: const TextStyle(
                                        color: _forest,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: .5,
                                      ),
                                      dataTextStyle: const TextStyle(
                                        color: _ink,
                                        fontSize: 12,
                                      ),
                                      horizontalMargin: 16,
                                      columnSpacing: 28,
                                      columns: const [
                                        DataColumn(
                                          label: Text('ADMINISTRATOR'),
                                        ),
                                        DataColumn(label: Text('ACTION')),
                                        DataColumn(label: Text('SUBJECT')),
                                        DataColumn(label: Text('DATE & TIME')),
                                        DataColumn(label: Text('DETAILS')),
                                      ],
                                      rows: [
                                        for (final r in _visibleRows)
                                          DataRow(
                                            cells: [
                                              DataCell(
                                                ConstrainedBox(
                                                  constraints:
                                                      const BoxConstraints(
                                                        maxWidth: 220,
                                                      ),
                                                  child: Text(
                                                    _value(r, 'actor'),
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ),
                                              ),
                                              DataCell(
                                                _actionPill(
                                                  _value(r, 'action'),
                                                ),
                                              ),
                                              DataCell(
                                                ConstrainedBox(
                                                  constraints:
                                                      const BoxConstraints(
                                                        maxWidth: 240,
                                                      ),
                                                  child: Text(
                                                    _value(r, 'subject'),
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ),
                                              ),
                                              DataCell(Text(_date(r))),
                                              DataCell(
                                                TextButton.icon(
                                                  onPressed: () => _details(r),
                                                  icon: const Icon(
                                                    Icons.visibility_outlined,
                                                    size: 17,
                                                  ),
                                                  label: const Text(
                                                    'View Details',
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                          ),
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              OutlinedButton.icon(
                                onPressed: _offset == 0 || _queryInFlight
                                    ? null
                                    : () => _load(offset: _offset - 50),
                                icon: const Icon(Icons.chevron_left_rounded),
                                label: const Text('Previous'),
                              ),
                              OutlinedButton.icon(
                                onPressed:
                                    _offset + _rows.length >= _total ||
                                        _queryInFlight
                                    ? null
                                    : () => _load(offset: _offset + 50),
                                icon: const Icon(Icons.chevron_right_rounded),
                                label: const Text('Next'),
                                iconAlignment: IconAlignment.end,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          const Row(
            children: [
              Icon(Icons.lock_outline_rounded, size: 15, color: _muted),
              SizedBox(width: 6),
              Expanded(
                child: Text(
                  'The audit trail records supported administrative actions and is read-only.',
                  style: TextStyle(fontSize: 11, color: _muted),
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _actionPill(String action) {
    final normalized = action.toLowerCase();
    final isNegative =
        normalized.contains('logout') ||
        normalized.contains('expired') ||
        normalized.contains('disapprov') ||
        normalized.contains('revoke') ||
        normalized.contains('unpublish') ||
        normalized.contains('archive');
    final isPositive =
        normalized == 'login' ||
        normalized.contains('approv') ||
        normalized.contains('publish') ||
        normalized.contains('restor') ||
        normalized.contains('appoint') ||
        normalized.contains('register');
    final color = isNegative
        ? const Color(0xFF9B342A)
        : isPositive
        ? _forest
        : const Color(0xFF795813);
    final background = isNegative
        ? const Color(0xFFFFF1F0)
        : isPositive
        ? _mint
        : const Color(0xFFFFF6DC);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        action,
        style: TextStyle(
          fontSize: 11,
          color: color,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
