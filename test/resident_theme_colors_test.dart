import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:kaisa_application/core/theme/app_theme.dart';
import 'package:kaisa_application/features/resident/events/kaisa_event_widgets.dart';
import 'package:kaisa_application/features/resident/events/kaisa_events_repository.dart';
import 'package:kaisa_application/features/resident/widgets/kaisa_resident_design.dart';
import 'package:kaisa_application/features/resident/widgets/kaisa_ui.dart';
import 'package:kaisa_application/features/resident/organizations/kaisa_organization_widgets.dart';
import 'package:kaisa_application/features/resident/organizations/kaisa_organizations_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  for (final isDark in [false, true]) {
    testWidgets(
      'resident cards, text and icons follow ${isDark ? 'dark' : 'light'} mode',
      (tester) async {
        final theme = isDark ? AppTheme.darkTheme : AppTheme.lightTheme;
        final event = KaisaEvent(
          id: 'event-1',
          title: 'Community cleanup',
          organization: 'KAISA',
          category: 'Community',
          description: 'Clean up the park.',
          location: 'Samonte Park',
          startsAt: DateTime(2026, 12, 4, 9),
          endsAt: DateTime(2026, 12, 4, 11),
          capacity: 30,
          registeredCount: 12,
          registrationStatus: null,
        );
        final organization = KaisaOrganization(
          id: 'organization-1',
          name: 'Cavite Volunteers',
          category: 'Environment',
          description: 'Community-led environmental programs.',
          mission: 'Build a cleaner city.',
          location: 'Cavite City',
          contactEmail: 'hello@example.com',
          memberCount: 30,
        );
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(800, 900);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: Column(
                children: [
                  KaisaResidentCard(child: Text('Card body')),
                  KaisaResidentSectionHeading(
                    title: 'Section',
                    subtitle: 'Details',
                  ),
                  KaisaTile(
                    title: 'Navigation item',
                    subtitle: 'Description',
                    icon: Icons.home_outlined,
                    onTap: _noop,
                  ),
                  KaisaOrganizationCard(org: organization, onTap: _noop),
                  KaisaEventCard(event: event, onTap: _noop),
                  const Icon(Icons.info_outline),
                ],
              ),
            ),
          ),
        );

        final scheme = theme.colorScheme;
        final card = tester.widget<Container>(
          find
              .ancestor(
                of: find.text('Card body'),
                matching: find.byType(Container),
              )
              .first,
        );
        expect((card.decoration! as BoxDecoration).color, scheme.surface);
        expect(
          tester.widget<Text>(find.text('Section')).style!.color,
          scheme.onSurface,
        );
        expect(
          IconTheme.of(tester.element(find.byIcon(Icons.info_outline))).color,
          scheme.onSurface,
        );
        expect(
          tester.widget<Icon>(find.byIcon(Icons.home_outlined)).color,
          scheme.onSecondaryContainer,
        );
        expect(
          tester.widget<Text>(find.text(event.title)).style!.color,
          scheme.onSurface,
        );
        expect(
          tester.widget<Icon>(find.byIcon(Icons.schedule_outlined)).color,
          scheme.primary,
        );
        expect(
          tester.widget<Text>(find.text(organization.name)).style!.color,
          scheme.onSurface,
        );
      },
    );
  }
}

void _noop() {}
