import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:kaisa_application/core/theme/app_theme.dart';
import 'package:kaisa_application/features/organization_admin/profile/kaisa_org_profile_page.dart';

class _ProfileFixture extends OrganizationProfileData {
  final _profile = <String, dynamic>{
    'id': 'org-fixture',
    'name': 'Civic Youth Network',
    'category': 'Youth & Education',
    'status': 'published',
    'description': 'Community programs',
    'mission': 'Original public mission',
    'location': 'Cavite City',
    'contact_email': 'civic@example.com',
    'sdg_goals': [4],
    'gallery_images': ['assets/images/cavite/fixture.png'],
  };
  final saves = <Map<String, dynamic>>[];
  final mediaChanges = <(String, String, bool, String?)>[];

  @override
  Future<Map<String, dynamic>> load(String id) async => Map.of(_profile);

  @override
  Future<({int? members, int? events, double? rating, int? ratings})> stats(
    String id,
  ) async => (members: 8, events: 3, rating: 4.5, ratings: 4);

  @override
  Future<Map<String, dynamic>> save(
    String id,
    Map<String, dynamic> values,
  ) async {
    expect(id, 'org-fixture');
    saves.add(Map.of(values));
    _profile.addAll(
      values.map((key, value) => MapEntry(key.substring(2), value)),
    );
    return Map.of(_profile);
  }

  @override
  Future<Map<String, dynamic>> changeImage(
    String id,
    String kind, {
    required bool remove,
    String? path,
    String? reference,
  }) async {
    mediaChanges.add((id, kind, remove, reference));
    _profile['gallery_images'] = <String>[];
    return Map.of(_profile);
  }
}

void main() {
  Future<void> mount(
    WidgetTester tester,
    _ProfileFixture data, {
    bool compact = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = compact
        ? const Size(390, 900)
        : const Size(1440, 1200);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final router = GoRouter(
      initialLocation: '/profile?organizationId=org-fixture',
      routes: [
        GoRoute(
          path: '/profile',
          builder: (_, _) => Scaffold(body: KaisaOrgProfilePage(data: data)),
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

  Finder field(String label) => find.widgetWithText(TextFormField, label);

  testWidgets(
    'live preview follows edits and save validates and persists public fields',
    (tester) async {
      final data = _ProfileFixture();
      await mount(tester, data);
      expect(find.text('Approved Members'), findsOneWidget);
      expect(find.text('4.5'), findsOneWidget);

      await tester.enterText(field('Public Mission'), 'Updated public mission');
      await tester.pumpAndSettle();
      expect(find.text('Updated public mission'), findsNWidgets(2));
      expect(find.text('Unsaved edits'), findsOneWidget);

      await tester.enterText(field('Website (HTTPS)'), 'http://example.com');
      await tap(tester, find.text('Save Profile'));
      expect(find.text('Enter a valid HTTPS website.'), findsOneWidget);
      expect(data.saves, isEmpty);

      await tester.enterText(field('Website (HTTPS)'), 'https://example.com');
      await tap(tester, find.text('5. Gender Equality'));
      await tap(tester, find.text('Save Profile'));
      expect(data.saves.single['p_mission'], 'Updated public mission');
      expect(data.saves.single['p_website'], 'https://example.com');
      expect(data.saves.single['p_sdg_goals'], [4, 5]);
      expect(find.text('Saved'), findsOneWidget);
      await tap(tester, find.text('View Public Preview'));
      expect(find.byType(Dialog), findsOneWidget);
      await tap(tester, find.text('Close'));
    },
  );

  testWidgets('compact branding removal preserves unsaved text until discard', (
    tester,
  ) async {
    final data = _ProfileFixture();
    await mount(tester, data, compact: true);
    await tester.enterText(field('Public Mission'), 'Draft mission');
    await tester.pumpAndSettle();
    await tap(tester, find.text('Remove Photo'));
    await tap(tester, find.text('Remove'));
    expect(data.mediaChanges.single, (
      'org-fixture',
      'gallery',
      true,
      'assets/images/cavite/fixture.png',
    ));
    expect(find.text('Photo Gallery (0/6)'), findsOneWidget);
    expect(find.text('Unsaved edits'), findsOneWidget);
    await tap(tester, find.text('Discard edits'));
    await tap(
      tester,
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Discard edits'),
      ),
    );
    expect(find.text('Draft mission'), findsNothing);
    expect(find.text('Original public mission'), findsNWidgets(2));
    expect(data.saves, isEmpty);
  });
}
