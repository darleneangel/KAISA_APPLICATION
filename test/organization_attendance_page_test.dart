import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kaisa_application/features/organization_admin/attendance/kaisa_attendance_scanner_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final requests = <(String, String?)>[];

  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://kaisa-test.invalid',
      publishableKey: 'test-key',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) async {
        final rpc = request.url.pathSegments.last;
        final body = request.body.isEmpty ? null : jsonDecode(request.body);
        final event = body is Map ? body['p_event_id'] as String? : null;
        requests.add((rpc, event));
        final Object result = switch (rpc) {
          'kaisa_scanner_events' => [
            {'event_id': 'first', 'title': 'City orientation'},
            {'event_id': 'second', 'title': 'Harbor cleanup'},
          ],
          'kaisa_scanner_attendance' => [
            {
              'resident_name': 'Test Resident',
              'resident_email': 'fixture@example.invalid',
              'resident_id': 'resident-42',
              'checked_in_at': '2026-12-15T00:00:00Z',
              'status': 'ATTENDED',
            },
          ],
          'kaisa_offline_roster' => {'event_id': event, 'entries': []},
          _ => throw StateError('Unexpected RPC $rpc'),
        };
        return http.Response(
          jsonEncode(result),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
  });

  tearDownAll(() async => Supabase.instance.dispose());

  testWidgets(
    'event link scopes attendance, search, details and offline roster',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1250, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: const KaisaAttendanceScannerPage(initialEventId: 'second'),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Harbor cleanup'),
        findsOneWidget,
        reason: [
          requests,
          ...tester
              .widgetList<Text>(find.byType(Text))
              .map((text) => text.data),
          ...tester
              .widgetList<SelectableText>(find.byType(SelectableText))
              .map((text) => text.data),
        ].join(' | '),
      );
      expect(find.text('Test Resident'), findsOneWidget);
      expect(find.text('Attendance time'), findsOneWidget);
      expect(requests, contains(('kaisa_scanner_attendance', 'second')));

      await tester.enterText(find.byType(TextField), 'fixture@');
      await tester.pumpAndSettle();
      expect(find.text('Test Resident'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'unknown');
      await tester.pumpAndSettle();
      expect(find.text('No attendees match your search.'), findsOneWidget);
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Test Resident'));
      await tester.pumpAndSettle();
      expect(find.text('Attendee details'), findsOneWidget);
      expect(find.text('fixture@example.invalid'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      final download = find.text('Download offline roster');
      await tester.ensureVisible(download);
      await tester.tap(download);
      await tester.pumpAndSettle();
      expect(requests, contains(('kaisa_offline_roster', 'second')));
      expect(find.text('Refresh offline roster'), findsOneWidget);

      final start = find.text('Start camera');
      await tester.ensureVisible(start);
      await tester.tap(start);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Close scanner'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Close scanner'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
