import 'package:kaisa_application/features/lgu_admin/operations/operations_event_model.dart';
import 'package:kaisa_application/features/lgu_admin/operations/organization_monitoring_page.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/core/theme/app_theme.dart';
import 'package:kaisa_application/features/lgu_admin/operations/operations_dashboard_page.dart';

Map<String, dynamic> organization(
  String id,
  String name,
  int events,
  double? rating,
) => {
  'id': id,
  'name': name,
  'event_count': events,
  'average_rating': rating,
  'rating_count': rating == null ? 0 : 3,
  'registrations': 4,
  'check_ins': 2,
  'category': 'Community',
  'status': 'published',
  'location': 'Cavite City',
  'memberships': 3,
  'followers': 1,
};

void main() {
  test(
    'missing dashboard RPC falls back to authorized live registry and events',
    () async {
      Future<Object?> read(String name, Map<String, dynamic>? params) async {
        switch (name) {
          case 'kaisa_operations_dashboard':
            throw const PostgrestException(
              message: 'Missing RPC',
              code: 'PGRST202',
            );
          case 'kaisa_operations_organization_monitoring':
            return [
              {'id': 'harbor', 'name': 'Harbor', 'approved_members': 3},
            ];
          case 'kaisa_operations_event_monitoring':
            return [
              {
                'id': 'cleanup',
                'organization_name': 'Harbor',
                'organization_link_status': 'matched',
                'publication_status': 'published',
                'registration_count': 5,
                'attendance_count': 4,
                'schedule_status': 'Completed',
              },
              {
                'organization_name': 'Harbor',
                'organization_link_status': 'ambiguous',
                'publication_status': 'published',
              },
              {
                'organization_name': 'Harbor',
                'organization_link_status': 'matched',
                'publication_status': 'draft',
              },
            ];
        }
        throw StateError(name);
      }

      final dashboard = await loadOperationsDashboard(null, read);
      final row = (dashboard['organizations'] as List).single as Map;
      expect(row['event_count'], 1);
      expect(row['registrations'], 5);
      expect(row['check_ins'], 4);
      expect(dashboard['unlinked_events'], 1);
      expect(dashboard['ratings_pending'], true);
      final detail = await loadOperationsDashboard('harbor', read);
      expect((detail['events'] as List).single['status'], 'Completed');
    },
  );

  test('access denial does not fall back to a different RPC', () async {
    final calls = <String>[];
    await expectLater(
      loadOperationsDashboard(null, (name, _) async {
        calls.add(name);
        throw const PostgrestException(message: 'Access denied', code: '42501');
      }),
      throwsA(isA<PostgrestException>()),
    );
    expect(calls, ['kaisa_operations_dashboard']);
  });
  testWidgets(
    'event and rating ranks use different leaders and details load by organization ID',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 850));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final harbor = organization('harbor', 'Harbor Civic', 8, 4.2);
      final youth = organization('youth', 'Youth Network', 4, 4.9);
      final requests = <String?>[];
      final eventRequests = <String>[];
      final feedbackRequests = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: LguAdminDashboardPage(
              loadEventDetails: (id) async {
                eventRequests.add(id);
                return (
                  event: OperationsEvent.fromJson({
                    'id': id,
                    'title': 'Harbor event',
                    'organization_name': 'Harbor Civic',
                    'description': 'Clean up the harbor.',
                    'location': 'Cavite City Seafront',
                    'publication_status': 'published',
                    'schedule_status': 'Upcoming',
                    'starts_at': '2026-12-12T01:30:00Z',
                    'ends_at': '2026-12-12T04:30:00Z',
                    'registration_count': 10,
                    'attendance_count': 0,
                  }),
                  objectives: 'Collect shoreline waste.',
                );
              },
              loadEventFeedback: (id) async {
                feedbackRequests.add(id);
                return [];
              },
              load: (id) async {
                requests.add(id);
                if (id == null)
                  return {
                    'organizations': [youth, harbor],
                    'unlinked_events': 1,
                    'refreshed_at': '2026-12-15T09:00:00Z',
                  };
                return {
                  'organization': harbor,
                  'events': [
                    {
                      'id': 'harbor-cleanup',
                      'title': 'Harbor event',
                      'starts_at': '2026-12-12T01:30:00Z',
                      'registrations': 10,
                      'check_ins': 0,
                      'status': 'Upcoming',
                    },
                  ],
                  'feedback': [
                    {
                      'event_title': 'Past cleanup',
                      'rating': 5,
                      'feedback': 'Well organized',
                      'created_at': '2026-12-10T09:00:00Z',
                    },
                  ],
                  'distribution': {'5': 3},
                };
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Top Performing Organizations'));
      await tester.pumpAndSettle();
      final harborRanks = find.byTooltip('Harbor Civic');
      final youthRanks = find.byTooltip('Youth Network');
      expect(
        tester.getTopLeft(harborRanks.first).dx,
        lessThan(tester.getTopLeft(youthRanks.first).dx),
      );
      expect(
        tester.getTopLeft(youthRanks.last).dx,
        lessThan(tester.getTopLeft(harborRanks.last).dx),
      );
      final topPerforming = harborRanks.first;
      await tester.tap(topPerforming);
      await tester.pumpAndSettle();
      expect(requests, [null, 'harbor']);
      expect(find.text('Harbor event'), findsOneWidget);
      expect(find.text('Well organized'), findsOneWidget);
      final eventButton = find.byTooltip('View event Harbor event');
      await tester.ensureVisible(eventButton);
      await tester.tap(eventButton);
      await tester.pumpAndSettle();
      expect(eventRequests, ['harbor-cleanup']);
      expect(feedbackRequests, ['harbor-cleanup']);
      expect(find.text('Cavite City Seafront'), findsOneWidget);
      expect(find.text('December 12, 2026'), findsOneWidget);
      expect(find.text('9:30 AM – 12:30 PM'), findsOneWidget);
      final cardSizes = [
        for (final label in ['Date & Time', 'Venue', 'Registered', 'Attended'])
          tester.getSize(find.byKey(ValueKey('event-summary-$label'))),
      ];
      expect(cardSizes.toSet(), hasLength(1));
      expect(find.text('Collect shoreline waste.'), findsOneWidget);
      expect(find.text('No verified feedback yet.'), findsOneWidget);
      await tester.tap(find.text('Back to Organization'));
      await tester.pumpAndSettle();
      expect(eventButton, findsOneWidget);
      await tester.tap(eventButton);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Close').last);
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
    },
  );

  testWidgets(
    'monitoring shows only the searchable directory on compact widths',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(380, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: OrganizationMonitoringPage(
              load: (_) async => {
                'organizations': [organization('reef', 'Reef Team', 3, null)],
                'unlinked_events': 0,
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Organization Monitoring'), findsOneWidget);
      expect(find.text('Organization Directory'), findsOneWidget);
      expect(find.text('Visible organizations'), findsNothing);
      expect(find.text('Top Performing Organizations'), findsNothing);
      expect(find.text('Top Rated Organizations'), findsNothing);
      expect(find.text('Reef Team'), findsOneWidget);
      final search = find.byType(TextField);
      expect(search, findsOneWidget);
      await tester.enterText(search, 'unknown group');
      await tester.pumpAndSettle();
      expect(
        find.text('No organizations match the selected filters.'),
        findsOneWidget,
      );
    },
  );
}
