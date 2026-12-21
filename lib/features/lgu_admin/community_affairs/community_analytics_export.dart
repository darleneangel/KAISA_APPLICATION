import '../../../core/services/kaisa_pdf_report.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_saver/file_saver.dart';

import '../../../shared/repositories/verification_case_repository.dart';

/// CSV/PDF reports based on KAISA's shared in-memory verification prototype.
/// These exports contain FICTIONAL test cases, not verified identities or AI results.
/// Never export raw IDs, selfies, signed URLs, or sensitive evidence in production.
class VerificationAnalyticsExport {
  static final VerificationCaseRepository _repository =
      VerificationCaseRepository.instance;

  static String _date(DateTime? value) => value == null
      ? 'Not recorded'
      : '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

  static String _dateTime(DateTime value) => value.toIso8601String();

  /// Protect CSVs opened by spreadsheet software from formula injection.
  static String _csvCell(String value) {
    final sanitized = value.replaceAll('\r', ' ').replaceAll('\n', ' ');
    final guarded = RegExp(r'^\s*[=+@\-]').hasMatch(sanitized)
        ? "'$sanitized"
        : sanitized;
    return '"${guarded.replaceAll('"', '""')}"';
  }

  static String _csvRows(List<List<String>> rows) =>
      '\uFEFF${rows.map((r) => r.map(_csvCell).join(',')).join('\r\n')}\r\n';

  static List<List<String>> _applicationRows(
    List<VerificationApplication> items,
  ) => [
    [
      'Application ID',
      'Applicant (fictional)',
      'Request Type',
      'Submission Platform',
      'Submitted At',
      'Status',
      'Priority',
      'Purpose',
      'Archived',
      'Archived At',
      'Archive Reason',
    ],
    for (final c in items)
      [
        c.id,
        c.name,
        c.type,
        c.platform,
        _dateTime(c.submitted),
        c.status,
        c.priority,
        c.purpose,
        c.archived ? 'Yes' : 'No',
        _date(c.archivedAt),
        c.archiveReason ?? 'Not recorded',
      ],
  ];

  static List<List<String>> _summaryRows(List<VerificationApplication> items) {
    final finalized = items
        .where((c) => c.status == 'Approved' || c.status == 'Rejected')
        .toList();
    final approved = finalized.where((c) => c.status == 'Approved').length;
    final resident = items.where((c) => c.type == 'Resident Tier 2').length;
    final organization = items
        .where((c) => c.type == 'Org Accreditation')
        .length;
    final archived = items.where((c) => c.archived).length;
    final highPriority = items
        .where((c) => !c.archived && c.needsAction && c.priority == 'High')
        .length;
    final web = items.where((c) => c.platform == 'Web').length;
    final mobile = items.where((c) => c.platform == 'Mobile').length;
    return [
      ['Metric', 'Value'],
      [
        'Data Notice',
        'FICTIONAL DEMO DATA — NOT OFFICIAL VERIFICATION RECORDS',
      ],
      ['Total Applications', '${items.length}'],
      ['Resident Tier 2', '$resident'],
      ['Organization Accreditation', '$organization'],
      ['Pending', '${items.where((c) => c.status == 'Pending').length}'],
      [
        'Under Review',
        '${items.where((c) => c.status == 'Under Review').length}',
      ],
      [
        'Resubmission',
        '${items.where((c) => c.status == 'Resubmission').length}',
      ],
      ['Approved', '$approved'],
      ['Rejected', '${finalized.length - approved}'],
      [
        'Needs Action (active)',
        '${items.where((c) => !c.archived && c.needsAction).length}',
      ],
      ['High Priority (active)', '$highPriority'],
      ['Archived', '$archived'],
      [
        'Approval Rate (finalized only)',
        finalized.isEmpty
            ? 'N/A'
            : '${(approved * 100 / finalized.length).toStringAsFixed(1)}%',
      ],
      ['Web Submissions', '$web'],
      ['Mobile Submissions', '$mobile'],
      [
        'Average Review Turnaround',
        'Unavailable (current repository does not store per-case decision timestamps)',
      ],
      ['AI Screening Outcomes', 'Not connected; no model results available'],
    ];
  }

  static List<List<String>> _historyRows(
    List<VerificationCaseEvent> history,
  ) => [
    ['Application ID', 'Action', 'Recorded At (local demo time)', 'Reason'],
    for (final e in history) [e.caseId, e.action, _dateTime(e.at), e.reason],
  ];

  /// The current repository has no credential expiry or reminder fields.
  /// Preserve the export buttons while explicitly indicating that there are
  /// no available renewal records, rather than fabricating expiry dates.
  static List<List<String>> _renewalRows(
    List<VerificationApplication> items,
  ) => [
    ['Metric', 'Value'],
    ['Notice', 'DEMONSTRATION ONLY — renewal tracking is not connected'],
    ['Applications in provided scope', '${items.length}'],
    ['Credential expiry data', 'Not available in VerificationApplication'],
    ['Reminder delivery data', 'Not available in VerificationCaseRepository'],
  ];

  static Future<String?> _saveCsv(String name, List<List<String>> rows) =>
      FileSaver.instance.saveFile(
        name: name,
        bytes: Uint8List.fromList(utf8.encode(_csvRows(rows))),
        fileExtension: 'csv',
        mimeType: MimeType.csv,
      );

  static String _filePart(String value) {
    final cleaned = value.toLowerCase().replaceAll(
      RegExp(r'[^a-z0-9_-]+'),
      '_',
    );
    return cleaned.isEmpty ? 'all' : cleaned;
  }

  static Future<String?> exportRenewalsCsv(
    List<VerificationApplication> items,
  ) => _saveCsv('kaisa_verification_renewals_demo', _renewalRows(items));

  static Future<String?> exportCsv({
    required List<VerificationApplication> cases,
    required String scope,
    required bool summary,
  }) => _saveCsv(
    'kaisa_verification_${summary ? 'analytics' : 'applications'}_${_filePart(scope)}_demo',
    summary ? _summaryRows(cases) : _applicationRows(cases),
  );

  static Future<String?> exportHistoryCsv(
    List<VerificationCaseEvent> history,
  ) => _saveCsv(
    'kaisa_verification_decision_history_demo',
    _historyRows(history),
  );

  /// Helpers for pages that want the freshest shared demo records.
  static List<VerificationApplication> get currentApplications =>
      _repository.applications;
  static List<VerificationCaseEvent> get currentHistory => _repository.events;
}

/// Exports the exact aggregate snapshot displayed by the live report.
class CommunityReportExport {
  static List<List<String>> rows(Map<String, dynamic> report) => [
    ['Section', 'Metric', 'Value'],
    ['Scope', 'Generated at (UTC)', '${report['generated_at']}'],
    [
      'Scope',
      'Period (Philippine time)',
      "${report['from']} to ${report['to']}",
    ],
    [
      'Scope',
      'Organization',
      '${report['organization_name'] ?? (report['organization_id'] == null ? 'All Organizations' : 'Organization unavailable')}',
    ],
    ['Scope', 'Organization category', '${report['category'] ?? 'All'}'],
    [
      'Scope',
      'Definition',
      'Current totals; date range applies to new records and recorded activity only. Activity is citywide.',
    ],
    for (final e in (report['metrics'] as Map).entries)
      ['Summary', '${e.key}', '${e.value}'],
    for (final r in report['groups'] as List)
      ['${r['section']}', '${r['label']}', '${r['count']}'],
  ];
  static Future<String?> csv(Map<String, dynamic> report) => saveRows(
    'kaisa_community_report_${report['to']}',
    rows(report),
    pdf: false,
  );

  static Future<String?> pdf(Map<String, dynamic> report) => saveRows(
    'kaisa_community_report_${report['to']}',
    rows(report),
    pdf: true,
  );

  static Future<String?> saveRows(
    String name,
    List<List<String>> data, {
    required bool pdf,
    String title = 'Reports & Analytics',
    String preparedBy = 'Community Affairs Administrator',
    String? appliedScope,
  }) async {
    if (!pdf) return VerificationAnalyticsExport._saveCsv(name, data);
    final body = data.skip(1).toList();
    final metadata = <String, String>{
      for (final row in body)
        if (row.length == 3 && row.first == 'Scope') row[1]: row[2],
    };
    final rawPeriod = metadata['Period (Philippine time)']?.split(' to ');
    final scope = [
      if (rawPeriod != null && rawPeriod.length == 2)
        '${KaisaPdfReport.date(rawPeriod.first)} \u2013 ${KaisaPdfReport.date(rawPeriod.last)}',
      if (metadata['Organization'] case final organization?) organization,
      if (metadata['Organization category'] case final category?)
        'Category: $category',
    ].join(' | ');
    final bytes = await KaisaPdfReport.build(
      category: 'LGU Community Affairs Administration',
      title: title,
      preparedBy: preparedBy,
      scope: appliedScope ?? scope,
      headings: data.isEmpty ? const [] : data.first,
      rows: [
        for (final row in body)
          if (row.firstOrNull != 'Scope') row,
      ],
      notes: [
        if (metadata['Generated at (UTC)'] case final snapshot?)
          'Database snapshot: ${KaisaPdfReport.date(snapshot, withTime: true)} PHT.',
        if (metadata['Definition'] case final definition?) definition,
      ],
    );
    return FileSaver.instance.saveFile(
      name: name,
      bytes: bytes,
      fileExtension: 'pdf',
      mimeType: MimeType.pdf,
    );
  }
}
