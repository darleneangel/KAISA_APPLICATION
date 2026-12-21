import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/core/theme/app_theme.dart';
import 'package:kaisa_application/features/lgu_admin/community_affairs/community_reports_page.dart';

class _ReportFixture extends CommunityReportsData {
  final filters = <(DateTimeRange, String?, String?)>[];
  final exports = <({String name, List<List<String>> rows, bool pdf})>[];

  @override
  Future<Map<String, dynamic>> summary(
    DateTimeRange range,
    String? organizationId,
    String? category,
  ) async {
    filters.add((range, organizationId, category));
    return {
      'generated_at': '2026-12-15T01:00:00Z',
      'from': '2026-09-17',
      'to': '2026-12-15',
      'organization_id': organizationId,
      'organization_name': organizationId == null ? null : 'Civic Youth',
      'scope_ids': ['civic-youth'],
      'category': category,
      'organizations': [
        {'id': 'civic-youth', 'name': 'Civic Youth'},
      ],
      'categories': ['Civic'],
      'metrics': {
        'Resident profiles': 11,
        'Tier 2 residents': 3,
        'Registered organizations': 9,
        'Organizations with assigned admin': 4,
        'New resident profiles in period': 4,
        'New organizations in period': 3,
      },
      'groups': [
        {'section': 'Resident tiers', 'label': 'Tier 2', 'count': 3},
        {
          'section': 'Resident tiers',
          'label': 'No Tier 2 entitlement',
          'count': 1,
        },
        {'section': 'Representative coverage', 'label': 'Assigned', 'count': 4},
        {
          'section': 'Representative coverage',
          'label': 'Unassigned',
          'count': 5,
        },
        {
          'section': 'New resident profiles by month',
          'label': '2026-11',
          'count': 1,
        },
        {
          'section': 'New resident profiles by month',
          'label': '2026-12',
          'count': 3,
        },
        {
          'section': 'New organizations by month',
          'label': '2026-11',
          'count': 0,
        },
        {
          'section': 'New organizations by month',
          'label': '2026-12',
          'count': 3,
        },
        {'section': 'Organization categories', 'label': 'Civic', 'count': 9},
        {
          'section': 'Administrative activity',
          'label': 'Registry record changes',
          'count': 2,
        },
      ],
    };
  }

  @override
  Future<List<Map<String, dynamic>>> activity(DateTimeRange range) async => [
    {
      'created_at': '2026-12-14T05:00:00Z',
      'category': 'Organization Registry',
      'action': 'Edited',
      'subject': 'Civic Youth',
      'actor': 'fixture@example.com',
    },
    {
      'created_at': '2026-12-13T05:00:00Z',
      'category': 'Admin Assignments',
      'action': 'Assigned',
      'subject': 'Civic Network',
    },
  ];

  @override
  Future<List<Map<String, dynamic>>> registry() async => [
    {
      'name': 'Civic Youth',
      'category': 'Civic',
      'location': 'Cavite City',
      'status': 'published',
    },
    {
      'name': 'Sports Alliance',
      'category': 'Sports',
      'location': 'Cavite City',
      'status': 'draft',
    },
  ];

  @override
  Future<String?> save(
    String name,
    List<List<String>> rows, {
    required bool pdf,
    required String title,
    String? appliedScope,
  }) async {
    exports.add((name: name, rows: rows, pdf: pdf));
    return name;
  }
}

void main() {
  Future<void> mount(
    WidgetTester tester,
    _ReportFixture data, {
    bool compact = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = compact
        ? const Size(390, 862)
        : const Size(1360, 1180);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        theme: compact ? AppTheme.darkTheme : AppTheme.lightTheme,
        home: Scaffold(body: VerificationReportsPage(data: data)),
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

  testWidgets(
    'filters request a fresh report and full exports include sections outside the active tab',
    (tester) async {
      final data = _ReportFixture();
      await mount(tester, data);
      expect(find.text('Reports & Analytics'), findsOneWidget);
      expect(find.text('Cumulative Civic Growth'), findsOneWidget);
      await tap(
        tester,
        find.widgetWithText(DropdownButtonFormField<String>, 'Organization'),
      );
      await tap(tester, find.text('Civic Youth').last);
      expect(data.filters.last.$2, 'civic-youth');
      await tap(
        tester,
        find.widgetWithText(DropdownButtonFormField<String>, 'Quick ranges'),
      );
      await tap(tester, find.text('Last 30 days').last);
      expect(data.filters.last.$1.duration.inDays, 29);
      expect(data.filters.last.$2, 'civic-youth');
      await tap(tester, find.text('Residents'));
      await tap(tester, find.text('Export CSV'));
      expect(data.exports.single.pdf, isFalse);
      expect(
        data.exports.single.rows,
        contains(equals(['Scope', 'Organization', 'Civic Youth'])),
      );
      expect(
        data.exports.single.rows,
        contains(equals(['Summary', 'Resident profiles', '11'])),
      );
      expect(
        data.exports.single.rows,
        contains(equals(['Organization categories', 'Civic', '9'])),
      );
      await tap(tester, find.text('Export Full PDF Report'));
      expect(data.exports.last.pdf, isTrue);
    },
  );

  testWidgets(
    'activity search and row PDF use scoped audit data without exporting actor email',
    (tester) async {
      final data = _ReportFixture();
      await mount(tester, data);
      await tap(tester, find.text('Activity'));
      final search = find.widgetWithText(
        TextField,
        'Search target record or action',
      );
      await tester.ensureVisible(search);
      await tester.enterText(search, 'Civic Edited');
      await tester.pumpAndSettle();
      expect(find.text('Civic Youth'), findsOneWidget);
      expect(find.text('Civic Network'), findsNothing);
      expect(
        find.descendant(
          of: find.byTooltip('Export activity record as PDF'),
          matching: find.text('Export PDF'),
        ),
        findsOneWidget,
      );
      await tap(tester, find.byTooltip('Export activity record as PDF'));
      expect(data.exports.single.pdf, isTrue);
      expect(data.exports.single.rows.last, [
        'December 14, 2026 1:00 PM',
        'Organization Registry',
        'Edited',
        'Civic Youth',
      ]);
      expect(data.exports.single.rows.length, 2);
    },
  );

  testWidgets(
    'compact dark reports render and registry export respects organization category',
    (tester) async {
      final data = _ReportFixture();
      await mount(tester, data, compact: true);
      await tap(
        tester,
        find.widgetWithText(
          DropdownButtonFormField<String>,
          'Organization category',
        ),
      );
      await tap(tester, find.text('Civic').hitTestable().last);
      expect(data.filters.last.$3, 'Civic');
      await tap(tester, find.widgetWithText(ChoiceChip, 'Organizations'));
      await tap(tester, find.text('All Listed Organizations'));
      expect(data.exports.single.rows.last.first, 'Civic Youth');
      expect(data.exports.single.rows.length, 2);
    },
  );
}
