import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/features/lgu_admin/operations/official_announcements_page.dart';
import 'package:kaisa_application/features/lgu_admin/operations/operations_announcement_model.dart';
import 'package:kaisa_application/features/lgu_admin/operations/operations_announcement_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Announcements extends OperationsAnnouncementService {
  final records = <OperationsAnnouncement>[];
  bool fail = true;
  int writes = 0;

  @override
  bool get canPublish => false;

  @override
  Future<List<OperationsAnnouncement>> list() async => [...records];

  @override
  Future<List<Map<String, dynamic>>> history() async => [];

  @override
  Future<void> manage(
    String action, {
    OperationsAnnouncement? existing,
    String? title,
    String? body,
    String? category,
    String? priority,
    String? reason,
  }) async {
    writes++;
    expect(action, 'create');
    if (fail) throw const PostgrestException(message: 'Denied', code: '42501');
    records.add(
      OperationsAnnouncement.fromJson({
        'id': 'test-draft',
        'title': title,
        'body': body,
        'category': category,
        'priority': priority,
        'status': 'draft',
        'version': 1,
        'updated_at': '2026-12-16T01:00:00Z',
      }),
    );
  }
}

void main() {
  testWidgets('renders counts, previews locally, and preserves failed drafts', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final service = _Announcements();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OfficialAnnouncementsPage(announcementService: service),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Total Announcements'), findsOneWidget);
    expect(find.text('0'), findsNWidgets(4));
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('New Announcement'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField).at(0),
      'Test civic notice',
    );
    await tester.enterText(
      find.byType(TextFormField).at(1),
      'Test content for the announcement.',
    );
    await tester.tap(find.text('Preview'));
    await tester.pumpAndSettle();
    expect(find.text('Test civic notice'), findsOneWidget);
    expect(service.writes, 0);

    await tester.tap(find.text('Save Draft'));
    await tester.pumpAndSettle();
    expect(
      find.text('You do not have permission for this action.'),
      findsOneWidget,
    );
    expect(find.text('Test civic notice'), findsOneWidget);

    service.fail = false;
    await tester.tap(find.text('Save Draft'));
    await tester.pumpAndSettle();
    expect(find.text('Test civic notice'), findsOneWidget);
    expect(find.text('1'), findsNWidgets(2));
    final publish = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'Publish'),
    );
    expect(publish.onPressed, isNull);

    await tester.binding.setSurfaceSize(const Size(610, 900));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    expect(find.text('Announcement History'), findsOneWidget);
    expect(find.text('Total Announcements'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
