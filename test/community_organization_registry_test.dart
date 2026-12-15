import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/core/theme/app_theme.dart';
import 'package:kaisa_application/features/lgu_admin/community_affairs/organization_registry_page.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _RegistryFixture extends OrganizationRegistryData {
  final records = <Map<String, dynamic>>[
    {
      'id': 'civic-group',
      'name': 'Civic Group',
      'category': 'Community',
      'location': 'Cavite City',
      'description': 'Community activities',
      'mission': 'Support civic engagement',
      'status': 'published',
    },
  ];
  final updates = <(String, String, String, String)>[];
  bool failFirstSave = true;
  bool? lastSaveWasEdit;
  int reads = 0;

  @override
  bool get canManage => true;

  @override
  Future<List<Map<String, dynamic>>> organizations() async {
    reads++;
    return records.map(Map<String, dynamic>.of).toList();
  }

  @override
  Future<Map<String, dynamic>?> publishedProfile(String id) async => {
    'public_mission': 'Updated organization mission',
    'office_hours': 'Monday 9 AM',
  };

  @override
  Future<List<Map<String, dynamic>>> representatives(String id) async => [
    if (id == 'civic-group')
      {'name': 'Test Appointee', 'email': 'fixture@example.com', 'tier': 2},
  ];

  @override
  Future<List<Map<String, dynamic>>> history(String id) async => [
    if (id == 'civic-group')
      {
        'previous_status': 'published',
        'new_status': 'unpublished',
        'reason': 'Routine review',
      },
  ];

  @override
  Future<void> save(
    Map<String, dynamic> values, {
    required bool editing,
  }) async {
    if (failFirstSave) {
      failFirstSave = false;
      throw const PostgrestException(message: 'Duplicate', code: '23505');
    }
    lastSaveWasEdit = editing;
    final data = {
      for (final key in [
        'name',
        'category',
        'description',
        'mission',
        'location',
      ])
        key: values['p_$key'],
    };
    if (editing) {
      records.singleWhere((row) => row['id'] == values['p_id']).addAll(data);
    } else {
      records.add({
        'id': 'new-group',
        ...data,
        'status': values['p_publish'] == true ? 'published' : 'draft',
      });
    }
  }

  @override
  Future<void> changeStatus({
    required String id,
    required String previous,
    required String target,
    required String reason,
  }) async {
    updates.add((id, previous, target, reason));
    records.singleWhere((row) => row['id'] == id)['status'] = target;
  }
}

void main() {
  Future<void> mount(
    WidgetTester tester,
    _RegistryFixture data,
    Size size,
    ThemeData theme,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(body: CommunityOrganizationRegistryPage(data: data)),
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
  Finder menu(String name) => find.byTooltip('Organization actions for $name');

  testWidgets('registers a draft after a recoverable error and edits it', (
    tester,
  ) async {
    final data = _RegistryFixture();
    await mount(tester, data, const Size(1360, 1120), AppTheme.lightTheme);
    await tap(tester, find.text('Register organization'));
    await tap(tester, find.text('Save draft'));
    expect(find.text('Select a category'), findsOneWidget);
    await tester.enterText(
      field('Official organization name'),
      'New Civic Group',
    );
    await tap(
      tester,
      find.descendant(
        of: find.byType(Dialog),
        matching: find.widgetWithText(
          DropdownButtonFormField<String>,
          'Category',
        ),
      ),
    );
    await tap(tester, find.text('Youth & Education').last);
    await tester.enterText(field('Location'), 'Cavite City');
    await tester.enterText(field('Description'), 'Local projects');
    await tester.enterText(field('Mission'), 'Support youth');
    await tap(tester, find.text('Save draft'));
    expect(
      find.text('An organization with this name already exists.'),
      findsOneWidget,
    );
    expect(find.text('New Civic Group'), findsOneWidget);
    await tap(tester, find.text('Save draft'));
    expect(data.records.last['status'], 'draft');
    expect(data.reads, 2);
    await tap(tester, menu('New Civic Group'));
    await tap(tester, find.text('Edit details'));
    await tester.enterText(field('Location'), 'Barangay 10');
    await tap(tester, find.text('Save changes'));
    expect(data.lastSaveWasEdit, isTrue);
    expect(find.text('Barangay 10'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'loads private details and history and submits confirmed status change',
    (tester) async {
      final data = _RegistryFixture();
      await mount(tester, data, const Size(1200, 1024), AppTheme.lightTheme);
      await tap(tester, find.text('Civic Group'));
      expect(find.text('Published organization profile'), findsOneWidget);
      expect(find.text('Updated organization mission'), findsOneWidget);
      expect(find.text('Support civic engagement'), findsOneWidget);
      expect(find.text('Authorized representative'), findsOneWidget);
      expect(find.text('fixture@example.com'), findsOneWidget);
      await tap(tester, find.widgetWithText(FilledButton, 'Close'));
      await tap(tester, menu('Civic Group'));
      await tap(tester, find.text('Unpublish'));
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Unpublish'),
            )
            .onPressed,
        isNull,
      );
      await tester.enterText(find.byType(TextField).last, 'Routine review');
      await tap(tester, find.byType(CheckboxListTile));
      await tap(tester, find.widgetWithText(FilledButton, 'Unpublish'));
      expect(data.updates.single, (
        'civic-group',
        'published',
        'unpublished',
        'Routine review',
      ));
      await tap(tester, menu('Civic Group'));
      await tap(tester, find.text('Status history'));
      expect(find.text('Published → Unpublished'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('compact dark registry filters and resets', (tester) async {
    await mount(
      tester,
      _RegistryFixture(),
      const Size(390, 844),
      AppTheme.darkTheme,
    );
    final search = find.byType(TextField);
    await tester.ensureVisible(search);
    await tester.enterText(search, 'No matching name');
    await tester.pumpAndSettle();
    expect(find.text('No matching organizations.'), findsOneWidget);
    await tap(tester, find.text('Clear filters'));
    expect(find.text('Civic Group'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
