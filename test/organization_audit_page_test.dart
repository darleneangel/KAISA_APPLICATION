import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:kaisa_application/core/theme/app_theme.dart';
import 'package:kaisa_application/features/organization_admin/audit/kaisa_org_audit_page.dart';
import 'package:kaisa_application/features/organization_admin/audit/org_audit_repository.dart';

class _AuditFixture extends OrgAuditRepository {
  _AuditFixture({this.realtime = true});

  final bool realtime;
  final records = <OrgAuditRecord>[
    const OrgAuditRecord(
      date: '2026-12-15T01:00:00Z',
      actor: 'Fixture Admin',
      actorUserId: 'fixture-admin-user-id',
      role: 'Admin',
      permissions: ['events.view', 'reports.view'],
      permissionsRecorded: true,
      action: 'Published',
      module: 'Events',
      subject: 'Coastal Cleanup',
      browser: 'Chrome',
      device: 'Desktop',
    ),
    const OrgAuditRecord(
      date: '2026-12-14T08:00:00Z',
      actor: 'Fixture Officer',
      role: 'Officer',
      action: 'Check In',
      module: 'Attendance',
      subject: 'Food Drive',
    ),
  ];
  final reads = <(String, OrgAuditFilters, int, int)>[];
  final exports = <List<OrgAuditRecord>>[];
  VoidCallback? notify;
  bool subscribed = false;
  bool stopped = false;
  bool? exportLogged;

  @override
  Future<OrgAuditBatch> read(
    String id,
    OrgAuditFilters filters, {
    required int offset,
    required int limit,
    int? throughId,
    bool facets = true,
  }) async {
    reads.add((id, filters, offset, limit));
    final filtered = records.where((row) {
      final search = '${row.actor} ${row.action} ${row.module} ${row.subject}'
          .toLowerCase();
      return filters.query.toLowerCase().split(' ').every(search.contains) &&
          (filters.action == null || filters.action == row.action);
    }).toList();
    return OrgAuditBatch(
      records: filtered.skip(offset).take(limit).toList(),
      total: filtered.length,
      realtime: realtime,
      throughId: records.length,
      actors: records.map((row) => row.actor).toSet().toList(),
      actions: records.map((row) => row.action).toSet().toList(),
      browsers: const ['Chrome', 'Not recorded'],
    );
  }

  @override
  VoidCallback watch(
    String id, {
    required VoidCallback onRecord,
    required ValueChanged<OrgAuditConnection> onConnection,
  }) {
    subscribed = true;
    notify = onRecord;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => onConnection(OrgAuditConnection.live),
    );
    return () => stopped = true;
  }

  @override
  Future<void> saveCsv(List<OrgAuditRecord> records) async {
    exports.add(List.of(records));
  }

  @override
  Future<void> recordExport(String id) async {
    exportLogged = true;
  }
}

void main() {
  Future<void> mount(
    WidgetTester tester,
    _AuditFixture repository, {
    bool compact = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = compact
        ? const Size(390, 860)
        : const Size(1360, 1100);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final router = GoRouter(
      initialLocation: '/audit?organizationId=fixture-org',
      routes: [
        GoRoute(
          path: '/audit',
          builder: (_, _) =>
              Scaffold(body: KaisaOrgAuditPage(repository: repository)),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        theme: compact ? AppTheme.darkTheme : AppTheme.lightTheme,
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  test(
    'audit snapshots distinguish unknown from recorded empty permissions',
    () {
      final historical = OrgAuditRecord.fromJson({
        'created_at': '2026-12-15T01:00:00Z',
        'actor_name': 'Historical Admin',
        'actor_role': 'Admin',
        'actor_permissions': <String>[],
        'actor_permissions_recorded': false,
        'actor_user_id': null,
        'action': 'Updated',
        'module': 'Organization Profile',
        'subject': 'Profile',
      });
      final noPermissions = OrgAuditRecord.fromJson({
        'created_at': '2026-12-15T01:00:00Z',
        'actor_name': 'Fixture Member',
        'actor_role': 'Member',
        'actor_permissions': <String>[],
        'actor_permissions_recorded': true,
        'actor_user_id': 'fixture-member-user-id',
        'action': 'Updated',
        'module': 'Organization Profile',
        'subject': 'Profile',
      });
      final unrestrictedAdmin = OrgAuditRecord.fromJson({
        'created_at': '2026-12-15T01:00:00Z',
        'actor_name': 'Fixture Admin',
        'actor_role': 'Admin',
        'actor_permissions': ['*'],
        'actor_permissions_recorded': true,
        'actor_user_id': 'fixture-admin-user-id',
        'action': 'Updated',
        'module': 'Organization Profile',
        'subject': 'Profile',
      });

      expect(historical.actorUserId, isNull);
      expect(historical.permissionsLabel, 'Not recorded');
      expect(noPermissions.actorUserId, 'fixture-member-user-id');
      expect(noPermissions.permissionsLabel, 'No permissions');
      expect(
        unrestrictedAdmin.permissionsLabel,
        'All organization permissions',
      );
    },
  );

  testWidgets(
    'refreshes on realtime insert and exports only filtered records',
    (tester) async {
      final data = _AuditFixture();
      await mount(tester, data);
      expect(find.text('Audit Logs'), findsOneWidget);
      expect(find.text('Live updates'), findsOneWidget);
      expect(data.subscribed, isTrue);
      expect(data.reads.first.$1, 'fixture-org');
      expect(find.text('Coastal Cleanup'), findsOneWidget);

      data.records.insert(
        0,
        const OrgAuditRecord(
          date: '2026-12-15T02:00:00Z',
          actor: 'Fixture Admin',
          action: 'Updated',
          module: 'Organization Profile',
          subject: 'Public organization profile',
        ),
      );
      data.notify!();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text('Public organization profile'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'cleanup published');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.text('Food Drive'), findsNothing);
      await tap(tester, find.byTooltip('View audit record'));
      expect(find.text('Audit Record Details'), findsOneWidget);
      expect(find.text('fixture-admin-user-id'), findsOneWidget);
      expect(find.text('events.view; reports.view'), findsOneWidget);
      await tap(tester, find.text('Close'));
      await tap(tester, find.text('Export Logs'));
      expect(data.exports.single.single.subject, 'Coastal Cleanup');
      expect(data.exportLogged, isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
      expect(data.stopped, isTrue);
    },
  );

  testWidgets(
    'compact fallback uses real staff history and refreshes without a subscription',
    (tester) async {
      final data = _AuditFixture(realtime: false);
      await mount(tester, data, compact: true);
      expect(find.text('Auto-refresh'), findsOneWidget);
      expect(data.subscribed, isFalse);
      final loadCount = data.reads.length;
      await tester.pump(const Duration(seconds: 16));
      await tester.pumpAndSettle();
      expect(data.reads.length, greaterThan(loadCount));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
