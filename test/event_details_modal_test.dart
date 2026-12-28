import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:kaisa_application/core/theme/app_theme.dart';
import 'package:kaisa_application/features/resident/events/event_details_modal.dart';
import 'package:kaisa_application/features/resident/events/kaisa_events_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  test(
    'held and cancelled registrations retain history but cannot register',
    () {
      KaisaEvent event(String status) => KaisaEvent.fromJson({
        'id': 'cleanup',
        'starts_at': '2099-01-01T01:00:00Z',
        'ends_at': '2099-01-01T03:00:00Z',
        'capacity': 10,
        'registered_count': 1,
        'my_status': 'registered',
        'event_status': status,
      });
      for (final status in ['on_hold', 'cancelled']) {
        expect(event(status).isRegistered, isTrue);
        expect(event(status).isRegistrationOpen, isFalse);
        expect(
          event(status).statusLabel,
          status == 'on_hold' ? 'On Hold' : 'Cancelled',
        );
      }
      expect(event('published').isRegistrationOpen, isTrue);
    },
  );

  test('extra registration requirements are explicit and single line', () {
    expect(eventRegistrationRequirement('Bring water and a valid ID.'), isNull);
    expect(
      eventRegistrationRequirement(
        'Registration requirements: \nGoals: Help out',
      ),
      isNull,
    );
    expect(
      eventRegistrationRequirement(
        'Goals: Help out\nRegistration requirements: Present a valid ID.\nImportant instructions: Arrive early.',
      ),
      'Present a valid ID.',
    );
  });

  test('maps database-backed event details and registration forms', () {
    final event = KaisaEvent.fromJson({
      'id': 'event-1',
      'title': 'Community cleanup',
      'organization_name': 'Cavite Volunteers',
      'category': 'Environment',
      'description': 'Join the cleanup.',
      'objectives': 'Improve the shoreline.',
      'assembly_venue': 'North gate',
      'location': 'Samonte Park',
      'starts_at': '2027-02-01T01:00:00Z',
      'ends_at': '2027-02-01T03:00:00Z',
      'capacity': 40,
      'registered_count': 3,
      'my_status': null,
      'audience': 'Members only',
      'registration_mode': 'instant',
      'registration_opens_at': '2027-01-20T01:00:00Z',
      'registration_closes_at': '2027-02-01T01:00:00Z',
      'registration_form': [
        {
          'id': 'participant_name',
          'label': 'Full name',
          'type': 'short_text',
          'required': true,
        },
      ],
      'cover_image_path': 'organization/event.jpg',
    });

    expect(event.objectives, 'Improve the shoreline.');
    expect(event.assemblyVenue, 'North gate');
    expect(event.audience, 'Members only');
    expect(event.registrationForm.single['label'], 'Full name');
    expect(event.coverImagePath, 'organization/event.jpg');
  });

  testWidgets('shows the briefing, top feedback, report form and close button', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 1280);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    var organizerOpened = false;
    var reportCalls = 0;
    final pendingReport = Completer<PrivateReportSubmission>();
    final event = KaisaEvent(
      id: 'd32111fd-8580-48bc-9ab6-c7f4afb96301',
      title: '[TEST] Cavite volunteer day',
      organization: 'Community volunteers',
      category: 'Environment',
      description: 'Join a shoreline cleanup.',
      location: 'Samonte Park',
      objectives: 'Clear the shoreline',
      assemblyVenue: 'North gate',
      audience: 'Members only',
      registrationForm: const [
        {
          'id': 'participant_name',
          'label': 'Full name',
          'type': 'short_text',
          'required': true,
        },
      ],
      startsAt: DateTime.utc(2026, 12, 3, 1),
      endsAt: DateTime.utc(2026, 12, 3, 3),
      capacity: 40,
      registeredCount: 3,
      registrationStatus: null,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => Dialog(
                  child: SizedBox(
                    width: 1000,
                    height: 1100,
                    child: EventDetailsModal(
                      title: event.title,
                      coverAsset: null,
                      event: event,
                      loadReportStatus: (_) async =>
                          PrivateReportStatus.eligible,
                      submitReport: (eventId, category, explanation) {
                        expect(eventId, event.id);
                        expect(category, 'Safety concerns');
                        expect(explanation, 'The venue was unsafe.');
                        reportCalls++;
                        return pendingReport.future;
                      },
                      openOrganizer: () => organizerOpened = true,
                      info: const {
                        'instructions':
                            'Assembly venue: North gate\n'
                            'Goals: Clear the shoreline\n'
                            'Intended participants: Local volunteers\n'
                            'Required attire or items to bring: Gloves and boots\n'
                            'Important instructions: Arrive early\n'
                            'Registration requirements: Bring a valid ID\n'
                            'Attendance requirements: Check in at arrival\n'
                            'Sample ratings: 5, 4',
                      },
                      feedback: const [],
                      loading: false,
                      error: null,
                      retry: () {},
                      registrationLabel: 'Register',
                      register: null,
                    ),
                  ),
                ),
              ),
              child: const Text('Open event'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open event'));
    await tester.pumpAndSettle();

    final feedback = find.text('Event ratings & verified participant feedback');
    final description = find.text('Event description & Bayanihan objectives');
    expect(
      tester.getTopLeft(feedback).dy,
      lessThan(tester.getTopLeft(description).dy),
    );
    expect(find.text('No verified feedback yet.'), findsOneWidget);
    expect(find.textContaining('sample ratings'), findsNothing);
    expect(find.byIcon(Icons.star_rounded), findsNothing);
    expect(find.byIcon(Icons.star_half_rounded), findsNothing);
    await tester.tap(find.text(event.organization));
    expect(organizerOpened, isTrue);
    expect(find.text('North gate'), findsOneWidget);
    expect(find.text('Clear the shoreline'), findsOneWidget);
    expect(find.text('• Full name (required)'), findsOneWidget);
    expect(
      find.text('Required registration form · 1 question(s)'),
      findsOneWidget,
    );
    expect(
      find.text('Registration is limited to approved organization members.'),
      findsOneWidget,
    );
    expect(find.text('Local volunteers'), findsOneWidget);
    expect(find.text('Gloves and boots'), findsOneWidget);
    expect(find.text('Arrive early'), findsOneWidget);
    expect(
      find.text('Registration requirements\nBring a valid ID'),
      findsOneWidget,
    );
    expect(
      find.text('Attendance requirements\nCheck in at arrival'),
      findsOneWidget,
    );

    await tester.ensureVisible(find.text('Submit private report'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Submit private report'));
    await tester.pumpAndSettle();
    expect(find.text('Report category'), findsOneWidget);
    expect(find.text('Explanation'), findsOneWidget);
    await tester.tap(find.text('File private report'));
    await tester.pumpAndSettle();
    expect(
      find.text('Choose a category and enter at least 10 characters.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Report category'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Safety concerns').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'The venue was unsafe.');
    final submit = tester
        .widget<FilledButton>(
          find.widgetWithText(FilledButton, 'File private report'),
        )
        .onPressed!;
    submit();
    submit();
    await tester.pumpAndSettle();
    expect(reportCalls, 1);
    pendingReport.complete(PrivateReportSubmission.submitted);
    await tester.pumpAndSettle();
    expect(
      find.text('Your report was submitted for private review.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    final reported = find.widgetWithText(
      OutlinedButton,
      'Event already reported.',
    );
    expect(tester.widget<OutlinedButton>(reported).onPressed, isNull);
    await tester.tap(find.byTooltip('Close event details'));
    await tester.pumpAndSettle();
    expect(find.byType(EventDetailsModal), findsNothing);
  });

  for (final status in [
    PrivateReportStatus.alreadyReported,
    PrivateReportStatus.ineligible,
    PrivateReportStatus.eligible,
  ]) {
    testWidgets('handles report status and stale eligibility: $status', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1280, 1280));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final event = KaisaEvent.fromJson({
        'id': 'event-1',
        'title': 'Community cleanup',
        'starts_at': '2027-02-01T01:00:00Z',
        'ends_at': '2027-02-01T03:00:00Z',
        'capacity': 30,
        'registered_count': 0,
      });
      await tester.pumpWidget(
        MaterialApp(
          home: EventDetailsModal(
            title: event.title,
            coverAsset: null,
            event: event,
            info: const {},
            feedback: null,
            loading: false,
            error: null,
            retry: () {},
            registrationLabel: 'Register',
            register: null,
            loadReportStatus: (_) async => status,
            submitReport: (_, _, _) async =>
                PrivateReportSubmission.alreadyReported,
          ),
        ),
      );
      await tester.pumpAndSettle();

      if (status == PrivateReportStatus.alreadyReported) {
        final button = find.widgetWithText(
          OutlinedButton,
          'Event already reported.',
        );
        expect(tester.widget<OutlinedButton>(button).onPressed, isNull);
      } else if (status == PrivateReportStatus.ineligible) {
        final button = find.widgetWithText(
          OutlinedButton,
          'Submit private report',
        );
        expect(tester.widget<OutlinedButton>(button).onPressed, isNull);
        expect(
          find.textContaining('Tier 2 verification is required'),
          findsOneWidget,
        );
      } else {
        await tester.tap(find.text('Submit private report'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Report category'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Other').last);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byType(TextField),
          'The resident reported this on another device.',
        );
        await tester.tap(find.text('File private report'));
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Event already reported.'),
          ),
          findsOneWidget,
        );
        expect(find.text('File private report'), findsNothing);
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
        final button = find.widgetWithText(
          OutlinedButton,
          'Event already reported.',
        );
        expect(tester.widget<OutlinedButton>(button).onPressed, isNull);
      }
    });
  }

  testWidgets('organization name and icon stay legible in dark mode', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1100);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final event = KaisaEvent(
      id: 'event-1',
      title: 'Community cleanup',
      organization: 'Cavite Volunteers',
      category: 'Environment',
      description: 'Clean up the park.',
      location: 'Samonte Park',
      startsAt: DateTime(2026, 12, 4, 9),
      endsAt: DateTime(2026, 12, 4, 11),
      capacity: 30,
      registeredCount: 12,
      registrationStatus: null,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: EventDetailsModal(
          title: event.title,
          coverAsset: null,
          event: event,
          info: const {},
          feedback: const [],
          loading: false,
          error: null,
          retry: () {},
          registrationLabel: 'Register',
          register: null,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final onSurface = AppTheme.darkTheme.colorScheme.onSurface;
    expect(
      tester.widget<Text>(find.text(event.organization)).style!.color,
      onSurface,
    );
    expect(
      tester.widget<Icon>(find.byIcon(Icons.groups_outlined)).color,
      onSurface,
    );
  });
}
