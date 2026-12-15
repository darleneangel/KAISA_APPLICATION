import 'dart:convert';

// The generated codec lets the test intercept native saves without writing files.
// ignore: implementation_imports
import 'package:file_saver/src/messages.g.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kaisa_application/core/theme/app_theme.dart';
import 'package:kaisa_application/features/lgu_admin/community_affairs/resident_directory_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  var requests = 0;
  var denied = false;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    final claims = base64Url.encode(
      utf8.encode(
        jsonEncode({
          'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
        }),
      ),
    );
    await Supabase.initialize(
      url: 'https://kaisa-test.invalid',
      publishableKey: 'test-key',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) async {
        final Object data;
        var status = 200;
        if (request.url.path == '/auth/v1/token') {
          data = {
            'access_token': 'e30.$claims.test',
            'token_type': 'bearer',
            'refresh_token': 'test-refresh',
            'user': {'id': 'admin-fixture', 'aud': 'authenticated'},
          };
        } else {
          expect(
            request.url.path,
            '/rest/v1/rpc/kaisa_community_resident_directory',
          );
          requests++;
          if (denied) {
            status = 403;
            data = {'code': '42501', 'message': 'Fixture denial'};
          } else {
            data = [
              {
                'id': 'fixture-01',
                'name': 'Ada Resident',
                'email': 'ada@example.invalid',
                'barangay': 'Barangay 14',
                'tier': 2,
                'account': 'Active',
                'verification': 'No application',
                'profile_completed': true,
                'memberships': [
                  {
                    'name': 'Civic Group',
                    'role': 'Admin',
                    'status': 'published',
                  },
                  {
                    'name': 'Harbor Group',
                    'role': 'Member',
                    'status': 'published',
                  },
                ],
              },
              for (final name in ['Ben', 'Cam', 'Dee', 'Eli', 'Zoe'])
                {
                  'id': 'fixture-$name',
                  'name': '$name Resident',
                  'email': '$name@example.invalid',
                  'barangay': 'Barangay 7',
                  'tier': 1,
                  'profile_completed': name != 'Zoe',
                  'account': 'Email unconfirmed',
                  'verification': 'pending',
                  'memberships': [],
                },
            ];
          }
        }
        return http.Response(
          jsonEncode(data),
          status,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
    await Supabase.instance.client.auth.signInWithPassword(
      email: 'admin@example.invalid',
      password: 'mock-password',
    );
  });
  tearDownAll(() async => Supabase.instance.dispose());
  setUp(() {
    requests = 0;
    denied = false;
  });

  Future<void> mount(WidgetTester tester, Size size) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const Scaffold(body: ResidentDirectoryPage(reconcile: false)),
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

  testWidgets('loads, sorts, filters and exports the same resident set', (
    tester,
  ) async {
    String? csv;
    const channel = BasicMessageChannel<Object?>(
      'dev.flutter.pigeon.file_saver.FileSaverHostApi.saveAs',
      FileSaverHostApi.pigeonChannelCodec,
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockDecodedMessageHandler<Object?>(channel, (message) async {
      final save = (message as List).single as SaveRequest;
      csv = utf8.decode(save.bytes!);
      return ['saved.csv'];
    });
    addTearDown(
      () => messenger.setMockDecodedMessageHandler<Object?>(channel, null),
    );
    await mount(tester, const Size(1240, 920));
    expect(requests, 1);
    expect(find.text('Showing 1–5 of 6 matching accounts'), findsOneWidget);
    expect(find.text('ORGANIZATION AFFILIATIONS'), findsOneWidget);
    await tap(tester, find.text('Next'));
    expect(find.text('Zoe Resident'), findsOneWidget);
    expect(find.text('Showing 6–6 of 6 matching accounts'), findsOneWidget);

    await tap(tester, find.text('Name (A–Z)'));
    await tap(tester, find.text('Profile completion').hitTestable());
    final zoe = tester.getTopLeft(find.text('Zoe Resident'));
    final ada = tester.getTopLeft(find.text('Ada Resident'));
    expect(zoe.dy, lessThan(ada.dy));

    await tap(tester, find.text('Tier 2 (1)'));
    expect(find.text('Ada Resident'), findsOneWidget);
    expect(find.text('Zoe Resident'), findsNothing);
    await tap(tester, find.text('Export CSV'));
    expect(csv, contains('"Ada Resident","ada@example.invalid","Tier 2"'));
    expect(csv, isNot(contains('Zoe Resident')));
    expect(csv, isNot(contains('Barangay')));
    expect(csv, isNot(contains('fixture-01')));
  });

  testWidgets(
    'details use separate account, tier and identity fields on mobile',
    (tester) async {
      String? copied;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await mount(tester, const Size(390, 844));
      await tester.enterText(find.byType(TextField), 'fixture-01');
      await tester.pumpAndSettle();
      final row = find.text('Ada Resident').hitTestable();
      await tester.scrollUntilVisible(
        row,
        210,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tap(tester, row);
      final dialog = find.byType(Dialog);
      expect(
        find.descendant(of: dialog, matching: find.text('No application')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('Tier 2')),
        findsWidgets,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('Harbor Group')),
        findsOneWidget,
      );
      await tap(tester, find.byTooltip('Copy account ID'));
      expect(copied, 'fixture-01');
      await tap(tester, find.text('Close'));
      expect(dialog, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('refresh clears stale data when Supabase denies access', (
    tester,
  ) async {
    await mount(tester, const Size(1240, 920));
    expect(find.text('Ada Resident'), findsOneWidget);
    denied = true;
    await tap(tester, find.text('Refresh'));
    expect(find.text('Ada Resident'), findsNothing);
    expect(find.text('Retry'), findsOneWidget);
    denied = false;
    await tap(tester, find.text('Retry'));
    expect(requests, 3);
    expect(find.text('Ada Resident'), findsOneWidget);
  });
}
