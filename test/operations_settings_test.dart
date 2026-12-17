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
    final events = find.widgetWithText(SwitchListTile, 'Event Activity');
    expect(tester.widget<SwitchListTile>(events).value, isFalse);
    store.fail = true;
    await tester.ensureVisible(events);
    await tester.tap(events);
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not confirm the save'), findsOneWidget);
    expect(tester.widget<SwitchListTile>(events).value, isFalse);
    store.fail = false;
    await tester.ensureVisible(find.text('Restore Defaults'));
    await tester.tap(find.text('Restore Defaults'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(events).value, isTrue);
    expect(store.values['events'], isTrue);
    await tester.binding.setSurfaceSize(const Size(510, 860));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'unified tabs expose saved Operations preferences only to Operations',
    (tester) async {
      final store = _Store();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: LguSettingsPage(store: store, unified: true)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Test Administrator'), findsOneWidget);
      expect(find.text('Maintenance'), findsNothing);
      await tester.tap(find.text('Notifications'));
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(SwitchListTile, 'Event Activity'),
        findsOneWidget,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LguSettingsPage(
              key: const ValueKey('different-role'),
              store: _Store()..allowed = false,
              unified: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Notifications'));
      await tester.pumpAndSettle();
      expect(find.byType(SwitchListTile), findsNothing);
      expect(
        find.text('Operations Administrator access is required.'),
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
        home: Scaffold(body: LguSettingsPage(store: store)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SwitchListTile), findsNothing);
    expect(find.text('Administrator Responsibilities'), findsNothing);
    expect(store.saves, 0);
  });
}
