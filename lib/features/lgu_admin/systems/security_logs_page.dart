import '../../../core/search/search_query.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/database_reconciler.dart';

const _bgSurface = Color(0xFFF8FAF4);
const _cardSurface = Color(0xFFFFFFFF);
const _surfaceLow = Color(0xFFF2F4EF);
const _surfaceContainer = Color(0xFFECEFE9);
const _primaryForest = Color(0xFF003418);
const _secondaryContainer = Color(0xFFCDE6CF);
const _onSecondaryContainer = Color(0xFF16512D);
const _successContainer = Color(0xFFDCFCE7);
const _onSuccessContainer = Color(0xFF14532D);
const _warningContainer = Color(0xFFFFEDD5);
const _onWarningContainer = Color(0xFF7C2D12);
const _accentContainer = Color(0xFFFEF3C7);
const _onAccentContainer = Color(0xFF78350F);
const _errorContainer = Color(0xFFFFDAD6);
const _onErrorContainer = Color(0xFF93000A);
const _ink = Color(0xFF191C19);
const _muted = Color(0xFF414941);
const _border = Color(0xFFD5DBD4);
const _danger = Color(0xFFBA1A1A);

/// Systems Administrator — Security & Audit Logs, redesigned to match the Stitch
/// `KAISA LGU — Security & Audit Logs` and `Security Audit Record Details Modal` specs
/// while reusing `kaisa_systems_security_logs` and preserving immutable read-only audit semantics.
class SecurityLogsPage extends StatefulWidget {
  const SecurityLogsPage({super.key, this.loadLogs});

  final Future<Map<String, dynamic>> Function(Map<String, dynamic>)? loadLogs;

  @override
  State<SecurityLogsPage> createState() => _SecurityLogsPageState();
}

class _SecurityLogsPageState extends State<SecurityLogsPage> {
  final _searchController = TextEditingController();
  StreamSubscription<AuthState>? _auth;
  DatabaseReconciler? _sync;
  static const _pageSize = 25;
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

  int _days = 30;
  int _page = 0;
  Timer? _searchDebounce;
  int _request = 0;
  String _source = '';
  Set<String> _generalSources = {'auth', 'staff', 'accounts'};
  String _actionFilter = '';
  String _search = '';
  bool _loading = true;
  bool _exporting = false;
  String? _error;
  Map<String, dynamic>? _data;

  @override
  void initState() {
    super.initState();
    if (widget.loadLogs == null) {
      _sync = DatabaseReconciler(
        client: Supabase.instance.client,
        tables: const {},
        refresh: () async {
          if (!_loading && !_exporting) await _load();
        },
        visible: () => mounted && ModalRoute.isCurrentOf(context) != false,
      );
      _auth = Supabase.instance.client.auth.onAuthStateChange.listen((_) {
        if (mounted) unawaited(_load());
      });
    }
    unawaited(_load());
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _request++;
    _auth?.cancel();
    _sync?.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<Map<String, dynamic>> _fetchPage({
    required int limit,
    required int offset,
  }) async {
    final params = <String, dynamic>{
      'p_days': _days,
      'p_source': _source.isEmpty ? null : _source,
      'p_search': _search.isEmpty ? null : _search,
      'p_limit': limit,
      'p_offset': offset,
    };
    final incidents =
        _source == 'incidents' && !_generalSources.contains('incidents');
    if (incidents) params.remove('p_source');
    final loader = widget.loadLogs;
    final client = loader == null ? Supabase.instance.client : null;
    final uid = client?.auth.currentUser?.id;
    final data =
        await (loader != null
                ? loader(params)
                : client!.rpc<Map<String, dynamic>>(
                    incidents
                        ? 'kaisa_systems_incident_audit'
                        : 'kaisa_systems_security_logs',
                    params: params,
                  ))
            .timeout(const Duration(seconds: 30));
    if (client != null && (uid == null || client.auth.currentUser?.id != uid)) {
      throw StateError('Account changed');
    }
    if (data['total'] is! num ||
        data['summary'] is! Map ||
        data['rows'] is! List) {
      throw const FormatException('Invalid security log response');
    }
    return data;
  }

  Future<void> _load() async {
    if (!mounted) return;
    final request = ++_request;
    setState(() {
      _loading = true;
      _error = null;
      _data = null;
    });
    try {
      final action = _actionFilter;
      final data = action.isEmpty
          ? await _fetchPage(limit: _pageSize, offset: _page * _pageSize)
          : await _loadActionPage(action, request);
      if (!mounted || request != _request || data == null) return;
      final total = (data['total'] as num).toInt();
      if (_page > 0 && _page * _pageSize >= total) {
        _page = total == 0 ? 0 : (total - 1) ~/ _pageSize;
        await _load();
        return;
      }
      setState(() {
        _data = data;
        if (_source != 'incidents') {
          _generalSources = (data['summary'] as Map).keys
              .whereType<String>()
              .toSet();
        }
        _loading = false;
      });
    } catch (error) {
      if (!mounted || request != _request) return;
      setState(() {
        _data = null;
        _loading = false;
        _error =
            _source == 'incidents' &&
                error is PostgrestException &&
                error.code == 'PGRST202'
            ? 'Incident audit history requires the incident audit database migration.'
            : 'Unable to load security logs. Check your Systems access and connection.';
      });
    }
  }

  Future<Map<String, dynamic>?> _loadActionPage(
    String action,
    int request,
  ) async {
    const batch = 50;
    final records = <Map<String, dynamic>>[];
    final actions = <String>{};
    final first = await _fetchPage(limit: batch, offset: 0);
    var data = first;
    var offset = 0;
    final total = (first['total'] as num).toInt();
    while (true) {
      if (!mounted || request != _request) return null;
      final rows = data['rows'] as List;
      for (final row in rows.whereType<Map>()) {
        final label = _actionLabel(row['action']);
        actions.add(label);
        if (label == action) records.add(Map<String, dynamic>.from(row));
      }
      offset += rows.length;
      if (rows.isEmpty || offset >= total) break;
      data = await _fetchPage(limit: batch, offset: offset);
    }
    return {
      ...first,
      'total': records.length,
      'rows': records.skip(_page * _pageSize).take(_pageSize).toList(),
      'actions': actions,
    };
  }

  void _searchNow() {
    _searchDebounce?.cancel();
    setState(() {
      _search = SearchQuery(_searchController.text).text;
      _page = 0;
    });
    unawaited(_load());
  }

  void _clearFilters() {
    _searchDebounce?.cancel();
    _searchController.clear();
    setState(() {
      _search = '';
      _source = '';
      _actionFilter = '';
      _days = 30;
      _page = 0;
    });
    unawaited(_load());
  }

  String _formatManilaDateTime(dynamic value) {
    final parsed = DateTime.tryParse(value?.toString() ?? '');
    if (parsed == null) return 'Unavailable (historical record)';
    final pht = parsed.toUtc().add(const Duration(hours: 8));
    final month = _fullMonths[pht.month - 1];
    final hour12 = pht.hour % 12 == 0 ? 12 : pht.hour % 12;
    final minute = pht.minute.toString().padLeft(2, '0');
    final period = pht.hour >= 12 ? 'PM' : 'AM';
    return '$month ${pht.day}, ${pht.year} $hour12:$minute $period';
  }

  String _actionLabel(dynamic value) {
    final text = value?.toString().trim() ?? '';
    if (text.isEmpty) return 'Unclassified';
    if (text.contains(' ') && !text.contains('_')) return text;
    return text
        .replaceAll('_', ' ')
        .replaceAll('.', ' ')
        .split(' ')
        .where((w) => w.isNotEmpty)
        .map((w) => '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
  }

  String _sourceLabel(dynamic source) => switch (source?.toString()) {
    'auth' => 'Authentication',
    'accounts' => 'Account Management',
    'staff' => 'Organization staff',
    'roles' => 'Roles & Permissions',
    'security' => 'Security Management',
    'incidents' => 'Security incidents',
    'settings' => 'Settings',
    _ =>
      source?.toString().isNotEmpty == true
          ? _actionLabel(source)
          : 'System Audit',
  };

  String _actorLabel(Map<String, dynamic> row) {
    final email = row['actor_email']?.toString().trim() ?? '';
    final name = row['actor_name']?.toString().trim() ?? '';
    final role = row['actor_role']?.toString().trim() ?? '';
    final id = row['actor_id']?.toString().trim() ?? '';

    if (email.isNotEmpty) {
      return role.isNotEmpty ? '$email ($role)' : email;
    }
    if (name.isNotEmpty) {
      return role.isNotEmpty ? '$name ($role)' : name;
    }
    if (id.isNotEmpty && widget.loadLogs == null) {
      final currentUser = Supabase.instance.client.auth.currentUser;
      final sessionEmail = currentUser?.email?.trim() ?? '';
      if (currentUser?.id == id && sessionEmail.isNotEmpty) {
        return sessionEmail;
      }
    }
    if (id.isNotEmpty) return id;
    return 'Unavailable (historical record)';
  }

  String _subjectLabel(Map<String, dynamic> row) {
    for (final key in ['subject', 'target_id', 'organization_id']) {
      final v = row[key]?.toString().trim() ?? '';
      if (v.isNotEmpty) return v;
    }
    return 'Not recorded';
  }

  String _csvCell(String value) {
    var s = value.replaceAll('\r', ' ').replaceAll('\n', ' ');
    if (RegExp(r'^\s*[=+@\-]').hasMatch(s)) s = "'$s";
    return '"${s.replaceAll('"', '""')}"';
  }

  Future<void> _exportCsv() async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final allRows = <Map<String, dynamic>>[];
      var offset = 0;
      var total = 0;
      do {
        final pageData = await _fetchPage(limit: 50, offset: offset);
        total = (pageData['total'] as num).toInt();
        final pageRows = (pageData['rows'] as List)
            .map((r) => Map<String, dynamic>.from(r as Map))
            .toList();
        allRows.addAll(pageRows);
        offset += pageRows.length;
        if (pageRows.isEmpty) break;
      } while (offset < total);

      final filtered = _applyActionFilter(allRows);
      final lines = <List<String>>[
        [
          'Audit Reference',
          'Administrator / Actor',
          'Actor ID',
          'Action',
          'Source Module',
          'Subject',
          'Date & Time (PHT)',
          'Server Timestamp (ISO)',
          'Previous Status',
          'New Status',
          'Reason',
        ],
        for (final row in filtered)
          [
            row['event_id']?.toString() ?? 'Unavailable',
            _actorLabel(row),
            row['actor_id']?.toString() ?? 'Unavailable',
            _actionLabel(row['action']),
            _sourceLabel(row['source']),
            _subjectLabel(row),
            _formatManilaDateTime(row['created_at']),
            row['created_at']?.toString() ?? 'Unavailable',
            row['previous_status']?.toString() ?? 'Not recorded',
            row['new_status']?.toString() ?? 'Not recorded',
            row['reason']?.toString() ?? 'Not recorded',
          ],
      ];

      final csvContent =
          '\uFEFF${lines.map((r) => r.map(_csvCell).join(',')).join('\r\n')}';
      await FileSaver.instance.saveFile(
        name: 'kaisa_security_audit_logs_${_days}d',
        bytes: Uint8List.fromList(utf8.encode(csvContent)),
        fileExtension: 'csv',
        mimeType: MimeType.csv,
      );

      // Best-effort audit logging of export when the migration RPC is deployed.
      if (widget.loadLogs == null) {
        try {
          await Supabase.instance.client.rpc<void>(
            'kaisa_systems_log_audit_export',
          );
        } catch (_) {
          // Migration may not be deployed yet; export still succeeded.
        }
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: _primaryForest,
            content: Text(
              'Exported ${filtered.length} matching audit record${filtered.length == 1 ? '' : 's'} to CSV.',
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: _danger,
            content: Text('Unable to export audit logs. Please try again.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  List<Map<String, dynamic>> _applyActionFilter(
    List<Map<String, dynamic>> rows,
  ) {
    if (_actionFilter.isEmpty) return rows;
    return rows
        .where((r) => _actionLabel(r['action']) == _actionFilter)
        .toList();
  }

  List<String> _availableActions(List<Map<String, dynamic>> rows) {
    final items = <String>{
      for (final r in rows) _actionLabel(r['action']),
    }.toList()..sort();
    return ['', ...items];
  }

  void _openRecordModal(Map<String, dynamic> row) {
    final eventId = row['event_id']?.toString().trim() ?? '';
    final actor = _actorLabel(row);
    final action = _actionLabel(row['action']);
    final subject = _subjectLabel(row);
    final source = _sourceLabel(row['source']);
    final dateTime = _formatManilaDateTime(row['created_at']);
    final description = row['details']?.toString().trim();
    final reason = row['reason']?.toString().trim();
    final prevStatus = row['previous_status']?.toString().trim();
    final nextStatus = row['new_status']?.toString().trim();

    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.45),
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 672),
          child: Container(
            decoration: BoxDecoration(
              color: _cardSurface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: _border),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x26000000),
                  blurRadius: 32,
                  offset: Offset(0, 12),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Header
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 18,
                  ),
                  decoration: const BoxDecoration(
                    border: Border(bottom: BorderSide(color: _border)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  eventId.isNotEmpty
                                      ? eventId
                                      : 'Reference unavailable',
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 12,
                                    color: _muted,
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _surfaceContainer,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.lock_outline_rounded,
                                        size: 13,
                                        color: _muted,
                                      ),
                                      SizedBox(width: 4),
                                      Text(
                                        'Immutable read-only',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: _muted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Security Audit Record Details',
                              style: TextStyle(
                                fontFamily: 'Outfit',
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                color: _ink,
                              ),
                            ),
                          ],
                        ),
                      ),
                      InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => Navigator.pop(dialogContext),
                        child: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: _cardSurface,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: _border),
                          ),
                          child: const Icon(
                            Icons.close_rounded,
                            size: 18,
                            color: _muted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                // Body
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // 2x3 Audit Metadata Grid
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: _surfaceLow,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: _border),
                          ),
                          child: LayoutBuilder(
                            builder: (context, bounds) {
                              final cols = bounds.maxWidth >= 460 ? 2 : 1;
                              const gap = 20.0;
                              final itemW =
                                  (bounds.maxWidth - gap * (cols - 1)) / cols;
                              final items = [
                                (
                                  'Audit reference',
                                  eventId.isNotEmpty
                                      ? eventId
                                      : 'Unavailable (historical record)',
                                  true,
                                ),
                                ('Date and time (PHT)', dateTime, false),
                                ('Administrator / Actor', actor, false),
                                ('Action performed', action, false),
                                ('Affected account / Subject', subject, true),
                                ('Source module', source, false),
                              ];
                              return Wrap(
                                spacing: gap,
                                runSpacing: 14,
                                children: [
                                  for (final (label, val, mono) in items)
                                    SizedBox(
                                      width: itemW,
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            label,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: _muted,
                                            ),
                                          ),
                                          const SizedBox(height: 3),
                                          SelectableText(
                                            val,
                                            style: TextStyle(
                                              fontFamily: mono
                                                  ? 'monospace'
                                                  : null,
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600,
                                              color: _ink,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                              );
                            },
                          ),
                        ),
                        const SizedBox(height: 18),

                        // Action Description & Reason/Remarks
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: _border),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'ACTION DESCRIPTION',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0.4,
                                  color: _muted,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                (description != null && description.isNotEmpty)
                                    ? description
                                    : '$action recorded in $source.',
                                style: const TextStyle(
                                  fontSize: 14,
                                  color: _ink,
                                  height: 1.45,
                                ),
                              ),
                              const Padding(
                                padding: EdgeInsets.symmetric(vertical: 14),
                                child: Divider(height: 1, color: _border),
                              ),
                              const Text(
                                'REASON OR REMARKS',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0.4,
                                  color: _muted,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                (reason != null && reason.isNotEmpty)
                                    ? reason
                                    : 'Not recorded for this event.',
                                style: TextStyle(
                                  fontSize: 14,
                                  color: (reason != null && reason.isNotEmpty)
                                      ? _ink
                                      : _muted,
                                  height: 1.45,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 18),

                        // Previous vs Updated Values
                        LayoutBuilder(
                          builder: (context, bounds) {
                            final twoCols = bounds.maxWidth >= 460;
                            final prevCard = _stateBox(
                              'PREVIOUS VALUES',
                              (prevStatus != null && prevStatus.isNotEmpty)
                                  ? 'status: "$prevStatus"'
                                  : 'Not recorded',
                            );
                            final nextCard = _stateBox(
                              'UPDATED VALUES',
                              (nextStatus != null && nextStatus.isNotEmpty)
                                  ? 'status: "$nextStatus"'
                                  : 'Not recorded',
                            );
                            if (twoCols) {
                              return Row(
                                children: [
                                  Expanded(child: prevCard),
                                  const SizedBox(width: 12),
                                  Expanded(child: nextCard),
                                ],
                              );
                            }
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                prevCard,
                                const SizedBox(height: 10),
                                nextCard,
                              ],
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),

                // Footer
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 16,
                  ),
                  decoration: const BoxDecoration(
                    color: _surfaceLow,
                    border: Border(top: BorderSide(color: _border)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      OutlinedButton(
                        onPressed: () => Navigator.pop(dialogContext),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: _cardSurface,
                          foregroundColor: _ink,
                          side: const BorderSide(color: _border),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 11,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        child: const Text(
                          'Close',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _stateBox(String title, String body) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: _surfaceLow,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: _border),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.4,
            color: _muted,
          ),
        ),
        const SizedBox(height: 6),
        SelectableText(
          body,
          style: const TextStyle(
            fontFamily: 'monospace',
            fontSize: 12,
            color: _ink,
          ),
        ),
      ],
    ),
  );

  Widget _actionBadge(String label) {
    final lower = label.toLowerCase();
    late final Color bg;
    late final Color fg;
    if (lower.contains('suspend') || lower.contains('archiv')) {
      bg = _warningContainer;
      fg = _onWarningContainer;
    } else if (lower.contains('incident creation') ||
        lower.contains('failed') ||
        lower.contains('revok')) {
      bg = _errorContainer;
      fg = _onErrorContainer;
    } else if (lower.contains('incident')) {
      bg = _accentContainer;
      fg = _onAccentContainer;
    } else if (lower.contains('role') ||
        lower.contains('permission') ||
        lower.contains('staff') ||
        lower.contains('invitation')) {
      bg = _secondaryContainer;
      fg = _onSecondaryContainer;
    } else if (lower.contains('login') ||
        lower.contains('reactivat') ||
        lower.contains('approv')) {
      bg = _successContainer;
      fg = _onSuccessContainer;
    } else {
      bg = _surfaceContainer;
      fg = _muted;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: fg),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final summary = _data?['summary'] as Map?;
    final rows = (_data?['rows'] as List? ?? [])
        .map((r) => Map<String, dynamic>.from(r as Map))
        .toList();

    final total = (_data?['total'] as num?)?.toInt() ?? 0;
    final summaryTotal = (summary?['total'] as num?)?.toInt() ?? total;
    final availableActions = {
      ..._availableActions(rows),
      ...(_data?['actions'] as Set<String>? ?? const <String>{}),
      _actionFilter,
    }.toList()..sort();
    final totalPages = total == 0 ? 1 : ((total - 1) ~/ _pageSize) + 1;

    return ColoredBox(
      color: _bgSurface,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final padding = constraints.maxWidth < 680 ? 16.0 : 24.0;
          return SingleChildScrollView(
            padding: EdgeInsets.all(padding),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1280),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Page Header
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.end,
                      spacing: 16,
                      runSpacing: 12,
                      children: [
                        const Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'KAISA / GOVERNANCE / AUDIT TRAIL',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.4,
                                color: _muted,
                              ),
                            ),
                            SizedBox(height: 4),
                            Text(
                              'Security & Audit Logs',
                              style: TextStyle(
                                fontFamily: 'Outfit',
                                fontSize: 24,
                                fontWeight: FontWeight.w700,
                                color: _ink,
                              ),
                            ),
                            SizedBox(height: 4),
                            Text(
                              'Review recorded system security and administrative activities.',
                              style: TextStyle(fontSize: 14, color: _muted),
                            ),
                          ],
                        ),
                        Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          children: [
                            OutlinedButton.icon(
                              onPressed: _loading ? null : _load,
                              style: OutlinedButton.styleFrom(
                                backgroundColor: _cardSurface,
                                foregroundColor: _ink,
                                side: const BorderSide(color: _border),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 11,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              icon: const Icon(Icons.refresh_rounded, size: 17),
                              label: const Text(
                                'Refresh',
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                            FilledButton.icon(
                              onPressed: _loading || _exporting || total == 0
                                  ? null
                                  : _exportCsv,
                              style: FilledButton.styleFrom(
                                backgroundColor: _primaryForest,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 11,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              icon: const Icon(
                                Icons.download_rounded,
                                size: 17,
                              ),
                              label: Text(
                                _exporting ? 'Exporting...' : 'Export CSV',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),

                    if (summary != null && summary['auth'] == 0) ...[
                      Container(
                        padding: const EdgeInsets.all(14),
                        margin: const EdgeInsets.only(bottom: 16),
                        decoration: BoxDecoration(
                          color: _accentContainer,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: _onAccentContainer.withValues(alpha: 0.25),
                          ),
                        ),
                        child: const Row(
                          children: [
                            Icon(
                              Icons.info_outline_rounded,
                              color: _onAccentContainer,
                              size: 20,
                            ),
                            SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'No authentication rows are stored for this period. Check Auth audit database logging in Supabase. This does not establish that no authentication activity occurred.',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: _onAccentContainer,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    // Audit Records Card
                    Container(
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(
                        color: _cardSurface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: _border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 12,
                            runSpacing: 8,
                            children: [
                              const Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Audit records',
                                    style: TextStyle(
                                      fontFamily: 'Outfit',
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                      color: _ink,
                                    ),
                                  ),
                                  SizedBox(height: 2),
                                  Text(
                                    'Timestamps displayed in Philippine Standard Time (PHT)',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: _muted,
                                    ),
                                  ),
                                ],
                              ),
                              Text(
                                _loading
                                    ? 'Loading...'
                                    : '${rows.length} matching records ($summaryTotal total)',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: _muted,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 18),

                          // Filter Toolbar
                          Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              SizedBox(
                                width: constraints.maxWidth < 520
                                    ? constraints.maxWidth - 80
                                    : 280,
                                child: TextField(
                                  controller: _searchController,
                                  maxLength: 100,
                                  onChanged: (_) {
                                    _searchDebounce?.cancel();
                                    _request++;
                                    _searchDebounce = Timer(
                                      const Duration(milliseconds: 300),
                                      _searchNow,
                                    );
                                  },
                                  onSubmitted: (_) => _searchNow(),
                                  decoration: InputDecoration(
                                    hintText:
                                        'Search administrator, action, subject, or reference',
                                    counterText: '',
                                    isDense: true,
                                    filled: true,
                                    fillColor: _cardSurface,
                                    prefixIcon: const Icon(
                                      Icons.search_rounded,
                                      size: 18,
                                    ),
                                    suffixIcon: IconButton(
                                      tooltip: 'Search logs',
                                      onPressed: _searchNow,
                                      icon: const Icon(
                                        Icons.search_rounded,
                                        size: 18,
                                      ),
                                    ),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(8),
                                      borderSide: const BorderSide(
                                        color: _border,
                                      ),
                                    ),
                                    enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(8),
                                      borderSide: const BorderSide(
                                        color: _border,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              SizedBox(
                                width: 195,
                                child: DropdownButtonFormField<String>(
                                  key: ValueKey('src-$_source'),
                                  initialValue: _source,
                                  isExpanded: true,
                                  decoration: InputDecoration(
                                    labelText: 'Source',
                                    isDense: true,
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(8),
                                      borderSide: const BorderSide(
                                        color: _border,
                                      ),
                                    ),
                                  ),
                                  items: [
                                    const DropdownMenuItem(
                                      value: '',
                                      child: Text('All sources'),
                                    ),
                                    const DropdownMenuItem(
                                      value: 'incidents',
                                      child: Text('Security incidents'),
                                    ),
                                    const DropdownMenuItem(
                                      value: 'auth',
                                      child: Text('Authentication'),
                                    ),
                                    const DropdownMenuItem(
                                      value: 'accounts',
                                      child: Text('Account Management'),
                                    ),
                                    const DropdownMenuItem(
                                      value: 'staff',
                                      child: Text('Organization staff'),
                                    ),
                                    if (_generalSources.contains('roles'))
                                      const DropdownMenuItem(
                                        value: 'roles',
                                        child: Text('Roles & Permissions'),
                                      ),
                                    if (_generalSources.contains('security'))
                                      const DropdownMenuItem(
                                        value: 'security',
                                        child: Text('Security Management'),
                                      ),
                                    if (_generalSources.contains('settings'))
                                      const DropdownMenuItem(
                                        value: 'settings',
                                        child: Text('Settings'),
                                      ),
                                  ],
                                  onChanged: (v) {
                                    if (v == null) return;
                                    setState(() {
                                      _source = v;
                                      _page = 0;
                                    });
                                    unawaited(_load());
                                  },
                                ),
                              ),
                              SizedBox(
                                width: 205,
                                child: DropdownButtonFormField<String>(
                                  key: ValueKey(
                                    'act-$_actionFilter-${availableActions.length}',
                                  ),
                                  initialValue: _actionFilter,
                                  isExpanded: true,
                                  decoration: InputDecoration(
                                    labelText: 'Action',
                                    isDense: true,
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(8),
                                      borderSide: const BorderSide(
                                        color: _border,
                                      ),
                                    ),
                                  ),
                                  items: [
                                    for (final action in availableActions)
                                      DropdownMenuItem(
                                        value: action,
                                        child: Text(
                                          action.isEmpty
                                              ? 'All actions'
                                              : action,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                  ],
                                  onChanged: (v) {
                                    if (v != null) {
                                      _actionFilter = v;
                                      _page = 0;
                                      unawaited(_load());
                                    }
                                  },
                                ),
                              ),
                              SizedBox(
                                width: 155,
                                child: DropdownButtonFormField<int>(
                                  key: ValueKey('days-$_days'),
                                  initialValue: _days,
                                  isExpanded: true,
                                  decoration: InputDecoration(
                                    labelText: 'Date range',
                                    isDense: true,
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(8),
                                      borderSide: const BorderSide(
                                        color: _border,
                                      ),
                                    ),
                                  ),
                                  items: [
                                    for (final days in [7, 30, 90])
                                      DropdownMenuItem(
                                        value: days,
                                        child: Text('Last $days days'),
                                      ),
                                  ],
                                  onChanged: (v) {
                                    if (v == null) return;
                                    setState(() {
                                      _days = v;
                                      _page = 0;
                                    });
                                    unawaited(_load());
                                  },
                                ),
                              ),
                              OutlinedButton(
                                onPressed: _clearFilters,
                                style: OutlinedButton.styleFrom(
                                  backgroundColor: _cardSurface,
                                  foregroundColor: _ink,
                                  side: const BorderSide(color: _border),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 13,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                ),
                                child: const Text(
                                  'Clear Filters',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 18),

                          if (_loading)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 32),
                              child: Center(
                                child: CircularProgressIndicator(
                                  color: _primaryForest,
                                ),
                              ),
                            )
                          else if (_error != null)
                            Container(
                              padding: const EdgeInsets.all(20),
                              decoration: BoxDecoration(
                                color: _errorContainer.withValues(alpha: 0.45),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: _danger.withValues(alpha: 0.35),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _error!,
                                    style: const TextStyle(
                                      color: _onErrorContainer,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  OutlinedButton(
                                    onPressed: _load,
                                    child: const Text('Retry'),
                                  ),
                                ],
                              ),
                            )
                          else if (rows.isEmpty)
                            Container(
                              padding: const EdgeInsets.all(32),
                              decoration: BoxDecoration(
                                color: _surfaceLow,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: _border),
                              ),
                              child: const Center(
                                child: Text(
                                  'No recorded events match these filters.',
                                  style: TextStyle(fontSize: 13, color: _muted),
                                ),
                              ),
                            )
                          else ...[
                            if (constraints.maxWidth < 860)
                              for (final row in rows)
                                Container(
                                  margin: const EdgeInsets.only(bottom: 10),
                                  padding: const EdgeInsets.all(14),
                                  decoration: BoxDecoration(
                                    color: _surfaceLow,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: _border),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              _actorLabel(row),
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w600,
                                                color: _ink,
                                              ),
                                            ),
                                          ),
                                          _actionBadge(
                                            _actionLabel(row['action']),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        _subjectLabel(row),
                                        style: const TextStyle(
                                          fontFamily: 'monospace',
                                          fontSize: 12,
                                          color: _ink,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          Text(
                                            _formatManilaDateTime(
                                              row['created_at'],
                                            ),
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: _muted,
                                            ),
                                          ),
                                          TextButton(
                                            onPressed: () =>
                                                _openRecordModal(row),
                                            child: const Text('View Record'),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                )
                            else
                              Container(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: _border),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: LayoutBuilder(
                                  builder: (context, tableBox) => SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    child: SizedBox(
                                      width: tableBox.maxWidth < 780
                                          ? 780
                                          : tableBox.maxWidth,
                                      child: Table(
                                        defaultVerticalAlignment:
                                            TableCellVerticalAlignment.middle,
                                        columnWidths: const {
                                          0: FlexColumnWidth(2.0),
                                          1: FlexColumnWidth(2.1),
                                          2: FlexColumnWidth(2.0),
                                          3: FlexColumnWidth(2.0),
                                          4: IntrinsicColumnWidth(),
                                        },
                                        border: const TableBorder(
                                          horizontalInside: BorderSide(
                                            color: _border,
                                          ),
                                        ),
                                        children: [
                                          const TableRow(
                                            decoration: BoxDecoration(
                                              color: _surfaceLow,
                                            ),
                                            children: [
                                              _TableHeader(
                                                'Administrator / Actor',
                                              ),
                                              _TableHeader('Action'),
                                              _TableHeader('Subject'),
                                              _TableHeader('Date & Time'),
                                              _TableHeader(
                                                'Details',
                                                align: TextAlign.right,
                                              ),
                                            ],
                                          ),
                                          for (final row in rows)
                                            TableRow(
                                              children: [
                                                Padding(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 16,
                                                        vertical: 14,
                                                      ),
                                                  child: Text(
                                                    _actorLabel(row),
                                                    style: const TextStyle(
                                                      fontSize: 13,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: _ink,
                                                    ),
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ),
                                                Padding(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 16,
                                                        vertical: 12,
                                                      ),
                                                  child: Align(
                                                    alignment:
                                                        Alignment.centerLeft,
                                                    child: _actionBadge(
                                                      _actionLabel(
                                                        row['action'],
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                                Padding(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 16,
                                                        vertical: 14,
                                                      ),
                                                  child: Text(
                                                    _subjectLabel(row),
                                                    style: const TextStyle(
                                                      fontFamily: 'monospace',
                                                      fontSize: 12,
                                                      color: _ink,
                                                    ),
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ),
                                                Padding(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 16,
                                                        vertical: 14,
                                                      ),
                                                  child: Text(
                                                    _formatManilaDateTime(
                                                      row['created_at'],
                                                    ),
                                                    style: const TextStyle(
                                                      fontSize: 12,
                                                      color: _muted,
                                                    ),
                                                  ),
                                                ),
                                                Padding(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 16,
                                                        vertical: 10,
                                                      ),
                                                  child: Align(
                                                    alignment:
                                                        Alignment.centerRight,
                                                    child: TextButton(
                                                      onPressed: () =>
                                                          _openRecordModal(row),
                                                      style:
                                                          TextButton.styleFrom(
                                                            foregroundColor:
                                                                _primaryForest,
                                                          ),
                                                      child: const Text(
                                                        'View Record',
                                                        style: TextStyle(
                                                          fontWeight:
                                                              FontWeight.w600,
                                                          fontSize: 13,
                                                        ),
                                                      ),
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
                              ),
                            const SizedBox(height: 16),

                            // Pagination
                            Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 12,
                              runSpacing: 8,
                              children: [
                                Text(
                                  total == 0
                                      ? '0 events'
                                      : 'Showing ${_page * _pageSize + 1}–${_page * _pageSize + rows.length} of $total audit records',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: _muted,
                                  ),
                                ),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: [
                                    _pageBtn(
                                      label: 'Previous',
                                      onTap: _page == 0
                                          ? null
                                          : () {
                                              setState(() => _page--);
                                              unawaited(_load());
                                            },
                                    ),
                                    for (
                                      var p = 0;
                                      p < totalPages && p < 3;
                                      p++
                                    )
                                      _pageBtn(
                                        label: '${p + 1}',
                                        active: p == _page,
                                        onTap: p == _page
                                            ? null
                                            : () {
                                                setState(() => _page = p);
                                                unawaited(_load());
                                              },
                                      ),
                                    _pageBtn(
                                      label: 'Next',
                                      onTap: (_page + 1) * _pageSize >= total
                                          ? null
                                          : () {
                                              setState(() => _page++);
                                              unawaited(_load());
                                            },
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      'Read-only records from Auth audit storage and organization staff audit logs. Raw payloads, IP addresses and credentials are not displayed. Not a complete incident detection or platform audit system.',
                      style: TextStyle(fontSize: 12, color: _muted),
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

  Widget _pageBtn({
    required String label,
    VoidCallback? onTap,
    bool active = false,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: active
              ? _primaryForest
              : onTap == null
              ? _surfaceLow
              : _cardSurface,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: active ? _primaryForest : _border),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: active
                ? Colors.white
                : onTap == null
                ? _muted
                : _ink,
          ),
        ),
      ),
    );
  }
}

class _TableHeader extends StatelessWidget {
  const _TableHeader(this.text, {this.align = TextAlign.left});

  final String text;
  final TextAlign align;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Text(
        text,
        textAlign: align,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.3,
          color: _muted,
        ),
      ),
    );
  }
}
