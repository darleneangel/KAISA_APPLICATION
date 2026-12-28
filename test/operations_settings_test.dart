import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/features/lgu_admin/operations/operations_settings_page.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Store extends OperationsSettingsStore {
  bool allowed = true;
  bool fail = false;
  int saves = 0;
  final values = {'general': true, 'events': false, 'assignments': true};
  @override
  Future<User?> profile() async => User(
    id: 'fixture',
    appMetadata: {
      'is_super_admin': true,
      'kaisa_lgu_role': allowed ? 'lgu_operations_admin' : 'lgu_it_admin',
    },
    userMetadata: const {'full_name': 'Test Administrator'},
    aud: 'authenticated',
    createdAt: '2026-12-16T01:00:00Z',
    email: 'operations@example.invalid',
  );

  @override
  Future<Map<String, bool>> preferences([
    Map<String, bool> changes = const {},
  ]) async {
    if (changes.isNotEmpty) {
      saves++;
      if (fail) throw StateError('Offline');
      values.addAll(changes);
    }
    return Map.of(values);
  }
}

void main() {
  testWidgets('loads saved preferences, handles failure, and confirms reset', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1100, 980));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = _Store();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: LguSettingsPage(store: store)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Test Administrator'), findsOneWidget);
    final events = find.widgetWithText(CheckboxListTile, 'Event Activity');
    expect(tester.widget<CheckboxListTile>(events).value, isFalse);
    store.fail = true;
    await tester.ensureVisible(events);
    await tester.tap(events);
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not confirm the save'), findsOneWidget);
    expect(tester.widget<CheckboxListTile>(events).value, isFalse);
    store.fail = false;
    await tester.ensureVisible(find.text('Restore Defaults'));
    await tester.tap(find.text('Restore Defaults'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(events).value, isTrue);
    expect(store.values['events'], isTrue);
    await tester.binding.setSurfaceSize(const Size(510, 860));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'the workspace entry point displays all five Operations sections in order',
    (tester) async {
      final store = _Store();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: LguSettingsPage(store: store, unified: true)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Test Administrator'), findsOneWidget);
      expect(find.text('Operations Settings'), findsOneWidget);
      expect(find.text('Password Recovery'), findsNothing);
      expect(find.text('Change Password'), findsOneWidget);
      expect(find.text('Contact IT for account recovery assistance.'), findsOneWidget);
      final policy = find.text('Terms of Use & Privacy Notice');
      await tester.ensureVisible(policy);
      await tester.tap(policy);
      await tester.pumpAndSettle();
      expect(find.text('Terms of Use'), findsOneWidget);
      expect(find.text('Privacy Notice'), findsOneWidget);
      expect(find.text('Accept'), findsNothing);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Operations Settings'));
      await tester.pumpAndSettle();
      expect(find.byType(TabBar), findsNothing);
      expect(find.byType(SingleChildScrollView), findsOneWidget);
      var previousSectionTop = 0.0;
      for (final title in [
        'Administrator Profile',
        'Account Security',
        'Notification Preferences',
        'Administrator Responsibilities',
        'Policies & References',
      ]) {
        final section = find.text(title);
        expect(section, findsOneWidget);
        final top = tester.getTopLeft(section).dy;
        expect(top, greaterThan(previousSectionTop));
        previousSectionTop = top;
      }
      expect(
        find.widgetWithText(CheckboxListTile, 'Event Activity'),
        findsOneWidget,
      );
    },
  );

  testWidgets('does not expose Operations controls to another role', (
    tester,
  ) async {
    final store = _Store()..allowed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: LguSettingsPage(store: store, unified: true)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(CheckboxListTile), findsNothing);
    expect(find.text('Password Recovery'), findsNothing);
    expect(find.text('Administrator Responsibilities'), findsNothing);
    expect(
      find.text('Operations Administrator access is required.'),
      findsOneWidget,
    );
    expect(store.saves, 0);
  });
}
