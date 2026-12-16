import 'dart:convert';

import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pdf;

import 'operations_announcement_model.dart';
import 'operations_announcement_service.dart';
import 'operations_data_service.dart';
import 'operations_participation_model.dart';
import 'operations_participation_service.dart';

enum OperationsReportType {
  organization('Organization Activity Report'),
  events('Event Summary Report'),
  participation('Resident Participation Report'),
  engagement('Community Engagement Report'),
  announcements('Official Announcements Report');

  const OperationsReportType(this.label);
  final String label;
}

class OperationsReportFilters {
  const OperationsReportFilters({
    this.type = OperationsReportType.events,
    this.range,
    this.host,
    this.category,
  });
  final OperationsReportType type;
  final DateTimeRange? range;
  final String? host, category;
  bool get isAnnouncement => type == OperationsReportType.announcements;

  String get period => range == null
      ? 'All Dates'
      : '${calendarDate(range!.start)} – ${calendarDate(range!.end)}';

  String get scope => isAnnouncement
      ? '$period · Announcement last updated'
      : '$period · ${host ?? 'All Organizations'} · ${category ?? 'All Categories'} · Activity dates';

  bool contains(Object? value) {
    if (range == null) return true;
    final d = DateTime.tryParse(
      '$value',
    )?.toUtc().add(const Duration(hours: 8));
    if (d == null) return false;
    final day = ParticipationReport.date(d);
    return day.compareTo(ParticipationReport.date(range!.start)) >= 0 &&
        day.compareTo(ParticipationReport.date(range!.end)) <= 0;
  }
}

String calendarDate(DateTime day) => ParticipationReport.manilaDateTime(
  DateTime.utc(day.year, day.month, day.day).toIso8601String(),
).replaceFirst(RegExp(r' \d{1,2}:\d{2} [AP]M$'), '');

String reportLabel(String value) => value
    .split(RegExp(r'[_ ]+'))
    .map((s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1))
    .join(' ');

class OperationsReportData {
  OperationsReportData(
    this.filters, {
    this.activity,
    this.announcements = const [],
    this.eventStatuses = const {},
  });

  final OperationsReportFilters filters;
  final ParticipationReport? activity;
  final List<OperationsAnnouncement> announcements;
  final Map<String, String> eventStatuses;

  static Future<OperationsReportData> load(
    OperationsReportFilters filters,
  ) async {
    if (filters.isAnnouncement) {
      final rows = await OperationsAnnouncementService.instance.list();
      return OperationsReportData(
        filters,
        announcements: rows
            .where((r) => filters.contains(r.updatedAt))
            .toList(),
      );
    }
    final (activity, schedule) = await (
      OperationsParticipationService.instance.fetch(
        from: filters.range?.start,
        to: filters.range?.end,
        host: filters.host,
        category: filters.category,
      ),
      OperationsDataService.instance.fetchEvents(),
    ).wait;
    return OperationsReportData(
      filters,
      activity: activity,
      eventStatuses: {
        for (final event in schedule)
          event.id: event.isPublished
              ? event.scheduleStatus
              : event.publicationStatus,
      },
    );
  }

  String eventStatus(Map<String, dynamic> row) =>
      reportLabel(eventStatuses[row['event_id']] ?? label(row['status']));

  List<Map<String, dynamic>> get events => activity?.events ?? const [];
  List<Map<String, dynamic>> get months => activity?.monthly ?? const [];
  static int count(Map<String, dynamic> row, String key) =>
      ParticipationReport.count(row, key);
  static String label(Object? value) => ParticipationReport.label(value);
  static String timestamp(Object? value) =>
      ParticipationReport.manilaDateTime(value);

  Map<String, int> get totals {
    final a = activity;
    if (a == null) {
      return {
        'Total Announcements': announcements.length,
        for (final status in ['draft', 'published', 'archived'])
          reportLabel(status): announcements
              .where((r) => r.status == status)
              .length,
      };
    }
    return {
      'Active Organizations': events
          .map((e) => e['organization_name'])
          .whereType<String>()
          .where((name) => name.trim().isNotEmpty)
          .toSet()
          .length,
      'Total Events': events.length,
      'Total Registrations': count(a.metrics, 'registrations'),
      'Recorded Attendance': count(a.metrics, 'check_ins'),
    };
  }

  List<String> get headings => switch (filters.type) {
    OperationsReportType.events => [
      'Event Title',
      'Host Organization',
      'Event Category',
      'Event Date',
      'Registrations',
      'Recorded Attendance',
      'Event Status',
    ],
    OperationsReportType.organization => [
      'Host Organization',
      'Events',
      'Registrations',
      'Recorded Attendance',
    ],
    OperationsReportType.participation => [
      'Event Title',
      'Host Organization',
      'Event Date',
      'Registrations',
      'Recorded Attendance',
      'Unique Attendees',
    ],
    OperationsReportType.engagement => [
      'Event Category',
      'Events',
      'Registrations',
      'Recorded Attendance',
    ],
    OperationsReportType.announcements => [
      'Announcement Title',
      'Category',
      'Priority',
      'Status',
      'Last Updated',
      'Version',
    ],
  };

  List<List<String>> get rows => switch (filters.type) {
    OperationsReportType.events => [
      for (final e in events)
        [
          label(e['title']),
          label(e['organization_name']),
          label(e['category']),
          timestamp(e['starts_at']),
          '${count(e, 'registrations')}',
          '${count(e, 'check_ins')}',
          eventStatus(e),
        ],
    ],
    OperationsReportType.organization => _group('organization_name'),
    OperationsReportType.engagement => _group('category'),
    OperationsReportType.participation => [
      for (final e in events)
        [
          label(e['title']),
          label(e['organization_name']),
          timestamp(e['starts_at']),
          '${count(e, 'registrations')}',
          '${count(e, 'check_ins')}',
          '${count(e, 'unique_attendees')}',
        ],
    ],
    OperationsReportType.announcements => [
      for (final a in announcements)
        [
          a.title,
          a.category,
          reportLabel(a.priority),
          reportLabel(a.status),
          timestamp(a.updatedAt),
          '${a.version}',
        ],
    ],
  };

  List<List<String>> _group(String key) {
    final groups = <String, List<Map<String, dynamic>>>{};
    for (final event in events) {
      groups.putIfAbsent(label(event[key]), () => []).add(event);
    }
    return [
      for (final name in groups.keys.toList()..sort())
        [
          name,
          '${groups[name]!.length}',
          for (final metric in ['registrations', 'check_ins'])
            '${groups[name]!.fold<int>(0, (sum, row) => sum + count(row, metric))}',
        ],
    ];
  }
}

String reportCsvCell(String value) {
  final escaped = RegExp(r'^[\s\uFEFF]*[=+\-@\t\r\n]').hasMatch(value)
      ? "'$value"
      : value;
  return '"${escaped.replaceAll('"', '""')}"';
}

Future<Uint8List> operationalReportBytes(
  OperationsReportData data, {
  required bool asPdf,
  required String title,
  required String administrator,
  required DateTime generated,
}) async {
  final rows = data.rows;
  final metadata = [
    ['Report type', data.filters.type.label],
    ['Reporting scope', data.filters.scope],
    ['Generated', OperationsReportData.timestamp(generated)],
    ['Generated by', administrator],
    ['Matching records', '${rows.length}'],
    for (final total in data.totals.entries) [total.key, '${total.value}'],
  ];
  if (!asPdf) {
    final lines = [
      [title],
      ...metadata,
      <String>[],
      data.headings,
      ...rows,
    ];
    return Uint8List.fromList(
      utf8.encode(
        '\uFEFF${lines.map((row) => row.map(reportCsvCell).join(',')).join('\r\n')}',
      ),
    );
  }
  final logo = await rootBundle.load('assets/images/kaisa_logo.png');
  final document = pdf.Document();
  // Helvetica supports Latin-1. Replace unsupported glyphs without changing CSV.
  String safe(String value) => value.replaceAll(RegExp(r'[^\x20-\xFF\n]'), '?');
  document.addPage(
    pdf.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape,
      maxPages: 10000,
      footer: (c) => pdf.Align(
        alignment: pdf.Alignment.centerRight,
        child: pdf.Text('Page ${c.pageNumber} of ${c.pagesCount}'),
      ),
      build: (_) => [
        pdf.Row(
          children: [
            pdf.Image(
              pdf.MemoryImage(
                logo.buffer.asUint8List(logo.offsetInBytes, logo.lengthInBytes),
              ),
              width: 44,
            ),
            pdf.SizedBox(width: 12),
            pdf.Expanded(
              child: pdf.Text(
                'KAISA | ${safe(title)}',
                style: pdf.TextStyle(
                  fontSize: 20,
                  fontWeight: pdf.FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        pdf.SizedBox(height: 12),
        ...metadata.map((pair) => pdf.Text(safe(pair.join(': ')))),
        pdf.SizedBox(height: 14),
        if (rows.isEmpty) pdf.Text('No matching records.'),
        if (rows.isNotEmpty)
          pdf.TableHelper.fromTextArray(
            headers: data.headings,
            data: rows.map((row) => row.map(safe).toList()).toList(),
            cellStyle: const pdf.TextStyle(fontSize: 9),
            headerDecoration: const pdf.BoxDecoration(
              color: PdfColors.green100,
            ),
          ),
      ],
    ),
  );
  return document.save();
}

Future<void> saveOperationalReport(
  Uint8List bytes,
  bool asPdf,
  DateTime now,
) async {
  final destination = await FileSaver.instance.saveFile(
    name:
        'KAISA_Operations_${ParticipationReport.date(now.toUtc().add(const Duration(hours: 8)))}_${now.millisecondsSinceEpoch}',
    bytes: bytes,
    fileExtension: asPdf ? 'pdf' : 'csv',
    mimeType: asPdf ? MimeType.pdf : MimeType.csv,
  );
  // FileSaver 0.7 can return its error message when a platform returns no path.
  if (destination.trim().isEmpty ||
      destination.startsWith('Something went wrong')) {
    throw StateError('File save was not confirmed.');
  }
}
