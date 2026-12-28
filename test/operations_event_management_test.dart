import 'package:kaisa_application/features/lgu_admin/operations/operations_event_details_dialog.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:kaisa_application/features/lgu_admin/operations/event_decisions_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/core/theme/app_theme.dart';
import 'package:kaisa_application/features/lgu_admin/operations/event_moderation_page.dart';
import 'package:kaisa_application/features/lgu_admin/operations/operations_moderation_model.dart';
import 'package:kaisa_application/features/lgu_admin/operations/event_monitoring_page.dart';
import 'package:kaisa_application/features/lgu_admin/operations/operations_event_model.dart';

OperationsEvent _event(String id, String title, String start) =>
    OperationsEvent.fromJson({
      'id': id,
      'title': title,
      'organization_name': 'Harbor Civic',
      'category': 'Environment',
      'location': 'Cavite City Seafront',
      'description': 'Restore the shoreline.',
      'publication_status': 'published',
      'schedule_status': 'Completed',
      'starts_at': start,
      'registration_count': 10,
      'attendance_count': 8,
      'attendance_tracking': true,
      'organization_link_status': 'matched',
    });

void main() {
  test('decision errors explain the actual failure', () {
    expect(
      eventDecisionError(
        const PostgrestException(
          code: 'PGRST202',
          message: 'Could not find the function public.kaisa_event_decision',
        ),
      ),
      contains('event holds migration'),
    );
    expect(
      eventDecisionError(
        const PostgrestException(
          code: '23P01',
          message: 'KAISA_VENUE_RESERVED',
        ),
      ),
      contains('already reserved'),
    );
    expect(
      eventDecisionError(
        const PostgrestException(
          code: '42501',
          message: 'Operations administrator access required',
        ),
      ),
      contains('permissions'),
    );
    expect(
      eventDecisionError(
        const PostgrestException(
          code: '22023',
          message: 'Choose a registration closing time in the future.',
        ),
      ),
      'Choose a registration closing time in the future.',
    );
  });

  testWidgets(
    'ongoing events offer hold and surface missing RPCs',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1100, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final now = DateTime.now().toUtc();
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: OperationsEventDetailsDialog(
              eventId: 'ongoing',
              title: 'Ongoing event',
              loadDetails: (_) async => (
                event: OperationsEvent.fromJson({
                  'id': 'ongoing',
                  'title': 'Ongoing event',
                  'publication_status': 'published',
                  'schedule_status': 'Ongoing',
                  'starts_at': now
                      .subtract(const Duration(hours: 1))
                      .toIso8601String(),
                  'ends_at': now
                      .add(const Duration(hours: 1))
                      .toIso8601String(),
                  'registration_count': 2,
                  'attendance_count': 1,
                }),
                objectives: null,
              ),
              loadFeedback: (_) async => [],
              decideEvent: (_) async => throw const PostgrestException(
                code: 'PGRST202',
                message:
                    'Could not find the function public.kaisa_event_decision',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Cancel Event'), findsNothing);
      await tester.tap(find.text('Place Event on Hold'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('R05').last);
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(FilledButton, 'Place Event on Hold'),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('event holds migration'), findsOneWidget);
      expect(find.textContaining('status and schedule'), findsNothing);
    },
  );

  testWidgets('details moderate an event without a resident report', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1100, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var status = 'published';
    final decisions = <Map<String, dynamic>>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: OperationsEventDetailsDialog(
            eventId: 'cleanup',
            title: 'Cleanup',
            loadDetails: (_) async => (
              event: OperationsEvent.fromJson({
                'id': 'cleanup',
                'title': 'Cleanup',
                'publication_status': status,
                'schedule_status': 'Upcoming',
                'ends_at': '2099-01-02T01:00:00Z',
                'registration_count': 1,
                'attendance_count': 0,
              }),
              objectives: null,
            ),
            loadFeedback: (_) async => [],
            decideEvent: (params) async {
              decisions.add(params);
              status = switch (params['p_action']) {
                'hold' => 'on_hold',
                'release' => 'published',
                _ => 'cancelled',
              };
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<void> reason(String code) async {
      await tap(find.byType(DropdownButtonFormField<String>));
      await tap(find.textContaining(code).last);
    }

    final hold = find.widgetWithText(OutlinedButton, 'Place Event on Hold');
    await tap(hold);
    expect(find.byType(TextFormField), findsNothing);
    await tap(find.widgetWithText(FilledButton, 'Place Event on Hold'));
    expect(decisions, isEmpty);
    await reason('R10');
    await tap(find.widgetWithText(FilledButton, 'Place Event on Hold'));
    expect(decisions, isEmpty);
    await tester.enterText(find.byType(TextFormField), 'Verify permits');
    await tap(find.widgetWithText(FilledButton, 'Place Event on Hold'));
    expect(decisions.single['p_other'], 'Verify permits');
    expect(decisions.single['p_deadline'], isNull);
    expect(hold, findsNothing);
    await tap(find.widgetWithText(OutlinedButton, 'Release Hold'));
    await reason('R09');
    expect(find.byType(TextFormField), findsNothing);
    await tap(find.widgetWithText(FilledButton, 'Release Hold'));
    expect(hold, findsOneWidget);
    expect(find.text('Cancel Event'), findsNothing);
    expect(decisions.map((d) => d['p_action']), ['hold', 'release']);
    expect(hold, findsNothing);
    expect(find.text('Cancel Event'), findsNothing);
  });

  testWidgets('historical duplicates stay reviewable outside primary counts', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1100, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    ModerationReport report(String id, bool duplicate) =>
        ModerationReport.fromJson({
          'report_id': id,
          'event_title': 'Harbor cleanup',
          'moderation_status': 'pending',
          'historical_duplicate': duplicate,
        });
    await tester.pumpWidget(
      MaterialApp(
        home: EventModerationPage(
          loadReports: () async => [
            report('primary', false),
            report('historical', true),
            report('different-resident', false),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('2'), findsNWidgets(2));
    expect(find.text('Harbor cleanup'), findsNWidgets(2));
    expect(find.text('Harbor cleanup (historical duplicate)'), findsNothing);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Historical duplicates'));
    await tester.pumpAndSettle();
    expect(find.text('Harbor cleanup'), findsNothing);
    await tester.tap(find.text('Harbor cleanup (historical duplicate)'));
    await tester.pumpAndSettle();
    expect(
      find.text('Historical duplicate. Excluded from report counts.'),
      findsOneWidget,
    );
    expect(find.text('Start investigation'), findsOneWidget);
  });

  testWidgets(
    'day schedule lists all events on the PHT date and opens the correct detail',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1100, 1050));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final events = [
        _event('first', 'Sunrise cleanup', '2026-12-15T17:00:00Z'),
        _event('second', 'Harbor cleanup', '2026-12-16T01:30:00Z'),
        _event('third', 'Other day', '2026-12-17T01:30:00Z'),
      ];
      final detailsLoads = <String>[];
      final feedbackLoads = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: EventMonitoringPage(
              loadEvents: () async => events,
              loadDetails: (id) async {
                detailsLoads.add(id);
                return (
                  event: events.singleWhere((event) => event.id == id),
                  objectives: null,
                );
              },
              loadFeedback: (id) async {
                feedbackLoads.add(id);
                return [];
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Event Status Breakdown'), findsOneWidget);
      expect(find.text('Top Hosting Organizations'), findsOneWidget);
      final day = find.byKey(const ValueKey('operations-day-2026-12-16'));
      await tester.ensureVisible(day);
      await tester.tap(day);
      await tester.pumpAndSettle();
      final dialog = find.byType(Dialog);
      expect(
        find.descendant(
          of: dialog,
          matching: find.text('2 scheduled events across 1 organization'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('Sunrise cleanup')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('Other day')),
        findsNothing,
      );
      expect(
        tester
            .widget<OutlinedButton>(
              find.widgetWithText(OutlinedButton, 'Export Day Sheet (PDF)'),
            )
            .onPressed,
        isNotNull,
      );

      await tester.tap(find.widgetWithText(ListTile, 'Harbor cleanup'));
      await tester.pumpAndSettle();
      expect(detailsLoads, ['second']);
      expect(feedbackLoads, ['second']);
      expect(find.textContaining('80.0% Turnout'), findsOneWidget);
      expect(find.text('Export Event Report (PDF)'), findsOneWidget);
      await tester.tap(find.text('Back to Day Schedule'));
      await tester.pumpAndSettle();
      expect(find.text('Export Day Sheet (PDF)'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Close'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);

      final listButton = find.widgetWithText(ChoiceChip, 'List');
      await tester.ensureVisible(listButton);
      await tester.tap(listButton);
      await tester.pumpAndSettle();
      expect(find.text('Other day'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
