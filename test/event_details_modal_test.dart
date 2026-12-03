import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:kaisa_application/core/theme/app_theme.dart';
import 'package:kaisa_application/features/resident/events/event_details_modal.dart';
import 'package:kaisa_application/features/resident/events/kaisa_events_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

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
    expect(find.text('4.5 / 5 · 2 sample ratings'), findsOneWidget);
    expect(find.byIcon(Icons.star_rounded), findsNWidgets(4));
    expect(find.byIcon(Icons.star_half_rounded), findsOneWidget);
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
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Close event details'));
    await tester.pumpAndSettle();
    expect(find.byType(EventDetailsModal), findsNothing);
  });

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
