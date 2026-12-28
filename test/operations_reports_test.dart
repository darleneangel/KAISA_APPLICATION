import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/core/widgets/chart_details_dialog.dart';
import 'package:kaisa_application/features/lgu_admin/operations/operations_report_widgets.dart';
import 'package:kaisa_application/features/lgu_admin/operations/operations_moderation_model.dart';
import 'package:kaisa_application/features/lgu_admin/operations/operations_moderation_service.dart';
import 'package:kaisa_application/features/lgu_admin/operations/operations_participation_model.dart';
import 'package:kaisa_application/features/lgu_admin/operations/operations_report_data.dart';
import 'package:kaisa_application/features/lgu_admin/operations/operations_reports_page.dart';

OperationsReportData _data(OperationsReportFilters filters) {
  const counts = {
    'registrations': 2,
    'check_ins': 1,
    'check_outs': 0,
    'unique_attendees': 1,
  };
  return OperationsReportData(
    filters,
    activity: ParticipationReport.fromJson({
      'generated_at': '2026-12-16T01:00:00Z',
      'metrics': {
        ...counts,
        'registrations': 14,
        'check_ins': 7,
        'unique_registrants': 2,
        'repeat_attendees': 0,
        'events_with_check_ins': 7,
      },
      'events': [
        for (var i = 0; i < 7; i++)
          {
            ...counts,
            'event_id': 'event-$i',
            'title': i == 6 ? '=unsafe, "title"' : 'Workshop $i',
            'organization_name': 'Test Host',
            'category': 'Workshop',
            'status': 'published',
            'starts_at': '2026-12-16T01:00:00Z',
          },
      ],
      'monthly_trends': [
        {...counts, 'month': '2026-12', 'registrations': 14, 'check_ins': 7},
      ],
      'organizations': [],
      'categories': [],
      'barangays': [],
      'filters': {
        'organizations': ['Test Host'],
        'categories': ['Workshop'],
      },
    }),
    eventStatuses: {'event-0': 'completed'},
  );
}

class _Moderation implements OperationsModerationService {
  @override
  Future<List<Map<String, dynamic>>> eventDecisions() async => [];

  @override
  Future<List<Map<String, dynamic>>> eventOrganizations() async => [];

  @override
  Future<void> decideEvent(Map<String, dynamic> params) async {
    fail('Unexpected event decision in a reports test');
  }

  @override
  Future<List<ModerationReport>> fetchReports() async => [
    ModerationReport.fromJson({
      'report_id': 'case-123',
      'moderation_status': 'investigating',
      'event_title': 'Workshop 0',
      'organization_name': 'Test Host',
      'report_category': 'Safety',
      'reported_at': '2026-12-16T01:00:00Z',
      'explanation': 'Confidential description',
    }),
  ];

  @override
  Future<List<ModerationAction>> fetchHistory() async => [
    ModerationAction.fromJson({
      'report_id': 'case-123',
      'previous_status': 'pending',
      'new_status': 'investigating',
      'reason': 'Recorded review remarks',
      'created_at': '2026-12-16T02:00:00Z',
    }),
  ];

  @override
  Future<void> review(
    ModerationReport report,
    String next,
    String reason,
  ) async {
    expect(report.id, 'case-123');
    expect(next, 'resolved');
    expect(
      reason,
      'R09 \u2014 Corrective action completed: Reviewed and completed.',
    );
  }
}

void main() {
  testWidgets('both report tabs open chart details with matching totals', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1240, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LguReportsPage(
            reportLoader: (filters) async => _data(filters),
            moderationService: _Moderation(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final charts = find.byType(ReportCharts);
    Finder chartText(String value) =>
        find.descendant(of: charts, matching: find.text(value));
    Future<void> check(
      Finder target,
      String title,
      String value, {
      Offset? offset,
    }) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tapAt(tester.getCenter(target) + (offset ?? Offset.zero));
      await tester.pumpAndSettle();
      final dialog = tester.widget<ChartDetailsDialog>(
        find.byType(ChartDetailsDialog),
      );
      expect(dialog.title, title);
      expect(dialog.rows.first.value, value);
      await tester.tap(find.byTooltip('Close chart details'));
      await tester.pumpAndSettle();
    }

    Future<void> checkRing(String title, String count, Offset offset) async {
      final ring = find.descendant(
        of: charts,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is CustomPaint &&
              widget.painter?.runtimeType.toString() == '_Donut',
        ),
      );
      await check(ring, title, count, offset: offset);
      await check(chartText('$title \u00b7 $count'), title, count);
    }

    await check(find.text('Total Registrations'), 'Total Registrations', '14');
    await check(chartText('Workshop'), 'Workshop', '7');
    await checkRing('Published', '6', const Offset(36, 0));
    await checkRing('Completed', '1', const Offset(-18, -31));
    for (final (label, count) in [
      ('Registrations', '14'),
      ('Attendance', '7'),
    ]) {
      await check(
        find.byTooltip('$label: $count'),
        'Dec 2026 \u00b7 $label',
        count,
      );
      await check(chartText(label), label, count);
    }
    await tester.ensureVisible(find.text('Private Event Reports'));
    await tester.tap(find.text('Private Event Reports'));
    await tester.pumpAndSettle();
    await check(find.text('Total Reports'), 'Total Reports', '1');
    await check(chartText('Safety'), 'Safety', '1');
    await checkRing('Under Review', '1', const Offset(36, 0));
    await check(
      find.byTooltip('Submissions: 1'),
      'Dec 2026 \u00b7 Submissions',
      '1',
    );
    await check(chartText('Submissions'), 'Submissions', '1');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'invalid history data shows a retry instead of a rendering error',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1240, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var reads = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LguReportsPage(
              reportLoader: (filters) async => _data(filters),
              historyLoader: () async => [
                if (++reads == 1) {'created_at': 'invalid timestamp'},
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Report History'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Could not load report history'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(reads, 2);
      expect(
        find.text('No report exports match the selected filters.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('reports, generator, private details and history render', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1240, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final exports = <(OperationsReportData, String, bool)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LguReportsPage(
            reportLoader: (filters) async => _data(filters),
            historyLoader: () async => [
              {
                'title': 'December activity',
                'type': OperationsReportType.events.label,
                'administrator': 'Report author',
                'period': 'December 2026',
                'created_at': '2026-12-16T01:00:00Z',
                'format': 'PDF',
              },
            ],
            reportExporter: (data, title, asPdf) async {
              exports.add((data, title, asPdf));
            },
            moderationService: _Moderation(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Total Registrations'), findsOneWidget);
    expect(find.text('Dec 2026'), findsOneWidget);
    expect(find.textContaining('7 matching records'), findsOneWidget);
    expect(find.text('Workshop 0'), findsOneWidget);
    await tester.ensureVisible(find.text('Next'));
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.text('=unsafe, "title"'), findsOneWidget);
    await tester.ensureVisible(find.text('Generate Report'));
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Generate Report'));
    await tester.pumpAndSettle();
    expect(find.text('Generate Operational Report'), findsOneWidget);
    await tester.tap(find.text('CSV Spreadsheet (.csv)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Preview Report'));
    await tester.pumpAndSettle();
    expect(find.text('Generate Operational Report'), findsNothing);
    expect(exports, isEmpty);

    await tester.tap(find.text('Generate Report'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Custom event report');
    await tester.tap(find.text('CSV Spreadsheet (.csv)'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.text('Generate Report'),
      ),
    );
    await tester.pumpAndSettle();
    expect(exports.single.$1.rows, hasLength(7));
    expect(exports.single.$2, 'Custom event report');
    expect(exports.single.$3, isFalse);

    await tester.tap(find.text('Private Event Reports'));
    await tester.pumpAndSettle();
    expect(find.text('Confidential description'), findsNothing);
    expect(find.text('case-123'), findsOneWidget);
    final details = find.text('View Details');
    await tester.ensureVisible(details);
    await tester.tap(details);
    await tester.pumpAndSettle();
    expect(find.text('Confidential Event Report'), findsOneWidget);
    expect(find.text('Confidential description'), findsOneWidget);
    expect(find.textContaining('Recorded review remarks'), findsOneWidget);
    final dialogField = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(TextField),
    );
    await tester.ensureVisible(dialogField);
    await tester.tap(find.byType(DropdownButtonFormField<String>).last);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('R09').last);
    await tester.pumpAndSettle();
    await tester.enterText(dialogField, 'Reviewed and completed.');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark Resolved'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Close'));
    await tester.pumpAndSettle();

    final history = find.text('Report History');
    await tester.ensureVisible(history);
    await tester.tap(history);
    await tester.pumpAndSettle();
    expect(find.text('December activity'), findsOneWidget);
    expect(find.text('Report author'), findsOneWidget);
    expect(find.text('December 16, 2026 9:00 AM'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'unmatched');
    await tester.pumpAndSettle();
    expect(
      find.text('No report exports match the selected filters.'),
      findsOneWidget,
    );
    expect(find.text('December activity'), findsNothing);
    await tester.binding.setSurfaceSize(const Size(620, 900));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Operational Reports'));
    await tester.pumpAndSettle();
    expect(find.text('Events by Category'), findsOneWidget);
    final choice = find.widgetWithText(
      ChoiceChip,
      'Organization Activity Report',
    );
    await tester.ensureVisible(choice);
    await tester.tap(choice);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Organization Activity Report · 1 matching records'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('exports all rows and escapes formula-like values', (
    tester,
  ) async {
    final data = _data(const OperationsReportFilters());
    final date = DateTime.utc(2026, 12, 16, 1);
    final csv = utf8.decode(
      await operationalReportBytes(
        data,
        asPdf: false,
        title: 'Test export',
        administrator: 'Test admin',
        generated: date,
      ),
    );
    expect(csv, contains('"Event Title"'));
    expect(csv, contains('December 16, 2026 9:00 AM'));
    expect(csv, contains('"\'=unsafe, ""title"""'));
    final result = await tester.runAsync(
      () => operationalReportBytes(
        data,
        asPdf: true,
        title: 'Test export',
        administrator: 'Test admin',
        generated: date,
      ),
    );
    expect(ascii.decode(result!.take(5).toList()), '%PDF-');
  });

  test('report filter uses Manila calendar days', () {
    final filters = OperationsReportFilters(
      range: DateTimeRange(
        start: DateTime(2026, 12, 16),
        end: DateTime(2026, 12, 16),
      ),
    );
    expect(filters.contains('2026-12-15T16:00:00Z'), isTrue);
    expect(filters.contains('2026-12-16T16:00:00Z'), isFalse);
  });
}
