import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/core/theme/app_theme.dart';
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
