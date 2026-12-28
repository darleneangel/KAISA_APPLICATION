import 'dart:convert';
import 'dart:typed_data';

import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'operations_announcement_service.dart';
import 'operations_moderation_service.dart';
import 'operations_participation_model.dart';
import 'operations_report_data.dart' show reportCsvCell, reportLabel;

class OperationsAuditRecord {
  OperationsAuditRecord.fromJson(Map<String, dynamic> row)
    : id = row['id'] as String,
      createdAt = DateTime.parse(row['created_at'] as String),
      role = _text(row['actor_role']),
      administrator = _text(row['administrator_name']),
      email = _text(row['administrator_email']),
      module = row['module'] as String,
      action = reportLabel(row['action'] as String),
      subject = _text(row['subject']),
      reference = _text(row['reference']),
      description = _text(row['description']),
      previous = _snapshot(row['previous_values']),
      updated = _snapshot(row['updated_values']);

  final String id, module, action;
  final String? role, administrator, email, subject, reference, description;
  final DateTime createdAt;
  final Map<String, String> previous, updated;

  String get formattedTime => ParticipationReport.manilaDateTime(createdAt);

  bool matches({
    required String query,
    String? module,
    String? action,
    DateTimeRange? range,
  }) {
    if ((module != null && module != this.module) ||
        (action != null && action != this.action)) {
      return false;
    }
    if (range != null) {
      final day = ParticipationReport.manila(createdAt);
      if (day.compareTo(ParticipationReport.date(range.start)) < 0 ||
          day.compareTo(ParticipationReport.date(range.end)) > 0) {
        return false;
      }
    }
    final search = [
      administrator,
      email,
      this.module,
      this.action,
      subject,
      reference,
      id,
    ].whereType<String>().join(' ').toLowerCase();
    return query
        .trim()
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .every(search.contains);
  }

  static String? _text(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;

  static Map<String, String> _snapshot(Object? source) {
    if (source is! Map) return const {};
    // Never render the underlying auth or content payload as a raw JSON dump.
    const allowed = [
      'title',
      'category',
      'priority',
      'status',
      'version',
      'deadline',
      'corrective_action',
    ];
    return {
      for (final key in allowed)
        if (source[key] case final String value)
          if (value.trim().isNotEmpty) reportLabel(key): value,
      if (source['version'] is num) 'Version': '${source['version']}',
      if (source['deadline'] case final String deadline)
        'Deadline': deadline,
      if (source['corrective_action'] case final String action)
        'Corrective Action': action,
      for (final (key, label) in const [
        ('general', 'Administrative Updates'),
        ('events', 'Event Activity'),
        ('assignments', 'Organization Assignment Changes'),
      ])
        if (source[key] case final bool value)
          label: value ? 'Enabled' : 'Disabled',
    };
  }
}

class OperationsAuditFeed {
  const OperationsAuditFeed(this.records, {required this.extended});
  final List<OperationsAuditRecord> records;
  final bool extended;
}

class OperationsAuditService {
  const OperationsAuditService();

  static void requireOperations(SupabaseClient client, {String? expectedUser}) {
    final user = client.auth.currentUser;
    if (user == null ||
        (expectedUser != null && expectedUser != user.id) ||
        user.appMetadata['kaisa_lgu_role'] != 'lgu_operations_admin' ||
        user.appMetadata['is_super_admin'] != true) {
      throw StateError('Operations administrator access required.');
    }
  }

  Future<OperationsAuditFeed> load() async {
    final client = Supabase.instance.client;
    requireOperations(client);
    final user = client.auth.currentUser!;
    final userId = user.id;
    List<OperationsAuditRecord> records;
    var extended = true;
    try {
      final response = await client
          .rpc<List<dynamic>>('kaisa_operations_audit_feed')
          .timeout(const Duration(seconds: 30));
      records = response
          .map(
            (row) => OperationsAuditRecord.fromJson(
              Map<String, dynamic>.from(row as Map),
            ),
          )
          .toList();
    } on PostgrestException catch (error) {
      if (error.code != 'PGRST202') rethrow;
      extended = false;
      final (announcements, reviews) = await (
        OperationsAnnouncementService.instance.history(),
        OperationsModerationService.instance.fetchHistory(),
      ).wait;
      records = [
        for (final row in announcements)
          OperationsAuditRecord.fromJson({
            ...row,
            'module': 'Official Announcements',
            if (row['performed_by'] == userId)
              'administrator_email': user.email,
            'subject':
                (row['new_data'] is Map ? row['new_data']['title'] : null) ??
                row['announcement_title'],
            'reference': row['announcement_id'],
            'description': row['reason'],
            'previous_values': row['previous_data'],
            'updated_values': row['new_data'],
          }),
        for (final review in reviews)
          OperationsAuditRecord.fromJson({
            ...review.data,
            'module': 'Event Management',
            if (review.data['performed_by'] == userId)
              'administrator_email': user.email,
            'action': switch (review.data['new_status']) {
              'investigating' => 'Review started',
              'resolved' => 'Report resolved',
              'dismissed' => 'Report dismissed',
              _ => 'Review status changed',
            },
            'subject': review.data['event_title'],
            'reference': review.reportId,
            'description': review.data['reason'],
            'previous_values': {'status': review.previous},
            'updated_values': {'status': review.next},
          }),
      ];
    }
    requireOperations(client, expectedUser: userId);
    records.sort((a, b) {
      final time = b.createdAt.compareTo(a.createdAt);
      return time == 0 ? b.id.compareTo(a.id) : time;
    });
    return OperationsAuditFeed(List.unmodifiable(records), extended: extended);
  }

  Future<void> export(List<OperationsAuditRecord> records) async {
    requireOperations(Supabase.instance.client);
    await saveOperationsAuditCsv(records);
  }
}

String operationsAuditCsv(List<OperationsAuditRecord> records) {
  final lines = [
    [
      'Audit reference',
      'Administrator',
      'Email',
      'Module',
      'Action',
      'Subject',
      'Date and Time (Philippine Standard Time)',
      'Subject reference',
    ],
    for (final r in records)
      [
        r.id,
        r.administrator ?? '',
        r.email ?? '',
        r.module,
        r.action,
        r.subject ?? '',
        r.formattedTime,
        r.reference ?? '',
      ],
  ];
  return '\uFEFF${lines.map((row) => row.map(reportCsvCell).join(',')).join('\r\n')}';
}

Future<void> saveOperationsAuditCsv(List<OperationsAuditRecord> records) async {
  final destination = await FileSaver.instance.saveFile(
    name: 'KAISA_Operations_Audit_${DateTime.now().millisecondsSinceEpoch}',
    bytes: Uint8List.fromList(utf8.encode(operationsAuditCsv(records))),
    fileExtension: 'csv',
    mimeType: MimeType.csv,
  );
  if (destination.trim().isEmpty ||
      destination.startsWith('Something went wrong')) {
    throw StateError('File save was not confirmed.');
  }
}
