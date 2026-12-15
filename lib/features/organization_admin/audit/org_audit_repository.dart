import 'dart:convert';
import 'dart:typed_data';

import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String auditDay(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

DateTime? auditPhilippineTime(String value) =>
    DateTime.tryParse(value)?.toUtc().add(const Duration(hours: 8));

class OrgAuditRecord {
  const OrgAuditRecord({
    required this.date,
    required this.actor,
    required this.action,
    required this.module,
    required this.subject,
    this.actorUserId,
    this.role,
    this.permissions,
    this.permissionsRecorded = false,
    this.browser,
    this.device,
  });

  factory OrgAuditRecord.fromJson(Map<String, dynamic> json) => OrgAuditRecord(
    date: json['created_at']?.toString() ?? '',
    actor: json['actor_name']?.toString() ?? 'Name unavailable',
    actorUserId: json['actor_user_id']?.toString(),
    role: json['actor_role'] as String?,
    permissionsRecorded: json['actor_permissions_recorded'] == true,
    permissions: json['actor_permissions_recorded'] == true
        ? (json['actor_permissions'] as List? ?? [])
              .whereType<String>()
              .toList()
        : null,
    action: json['action']?.toString() ?? 'Unknown action',
    module: json['module']?.toString() ?? 'Organization activity',
    subject: json['subject']?.toString() ?? 'Not recorded',
    browser: json['browser'] as String?,
    device: json['device'] as String?,
  );

  final String date, actor, action, module, subject;
  final List<String>? permissions;
  final bool permissionsRecorded;
  final String? actorUserId, role, browser, device;

  String get permissionsLabel {
    if (!permissionsRecorded) return 'Not recorded';
    if (permissions == null || permissions!.isEmpty) return 'No permissions';
    return permissions!
        .map(
          (permission) =>
              permission == '*' ? 'All organization permissions' : permission,
        )
        .join('; ');
  }
}

typedef OrgAuditFilters = ({
  String query,
  String? actor,
  String? action,
  String? browser,
  DateTimeRange? range,
});

class OrgAuditBatch {
  const OrgAuditBatch({
    required this.records,
    required this.total,
    this.actors = const [],
    this.actions = const [],
    this.browsers = const [],
    this.throughId,
    this.realtime = true,
  });

  final List<OrgAuditRecord> records;
  final int total;
  final List<String> actors, actions, browsers;
  final int? throughId;
  final bool realtime;
}

enum OrgAuditConnection { connecting, live, refreshing }

class OrgAuditRepository {
  const OrgAuditRepository();

  SupabaseClient get _db => Supabase.instance.client;

  Future<OrgAuditBatch> read(
    String id,
    OrgAuditFilters filters, {
    required int offset,
    required int limit,
    int? throughId,
    bool facets = true,
  }) async {
    try {
      final result = await _db.rpc<Map<String, dynamic>>(
        'kaisa_org_audit_feed',
        params: {
          'p_organization_id': id,
          'p_query': filters.query,
          'p_actor': filters.actor,
          'p_action': filters.action,
          'p_browser': filters.browser,
          'p_from': filters.range == null
              ? null
              : auditDay(filters.range!.start),
          'p_to': filters.range == null ? null : auditDay(filters.range!.end),
          'p_offset': offset,
          'p_limit': limit,
          'p_through_id': throughId,
          'p_facets': facets,
        },
      );
      return OrgAuditBatch(
        records: [
          for (final row in result['rows'] as List)
            OrgAuditRecord.fromJson(Map<String, dynamic>.from(row as Map)),
        ],
        total: (result['total'] as num).toInt(),
        throughId: (result['through_id'] as num?)?.toInt(),
        actors: List<String>.from(result['actors'] as List? ?? []),
        actions: List<String>.from(result['actions'] as List? ?? []),
        browsers: List<String>.from(result['browsers'] as List? ?? []),
      );
    } on PostgrestException catch (error) {
      if (error.code != 'PGRST202') rethrow;
      return _existingStaffHistory(id, filters, offset: offset, limit: limit);
    }
  }

  // The existing staff service supplies recorded rows while the new feed is
  // being deployed. Only its audit projection is used here.
  Future<OrgAuditBatch> _existingStaffHistory(
    String id,
    OrgAuditFilters filters, {
    required int offset,
    required int limit,
  }) async {
    final response = await _db.rpc<Map<String, dynamic>>(
      'kaisa_org_admin_staff_workspace',
      params: {'p_organization_id': id},
    );
    final records = [
      for (final row in response['audit'] as List)
        OrgAuditRecord(
          date: row['created_at']?.toString() ?? '',
          actor: row['actor_name']?.toString() ?? 'Name unavailable',
          action: _actionName(row['action']?.toString() ?? 'Recorded'),
          module: 'Staff & Permissions',
          subject: row['target_name']?.toString() ?? 'Staff access',
        ),
    ];
    final words = filters.query.toLowerCase().split(RegExp(r'\s+'));
    final matching = records.where((row) {
      final date = auditPhilippineTime(row.date);
      final range = filters.range;
      if (range != null &&
          (date == null ||
              auditDay(date).compareTo(auditDay(range.start)) < 0 ||
              auditDay(date).compareTo(auditDay(range.end)) > 0)) {
        return false;
      }
      final text = '${row.actor} ${row.action} ${row.module} ${row.subject}'
          .toLowerCase();
      return (filters.actor == null || filters.actor == row.actor) &&
          (filters.action == null || filters.action == row.action) &&
          (filters.browser == null || filters.browser == 'Not recorded') &&
          words.every(text.contains);
    }).toList();
    return OrgAuditBatch(
      records: matching.skip(offset).take(limit).toList(),
      total: matching.length,
      actors: records.map((row) => row.actor).toSet().toList()..sort(),
      actions: records.map((row) => row.action).toSet().toList()..sort(),
      browsers: records.isEmpty ? [] : ['Not recorded'],
      realtime: false,
    );
  }

  String _actionName(String raw) => raw
      .replaceAll('_', ' ')
      .split(' ')
      .where((word) => word.isNotEmpty)
      .map((word) => word[0].toUpperCase() + word.substring(1).toLowerCase())
      .join(' ');

  VoidCallback watch(
    String id, {
    required VoidCallback onRecord,
    required ValueChanged<OrgAuditConnection> onConnection,
  }) {
    final channel = _db.channel('org-admin-audit:$id');
    channel
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'kaisa_org_audit_events',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'organization_id',
            value: id,
          ),
          callback: (_) => onRecord(),
        )
        .subscribe((status, error) {
          onConnection(
            status == RealtimeSubscribeStatus.subscribed
                ? OrgAuditConnection.live
                : OrgAuditConnection.refreshing,
          );
        });
    return () {
      _db.removeChannel(channel);
    };
  }

  Future<void> saveCsv(List<OrgAuditRecord> records) async {
    final rows = [
      [
        'User',
        'Actor user ID',
        'Role',
        'Permissions',
        'Action',
        'Date & time (PHT)',
        'Module',
        'Subject',
        'Browser',
        'Device',
      ],
      for (final row in records)
        [
          row.actor,
          row.actorUserId ?? 'Not recorded',
          row.role ?? 'Not recorded',
          row.permissionsLabel,
          row.action,
          _csvTime(row.date),
          row.module,
          row.subject,
          row.browser ?? 'Not recorded',
          row.device ?? 'Not recorded',
        ],
    ];
    final csv =
        '\uFEFF${rows.map((row) => row.map(_csvCell).join(',')).join('\r\n')}\r\n';
    await FileSaver.instance.saveFile(
      name:
          'kaisa_organization_audit_${auditDay(auditPhilippineTime(DateTime.now().toUtc().toIso8601String())!)}',
      bytes: Uint8List.fromList(utf8.encode(csv)),
      fileExtension: 'csv',
      mimeType: MimeType.csv,
    );
  }

  Future<void> recordExport(String id) async {
    await _db.rpc(
      'kaisa_org_record_audit_export',
      params: {'p_organization_id': id},
    );
  }

  String _csvCell(String value) {
    final normalized = value.replaceAll(RegExp(r'[\r\n]'), ' ');
    final guarded = RegExp(r'^\s*[=+@\-]').hasMatch(normalized)
        ? "'$normalized"
        : normalized;
    return '"${guarded.replaceAll('"', '""')}"';
  }

  String _csvTime(String value) {
    final date = auditPhilippineTime(value);
    return date == null
        ? 'Not recorded'
        : date.toIso8601String().replaceFirst(RegExp(r'Z$'), '+08:00');
  }
}
