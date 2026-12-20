import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kaisa_application/core/theme/app_theme.dart';
import 'package:kaisa_application/features/organization_admin/invitations/kaisa_invite_staff_page.dart';
import 'package:kaisa_application/shared/organization/kaisa_my_staff_invitations_page.dart';
import 'package:kaisa_application/shared/organization/kaisa_organization_access.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const id = '8d5d92e8-495c-4593-bd4a-85f549f3b13e';
  const organization = 'example-organization';
  var status = 'pending';
  var invited = false;
  final responses = <bool>[];

  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://kaisa-test.invalid',
      publishableKey: 'test-key',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) async {
        final function = request.url.pathSegments.last;
        final params = jsonDecode(request.body) as Map<String, dynamic>?;
        final invitation = {
          'id': id,
          'organization_name': 'Cavite Volunteer Network',
          'role': 'Officer',
          'designation': 'Event Coordinator',
          'permissions': ['events.view'],
          'full_name': 'Fictional Resident',
          'status': status,
        };
        final Object? result;
        switch (function) {
          case 'kaisa_my_staff_invitations':
            result = [if (status == 'pending') invitation];
          case 'kaisa_org_respond_staff_invite':
            expect(params?['p_invitation_id'], id);
            final accept = params?['p_accept'] as bool;
            responses.add(accept);
            status = accept ? 'approved' : 'declined';
            result = status;
          case 'kaisa_org_admin_staff_workspace':
            result = {
              'staff': [
                {
                  'user_id': 'current-officer',
                  'full_name': 'Existing Officer',
                  'role': 'Officer',
                  'designation': 'Community Coordinator',
                  'permissions': ['events.view'],
                },
              ],
              'invitations': [if (invited) invitation],
              'audit': [],
            };
          case 'kaisa_org_staff_invitation_email_status':
            result = {if (invited) id: 'pending'};
          case 'kaisa_org_invite_search':
            result = [
              {
                'user_id': 'resident-fixture',
                'full_name': 'Fictional Resident',
              },
            ];
          case 'kaisa_org_admin_invite_staff':
            expect(params?['p_organization_id'], organization);
            expect(params?['p_user_id'], 'resident-fixture');
            expect(params?['p_role'], 'Officer');
            expect(params?['p_designation'], 'Event Coordinator');
            expect(params?['p_permissions'], ['events.view']);
            invited = true;
            result = id;
          default:
            throw StateError('Unexpected request: $function');
        }
        return http.Response(
          jsonEncode(result),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
  });

  setUp(() {
    status = 'pending';
    invited = false;
    responses.clear();
  });
  tearDownAll(() async => Supabase.instance.dispose());

  test(
    'staff invitation links preserve the selected invitation through sign-in',
    () async {
      final link = Uri.parse('${KaisaStaffInvitationLink.path}?invitation=$id');
      expect(KaisaStaffInvitationLink.invitationId(link), id);
      expect(
        KaisaStaffInvitationLink.invitationId(
          Uri.parse('https://external.invalid$link'),
        ),
        isNull,
      );
      expect(
        KaisaStaffInvitationLink.invitationId(
          Uri.parse('${KaisaStaffInvitationLink.path}?invitation=other'),
        ),
        isNull,
      );
      await KaisaStaffInvitationLink.rememberForSignIn(link.toString());
      expect(await KaisaStaffInvitationLink.pendingSignInDestination(), link);
      await KaisaStaffInvitationLink.rememberForSignIn(null);
      expect(await KaisaStaffInvitationLink.pendingSignInDestination(), isNull);
    },
  );

  for (final accept in [true, false]) {
    testWidgets(
      'linked invitation requires confirmation to ${accept ? 'accept' : 'decline'}',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 760);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          const MaterialApp(
            home: KaisaMyStaffInvitationsPage(invitationId: id),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Staff invitation'), findsOneWidget);
        await tester.tap(find.text(accept ? 'Accept' : 'Decline'));
        await tester.pumpAndSettle();
        expect(responses, isEmpty);
        expect(find.textContaining('Are you sure'), findsOneWidget);
        if (!accept) {
          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();
          expect(responses, isEmpty);
          await tester.tap(find.text('Cavite Volunteer Network'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Decline'));
          await tester.pumpAndSettle();
        }
        await tester.tap(
          find.text(accept ? 'Confirm acceptance' : 'Confirm decline'),
        );
        await tester.pumpAndSettle();
        expect(responses, [accept]);
        expect(
          find.textContaining(
            accept ? 'Invitation accepted.' : 'Invitation declined.',
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final width in [390.0, 1080.0]) {
    testWidgets('staff workspace controls follow the theme at width $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 850);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      for (final theme in [AppTheme.lightTheme, AppTheme.darkTheme]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: const Scaffold(
              body: KaisaInviteStaffPage(organizationId: organization),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Existing Officer'), findsOneWidget);
        final selected = tester
            .widgetList<ChoiceChip>(find.byType(ChoiceChip))
            .firstWhere((chip) => chip.selected);
        final colors = theme.colorScheme;
        final isDark = theme.brightness == Brightness.dark;
        expect(
          selected.selectedColor,
          isDark ? colors.primary : const Color(0xFF00492C),
        );
        expect(
          selected.labelStyle?.color,
          isDark ? colors.onPrimary : Colors.white,
        );
        expect(tester.takeException(), isNull);
      }
    });
  }

  testWidgets('admin sends an invitation and sees its queued email status', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1080, 850);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: KaisaInviteStaffPage(organizationId: organization),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Delegated capabilities'), findsOneWidget);
    expect(find.text('Existing Officer'), findsOneWidget);
    await tester.tap(find.text('All roles'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Administrator').last);
    await tester.pumpAndSettle();
    expect(find.text('Existing Officer'), findsNothing);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Role Presets'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, 'Use preset').first);
    await tester.pumpAndSettle();
    expect(find.text('1 of 5 capabilities selected'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Find a resident'),
      'Fictional Resident',
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(RadioListTile<String>, 'Fictional Resident'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send invitation'));
    await tester.pumpAndSettle();
    expect(invited, isTrue);
    await tester.tap(find.text('Invitations'));
    await tester.pumpAndSettle();
    expect(find.text('Email queued'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
