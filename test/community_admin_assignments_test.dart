import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/core/theme/app_theme.dart';
import 'package:kaisa_application/features/lgu_admin/community_affairs/admin_assignments_page.dart';

class _AssignmentFixture extends AdminAssignmentsData {
  static const resident = {
    'id': 'eligible-id',
    'name': 'Maria Santos',
    'email': 'maria+fixture@example.com',
    'barangay': 'Barangay 10',
  };
  final requests = <String>[];
  final changes = <(String, String?, String?, String, String?)>[];
  final delayed = Completer<List<Map<String, dynamic>>>();
  String? currentAdmin = 'old-admin';
  int historyReads = 0;

  @override
  Future<({List<Map<String, dynamic>> organizations, int pendingInvites})>
  workspace() async => (
    organizations: [
      {
        'id': 'draft-org',
        'name': 'Cañacao Green Patrol',
        'status': 'draft',
        'admins': [],
      },
      {
        'id': 'published-org',
        'name': 'Civic Youth',
        'status': 'published',
        'admins': [
          if (currentAdmin != null)
            {'id': currentAdmin, 'name': 'Current Admin'},
        ],
      },
    ],
    pendingInvites: 1,
  );

  @override
  Future<List<Map<String, dynamic>>> candidates(String query) async {
    requests.add(query);
    if (query == 'slow') return delayed.future;
    if ([
      'maria',
      'santos',
      'maria+fixture@example.com',
    ].contains(query.toLowerCase()))
      return [resident];
    return [];
  }

  @override
  Future<void> change({
    required String organizationId,
    required String? oldUserId,
    required String? newUserId,
    required String reason,
    required String? reference,
  }) async {
    changes.add((organizationId, oldUserId, newUserId, reason, reference));
    if (organizationId == 'published-org') currentAdmin = newUserId;
  }

  @override
  Future<List<Map<String, dynamic>>> history(String id) async {
    historyReads++;
    return [
      {
        'action': 'revoke',
        'name': 'Current Admin',
        'previous_role': 'Admin',
        'new_role': 'Member',
        'reason': 'End of term',
      },
    ];
  }
}

void main() {
  Future<void> mount(
    WidgetTester tester,
    _AssignmentFixture data, {
    bool compact = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = compact
        ? const Size(390, 900)
        : const Size(1360, 1120);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        theme: compact ? AppTheme.darkTheme : AppTheme.lightTheme,
        home: Scaffold(body: CommunityAdminAssignmentsPage(data: data)),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('smart search ranks eligible residents and submits appointment', (
    tester,
  ) async {
    final data = _AssignmentFixture();
    await mount(tester, data);
    final directory = find.widgetWithText(
      TextField,
      'Search organization, representative, or UUID',
    );
    await tester.enterText(directory, 'Patrol Canacao');
    await tester.pumpAndSettle();
    expect(find.text('Cañacao Green Patrol'), findsOneWidget);
    expect(find.text('Civic Youth'), findsNothing);

    await tap(tester, find.text('Assign administrator'));
    final search = find.widgetWithText(TextField, 'Search eligible residents');
    await tester.enterText(search, 'slow');
    await tester.pump(const Duration(milliseconds: 360));
    expect(data.requests, contains('slow'));

    await tester.enterText(search, 'Santos   Maria');
    await tester.pump(const Duration(milliseconds: 360));
    await tester.pumpAndSettle();
    expect(data.requests, containsAll(['Santos Maria', 'Santos', 'Maria']));
    expect(find.text('Maria Santos'), findsOneWidget);
    data.delayed.complete([
      {'id': 'stale-id', 'name': 'Slow Result'},
    ]);
    await tester.pumpAndSettle();
    expect(find.text('Slow Result'), findsNothing);
    expect(find.text('Maria Santos'), findsOneWidget);

    await tester.enterText(search, 'MARIA+FIXTURE@EXAMPLE.COM');
    await tester.pump(const Duration(milliseconds: 360));
    await tester.pumpAndSettle();
    expect(find.text('Maria Santos'), findsOneWidget);
    await tap(tester, find.text('Maria Santos'));
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Authorization evidence reference'),
      'Memo 2026-12',
    );
    await tap(tester, find.byType(DropdownButtonFormField<String>));
    await tap(
      tester,
      find.text('R08 \u2014 Requested by authorized party').last,
    );
    await tap(tester, find.byType(CheckboxListTile));
    await tap(tester, find.text('Confirm appointment'));
    expect(data.changes.single, (
      'draft-org',
      null,
      'eligible-id',
      'R08 \u2014 Requested by authorized party',
      'Memo 2026-12',
    ));
  });

  testWidgets('compact layout revokes and shows assignment history', (
    tester,
  ) async {
    final data = _AssignmentFixture();
    await mount(tester, data, compact: true);
    await tap(tester, find.text('Revoke'));
    await tap(tester, find.byType(DropdownButtonFormField<String>));
    await tap(tester, find.textContaining('R08').last);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Reason'),
      'End of term',
    );
    await tap(tester, find.byType(CheckboxListTile));
    await tap(tester, find.text('Confirm revocation'));
    expect(data.changes.single, (
      'published-org',
      'old-admin',
      null,
      'R08 \u2014 Requested by authorized party: End of term',
      null,
    ));
    await tap(tester, find.byTooltip('Assignment history').last);
    expect(find.text('Revoke · Current Admin'), findsOneWidget);
    expect(data.historyReads, 1);
    expect(tester.takeException(), isNull);
  });
}
