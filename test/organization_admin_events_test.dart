import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kaisa_application/features/organization_admin/events/kaisa_org_events_management_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime.now();
  final date = DateTime(now.year, now.month, now.day + 3, 9);
  final end = date.add(const Duration(hours: 2));
  const organization = 'test-organization';
  var venueAvailable = true;
  var isAdmin = true;
  var extraEvents = false;
  var held = false;
  var cancelled = false;
  Map<String, dynamic>? cancellation;
  final responses = <String>[];
  Map<String, dynamic>? savedDraft;
  final published = <String>[];
  final rosterRequests = <String>[];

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
        final rpc = request.url.pathSegments.last;
        final params = jsonDecode(request.body) as Map<String, dynamic>;
        if (rpc != 'kaisa_event_decision') {
          expect(params['p_organization_id'], organization);
        }
        final Object? response;
        switch (rpc) {
          case 'kaisa_admin_venue_available':
            response = venueAvailable;
          case 'kaisa_admin_is_allowed':
            response = isAdmin;
          case 'kaisa_admin_event_schedule_v2':
            response = [
              {
                'event_id': 'cleanup',
                'title': 'Harbor Cleanup',
                'category': 'Environment',
                'starts_at': date.toUtc().toIso8601String(),
                'ends_at': end.toUtc().toIso8601String(),
                'location': 'Cavite City Shoreline',
                'capacity': 25,
                'registered': 12,
                'present': 0,
                'status': cancelled ? 'cancelled' : held ? 'on_hold' : 'published',
                if (cancelled) 'cancellation_reason': 'Policy non-compliance',
                if (cancelled) 'cancellation': cancellation,
                if (held)
                  'warning': {
                    'reason': 'Incomplete requirements',
                    'corrective_action': 'Submit the permit.',
                    'deadline': '2099-01-01',
                    'acknowledged': responses.contains('acknowledge'),
                    'requested': responses.contains('request_review'),
                  },
                'registration_mode': 'instant',
                'attendance_tracking': true,
                'contact_phone': '09171234567',
                'bayanihan_hours': 2.0,
              },
              if (extraEvents)
                for (final (id, title, hours) in [
                  ('health', 'Health Mission', 3),
                  ('workshop', 'Community Workshop', 6),
                ])
                  {
                    'event_id': id,
                    'title': title,
                    'starts_at': date
                        .add(Duration(hours: hours))
                        .toUtc()
                        .toIso8601String(),
                    'ends_at': end
                        .add(Duration(hours: hours))
                        .toUtc()
                        .toIso8601String(),
                    'status': 'published',
                  },
            ];
          case 'kaisa_event_decision':
            expect(params['p_event'], 'cleanup');
            expect(params['p_organization'], organization);
            responses.add(params['p_action'] as String);
            response = null;
          case 'kaisa_admin_event_registrations':
            expect(isAdmin, isTrue);
            rosterRequests.add(params['p_event_id'] as String);
            response = [
              {'name': 'Test Resident', 'status': 'registered', 'answers': {}},
            ];
          case 'kaisa_admin_save_event_v2':
            expect(isAdmin, isTrue);
            expect(params['p_event_id'], isNull);
            savedDraft = params['p_event'] as Map<String, dynamic>;
            response = 'new-event';
          case 'kaisa_admin_publish_event':
            expect(isAdmin, isTrue);
            published.add(params['p_event_id'] as String);
            response = null;
          default:
            throw StateError('Unexpected RPC $rpc');
        }
        return http.Response(
          jsonEncode(response),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
  });

  setUp(() {
    isAdmin = true;
    extraEvents = false;
    held = false;
    cancelled = false;
    cancellation = null;
    responses.clear();
    savedDraft = null;
    rosterRequests.clear();
    published.clear();
  });
  tearDownAll(() async => Supabase.instance.dispose());

  Future<void> mountPage(WidgetTester tester, Size size) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final router = GoRouter(
      initialLocation:
          '/events?organizationId=$organization&date=${date.toIso8601String().split('T').first}',
      routes: [
        GoRoute(
          path: '/events',
          builder: (_, _) => const Scaffold(
            body: KaisaOrgEventsManagementPage(reconcile: false),
          ),
        ),
        GoRoute(
          path: '/organization-admin/attendance',
          builder: (_, state) => Scaffold(
            body: Text('Scanner for ${state.uri.queryParameters['eventId']}'),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    expect(find.text('Total events'), findsOneWidget);
  }

  Future<void> tapText(
    WidgetTester tester,
    String text, {
    bool inDialog = false,
  }) async {
    final target = inDialog
        ? find.descendant(of: find.byType(Dialog), matching: find.text(text))
        : find.text(text);
    expect(
      target,
      findsOneWidget,
      reason: tester
          .widgetList<Text>(find.byType(Text))
          .map((text) => text.data)
          .join(' | '),
    );
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> tapDate(WidgetTester tester) async {
    final cell = find.byKey(ValueKey(DateUtils.dateOnly(date)));
    final visible = find
        .descendant(of: cell, matching: find.text('${date.day}'))
        .hitTestable();
    await tester.scrollUntilVisible(
      visible,
      140,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(visible);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'held event details acknowledge and request review without release',
    (tester) async {
      held = true;
      await mountPage(tester, const Size(1280, 920));
      Future<void> openDetails() async {
        await tapDate(tester);
        await tapText(tester, 'View day schedule');
        await tapText(tester, 'Details', inDialog: true);
      }

      await openDetails();
      final details = find.byType(Dialog).last;
      Finder inDetails(String text) =>
          find.descendant(of: details, matching: find.textContaining(text));
      expect(inDetails('Submit the permit.'), findsOneWidget);
      final dateLabel = MaterialLocalizations.of(tester.element(details))
          .formatMediumDate(DateTime.utc(2099, 1, 1));
      expect(inDetails('$dateLabel PHT'), findsOneWidget);
      expect(inDetails('Edit Event'), findsOneWidget);
      expect(find.text('Release Hold'), findsNothing);
      await tester.tap(inDetails('Acknowledge'));
      await tester.pumpAndSettle();
      await openDetails();
      expect(inDetails('Warning acknowledged'), findsOneWidget);
      await tester.tap(inDetails('Request Review'));
      await tester.pumpAndSettle();
      expect(responses, ['acknowledge', 'request_review']);
      expect(published, isEmpty);
    },
  );

  testWidgets('cancellation notice uses recorded LGU decision', (
    tester,
  ) async {
    cancelled = true;
    cancellation = {
      'source': 'lgu_operations',
      'reason': 'Policy non-compliance',
      'decided_at': '2026-12-28T10:02:00Z',
    };
    await mountPage(tester, const Size(1280, 920));
    await tapDate(tester);
    await tapText(tester, 'View day schedule');
    expect(find.text('Cancelled by LGU Operations'), findsWidgets);
    expect(find.textContaining('Reason: Policy non-compliance'), findsWidgets);
    await tapText(tester, 'Details', inDialog: true);
    expect(find.text('Cancelled by LGU Operations'), findsWidgets);
  });

  testWidgets('legacy cancellation does not infer an administrator', (
    tester,
  ) async {
    cancelled = true;
    await mountPage(tester, const Size(1280, 920));
    await tapDate(tester);
    await tapText(tester, 'View day schedule');
    expect(find.text('Cancellation source not recorded'), findsWidgets);
    expect(find.text('Cancelled by LGU Operations'), findsNothing);
  });

  testWidgets('calendar opens the day schedule and scoped roster', (
    tester,
  ) async {
    await mountPage(tester, const Size(1280, 920));
    expect(find.textContaining('Event calendar'), findsOneWidget);
    expect(find.text('Event status & registration breakdown'), findsOneWidget);
    expect(find.text('Grid'), findsNothing);
    expect(find.text('Calendar'), findsNothing);
    final dayCell = find.byKey(ValueKey(DateUtils.dateOnly(date)));
    final dayNumber = find.descendant(
      of: dayCell,
      matching: find.text('${date.day}'),
    );
    final eventLabel = find.descendant(
      of: dayCell,
      matching: find.text('Harbor Cleanup'),
    );
    final cellOrigin = tester.getTopLeft(dayCell);
    final numberOrigin = tester.getTopLeft(dayNumber);
    final numberStyle = tester.widget<Text>(dayNumber).style!;
    expect(numberOrigin.dx - cellOrigin.dx, inInclusiveRange(4.0, 8.0));
    expect(numberOrigin.dy - cellOrigin.dy, inInclusiveRange(4.0, 8.0));
    expect(numberStyle.fontSize, 11);
    expect(numberStyle.fontFamily, 'Inter');
    expect(tester.getTopLeft(eventLabel).dy, greaterThan(numberOrigin.dy));
    await tapDate(tester);
    await tapText(tester, 'View day schedule');
    await tapText(tester, 'Details', inDialog: true);
    expect(find.text('About & objectives'), findsOneWidget);
    expect(rosterRequests, isEmpty);
    await tapText(tester, 'View roster', inDialog: true);
    expect(find.text('Test Resident'), findsOneWidget);
    expect(rosterRequests, ['cleanup']);
    await tapText(tester, 'Close');
    await tapDate(tester);
    await tapText(tester, 'View day schedule');
    await tapText(tester, 'QR scanner', inDialog: true);
    expect(find.text('Scanner for cleanup'), findsOneWidget);
  });

  testWidgets('tapping a date lists all three events in the popover', (
    tester,
  ) async {
    extraEvents = true;
    await mountPage(tester, const Size(1280, 920));
    await tapDate(tester);
    final popover = find
        .ancestor(
          of: find.byTooltip('Close date actions'),
          matching: find.byType(SingleChildScrollView),
        )
        .first;
    for (final text in [
      '3 scheduled events',
      'Harbor Cleanup',
      'Health Mission',
      'Community Workshop',
    ]) {
      expect(
        find.descendant(of: popover, matching: find.text(text)).hitTestable(),
        findsOneWidget,
      );
    }
  });

  testWidgets('calendar creation carries the date and question into publish', (
    tester,
  ) async {
    await mountPage(tester, const Size(1280, 920));
    await tapDate(tester);
    final shortDate = MaterialLocalizations.of(
      tester.element(find.byType(KaisaOrgEventsManagementPage)),
    ).formatShortMonthDay(date);
    await tapText(tester, 'Add event on $shortDate');

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Event title'),
      'New coastal activity',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Event description'),
      'An event description.',
    );
    await tester.enterText(
      find.widgetWithText(
        TextFormField,
        'Bayanihan objectives and community benefit',
      ),
      'Community benefit.',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Organizer contact number'),
      '09171234567',
    );
    await tester.tap(find.byType(DropdownButtonFormField<String>).last);
    await tester.pumpAndSettle();
    await tapText(tester, 'Community Service');
    await tapText(tester, 'Continue');
    expect(find.text('Bayanihan hours'), findsNothing);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Venue / meeting location'),
      'City Hall',
    );
    venueAvailable = false;
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.textContaining('already reserved'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Continue'))
          .onPressed,
      isNull,
    );
    expect(savedDraft, isNull);
    venueAvailable = true;
    await tapText(tester, 'Retry availability check');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tapText(tester, 'Continue');
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await tester.pumpAndSettle();
    await tapText(tester, 'Open to the public');
    await tester.tap(find.byType(DropdownButtonFormField<String>).last);
    await tester.pumpAndSettle();
    await tapText(tester, 'Online registration');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Registration capacity'),
      '30',
    );
    await tapText(tester, 'Add form question');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Question label'),
      'Which barangay are you from?',
    );
    await tapText(tester, 'Add question');
    expect(find.text('Which barangay are you from?'), findsOneWidget);
    await tapText(tester, 'Continue');
    await tapText(tester, 'Continue');
    await tapText(
      tester,
      'I confirm this event information is accurate and appropriate for the community.',
    );
    await tapText(tester, 'Publish event');

    expect(savedDraft?['starts_at'], date.toUtc().toIso8601String());
    expect(savedDraft?['capacity'], 30);
    expect(savedDraft?['contact_phone'], '09171234567');
    expect(savedDraft?['bayanihan_hours'], 0);
    final fields = savedDraft?['registration_form'] as List;
    expect(fields.single['label'], 'Which barangay are you from?');
    expect(fields.single['type'], 'short_text');
    expect(published, ['new-event']);
  });

  testWidgets('read-only mobile view omits admin actions', (tester) async {
    isAdmin = false;
    await mountPage(tester, const Size(390, 844));
    expect(find.text('Create event'), findsNothing);
    expect(find.text('View roster'), findsNothing);
    await tapDate(tester);
    expect(find.textContaining('Add event on'), findsNothing);
    await tapText(tester, 'View day schedule');
    await tapText(tester, 'Details', inDialog: true);
    expect(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.text('Harbor Cleanup'),
      ),
      findsOneWidget,
    );
    expect(find.text('Open QR scanner'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
