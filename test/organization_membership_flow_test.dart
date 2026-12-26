import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:kaisa_application/features/organization_admin/members/organization_members_page.dart';
import 'package:kaisa_application/features/resident/organizations/my_organizations_page.dart';
import 'package:kaisa_application/features/resident/organizations/organization_details_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const organization = 'organization-1';
  const membership = 'membership-1';
  const intake = 'intake-1';
  const requestedForm = 'https://forms.gle/fictionalForm';
  const residentPath = '/resident/organization';
  const adminPath = '/organization-admin/members';
  String? status;
  String? statement;
  String? formUrl;
  bool formConfirmed = false;
  bool intakeEnabled = true;
  String? documentLabel;
  bool documentUploaded = false;
  Map<String, dynamic>? joinParams;
  final extraOrganizations = <Map<String, dynamic>>[];

  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://kaisa-test.invalid',
      anonKey: 'test-key',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) async {
        if (request.url.path.startsWith('/storage/v1/object/')) {
          expect(status, 'pending');
          expect(
            request.url.path,
            '/storage/v1/object/kaisa-membership-documents/$intake/supporting-document.pdf',
          );
          documentUploaded = true;
          return http.Response(
            '{"Key":"kaisa-membership-documents/$intake/supporting-document.pdf"}',
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        final function = request.url.pathSegments.last;
        final params = request.body.isEmpty
            ? null
            : jsonDecode(request.body) as Map<String, dynamic>?;
        final Object? result;
        var responseStatus = 200;
        switch (function) {
          case 'kaisa_organizations_catalog':
            result = [
              {
                'id': organization,
                'name': 'Test Civic Group',
                'category': 'Community',
                'my_status': status,
                'my_role': status == 'approved' ? 'Member' : null,
              },
              ...extraOrganizations,
            ];
          case 'kaisa_is_tier2':
            result = true;
          case 'kaisa_org_membership_requirements':
            if (intakeEnabled) {
              result = [
                if (documentLabel != null)
                  {'file_required': true, 'document_label': documentLabel},
              ];
            } else {
              responseStatus = 404;
              result = {
                'code': 'PGRST205',
                'message': 'Could not find the membership requirements table',
                'details': null,
                'hint': null,
              };
            }
          case 'kaisa_resident_organization_feedback':
            result = <String, dynamic>{};
          case 'kaisa_join_organization':
            expect(params?['p_organization_id'], organization);
            joinParams = params;
            statement = params?['p_statement'] as String?;
            status = 'pending';
            result = null;
          case 'kaisa_resident_membership_intake':
            result = status == 'pending'
                ? {
                    'intake_id': intake,
                    'file_required': documentLabel != null,
                    'document_label': documentLabel,
                    'documents': [
                      if (documentUploaded) '$intake/supporting-document.pdf',
                    ],
                    'form_url': formUrl,
                    'form_confirmed': formConfirmed,
                  }
                : null;
          case 'kaisa_org_admin_set_membership_requirements':
            if (params?['p_membership_id'] == null) {
              expect(params?['p_organization_id'], organization);
              documentLabel = params?['p_file_required'] == true
                  ? (params?['p_document_label'] as String)
                  : null;
            } else {
              expect(params?['p_membership_id'], membership);
              expect(params?['p_intake_id'], intake);
              formUrl = params?['p_form_url'] as String;
              expect(formUrl, requestedForm);
            }
            result = null;
          case 'kaisa_confirm_membership_form':
            expect(params?['p_intake_id'], intake);
            expect(params?['p_form_url'], formUrl);
            formConfirmed = true;
            result = null;
          case 'kaisa_org_admin_memberships':
            result = [
              if (status != null)
                {
                  'id': membership,
                  'organization_id': organization,
                  'resident_id': 'resident-1',
                  'resident_name': 'Fictional Applicant',
                  'resident_email': 'applicant@example.invalid',
                  'requested_at': '2026-12-10T08:00:00Z',
                  'status': status,
                  'reviewed_at': status == 'approved'
                      ? '2026-12-12T08:00:00Z'
                      : null,
                },
            ];
          case 'kaisa_org_admin_membership_intake':
            result = [
              if (status != null)
                {
                  'membership_id': membership,
                  'intake_id': intake,
                  'statement': statement,
                  'tier2': true,
                  'barangay': 'Test Barangay',
                  'form_url': formUrl,
                  'form_confirmed': formConfirmed,
                  'file_required': documentLabel != null,
                  'document_label': documentLabel,
                  'documents': [
                    if (documentUploaded) '$intake/supporting-document.pdf',
                  ],
                },
            ];
          case 'kaisa_org_admin_review_membership':
            expect(params?['p_membership_id'], membership);
            expect(params?['p_organization_id'], organization);
            expect(params?['p_intake_id'], intake);
            expect(formConfirmed, isTrue);
            status = params?['p_decision'] as String;
            result = null;
          case 'kaisa_organization_profiles':
          case 'kaisa_organization_follows':
          case 'kaisa_org_announcements_list':
          case 'kaisa_events_catalog':
          case 'kaisa_resident_event_organizations':
          case 'kaisa_my_event_registrations':
            result = [];
          default:
            throw StateError('Unhandled test request $function');
        }
        return http.Response(
          jsonEncode(result),
          responseStatus,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
  });

  tearDownAll(() async => Supabase.instance.dispose());

  setUp(() {
    status = null;
    statement = null;
    formUrl = null;
    formConfirmed = false;
    intakeEnabled = true;
    documentLabel = null;
    documentUploaded = false;
    joinParams = null;
    extraOrganizations.clear();
  });

  testWidgets('memberships and join requests stay separate after refresh', (
    tester,
  ) async {
    status = 'pending';
    extraOrganizations.addAll([
      {
        'id': 'approved',
        'name': 'Approved Organization',
        'my_status': 'approved',
        'my_role': 'Officer',
      },
      {
        'id': 'declined',
        'name': 'Declined Organization',
        'my_status': 'rejected',
      },
      {'id': 'other', 'name': 'Unrelated Organization'},
    ]);
    await tester.pumpWidget(const MaterialApp(home: MyOrganizationsPage()));
    await tester.pumpAndSettle();

    expect(find.text('Approved Organization'), findsOneWidget);
    expect(find.text('Test Civic Group'), findsNothing);
    expect(find.text('Declined Organization'), findsNothing);

    await tester.tap(find.text('Join Requests'));
    await tester.pumpAndSettle();
    expect(find.text('Approved Organization'), findsNothing);
    expect(find.text('Test Civic Group'), findsOneWidget);
    expect(find.text('Declined Organization'), findsOneWidget);
    expect(find.text('Unrelated Organization'), findsNothing);

    await tester.tap(find.text('Pending'));
    await tester.pumpAndSettle();
    expect(find.text('Declined Organization'), findsNothing);
    status = 'approved';
    await tester.tap(find.byTooltip('Refresh memberships'));
    await tester.pumpAndSettle();
    expect(find.text('No matching join requests'), findsOneWidget);

    await tester.tap(find.text('Memberships'));
    await tester.pumpAndSettle();
    expect(find.text('Test Civic Group'), findsOneWidget);
    expect(find.text('Approved Organization'), findsOneWidget);
  });

  testWidgets(
    'resident join enters the admin queue and approval updates the resident',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final router = GoRouter(
        initialLocation: adminPath,
        routes: [
          GoRoute(
            path: residentPath,
            builder: (_, _) => const OrganizationDetailsPage(
              organizationId: organization,
              name: '',
              category: '',
              description: '',
              members: 0,
            ),
          ),
          GoRoute(
            path: adminPath,
            builder: (_, _) => const Scaffold(
              body: OrganizationMembersPage(organizationId: organization),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      final oldPicker = FilePickerPlatform.instance;
      FilePickerPlatform.instance = _FixturePicker();
      addTearDown(() => FilePickerPlatform.instance = oldPicker);
      await tester.tap(find.text('Requirements / Google Form'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Require additional items'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Require a supporting file'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Required document name'),
        'Barangay clearance',
      );
      await tester.tap(find.text('Save requirements'));
      await tester.pumpAndSettle();
      expect(documentLabel, 'Barangay clearance');

      router.go(residentPath);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Request to join'));
      await tester.pumpAndSettle();
      expect(
        find.text('Required document: Barangay clearance'),
        findsOneWidget,
      );
      final submit = find.widgetWithText(FilledButton, 'Submit request');
      expect(tester.widget<FilledButton>(submit).onPressed, isNull);
      await tester.tap(find.text('Choose document'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).first,
        'I can help organize the next cleanup.',
      );
      await tester.tap(find.text('Submit request'));
      await tester.pumpAndSettle();
      expect(documentUploaded, isTrue);
      expect(find.text('Membership request pending'), findsOneWidget);

      router.go(adminPath);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Review request'));
      await tester.pumpAndSettle();
      expect(find.text('Review Membership Request'), findsOneWidget);
      expect(
        find.text('I can help organize the next cleanup.'),
        findsOneWidget,
      );

      tester.view.physicalSize = const Size(390, 760);
      await tester.pumpAndSettle();
      final followUp = find.text('Request additional files or form');
      await tester.ensureVisible(followUp);
      await tester.pumpAndSettle();
      await tester.tap(followUp);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Include a Google Form'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Google Forms link'),
        requestedForm,
      );
      await tester.tap(find.text('Send to applicant'));
      await tester.pumpAndSettle();
      expect(formUrl, requestedForm);

      router.go(residentPath);
      await tester.pumpAndSettle();
      final confirmForm = find.text('I submitted the form');
      await tester.ensureVisible(confirmForm);
      await tester.pumpAndSettle();
      await tester.tap(confirmForm);
      await tester.pumpAndSettle();
      expect(find.text('Form marked submitted'), findsOneWidget);

      router.go(adminPath);
      await tester.pumpAndSettle();
      final review = find.text('Review request');
      await tester.ensureVisible(review);
      await tester.pumpAndSettle();
      await tester.tap(review);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Approve membership'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<String>).last);
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('R01').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm approval'));
      await tester.pumpAndSettle();
      expect(find.text('Requests (0)'), findsOneWidget);

      router.go(residentPath);
      await tester.pumpAndSettle();
      expect(find.text('Member'), findsOneWidget);
      expect(find.text('Membership request pending'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final deployed in [true, false]) {
    testWidgets(
      'submits immediately with no requirements (schema deployed: $deployed)',
      (tester) async {
        intakeEnabled = deployed;
        await tester.pumpWidget(
          const MaterialApp(
            home: OrganizationDetailsPage(
              organizationId: organization,
              name: '',
              category: '',
              description: '',
              members: 0,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Request to join'));
        await tester.pumpAndSettle();

        expect(find.text('Application statement (optional)'), findsNothing);
        expect(find.text('Submit request'), findsNothing);

        expect(joinParams, {'p_organization_id': organization});
        expect(find.text('Membership request pending'), findsOneWidget);
      },
    );
  }
}

class _FixturePicker extends FilePickerPlatform {
  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => [_FixtureDocument()];
}

final class _FixtureDocument extends PlatformFile {
  final _data = Uint8List.fromList(
    ascii.encode('%PDF-1.7 fictional test file'),
  );
  @override
  String get name => 'fictional-clearance.pdf';
  @override
  Uri get uri => Uri(path: name);
  @override
  XFile get xFile => XFile.fromData(_data, name: name);
  @override
  int lengthSync() => _data.length;
  @override
  Future<int> length() async => _data.length;
  @override
  Future<Uint8List> readAsBytes() async => _data;
  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(_data);
}
