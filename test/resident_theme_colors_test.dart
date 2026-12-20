import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:kaisa_application/core/theme/app_theme.dart';
import 'package:kaisa_application/features/resident/announcements/resident_announcements_service.dart';
import 'package:kaisa_application/features/resident/announcements/resident_official_announcements_page.dart';
import 'package:kaisa_application/features/resident/events/kaisa_event_widgets.dart';
import 'package:kaisa_application/features/resident/events/kaisa_events_repository.dart';
import 'package:kaisa_application/features/resident/search/kaisa_search_page.dart';
import 'package:kaisa_application/features/resident/widgets/kaisa_resident_design.dart';
import 'package:kaisa_application/features/resident/widgets/kaisa_ui.dart';
import 'package:kaisa_application/features/resident/organizations/kaisa_organization_widgets.dart';
import 'package:kaisa_application/features/resident/organizations/kaisa_organizations_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  for (final width in [320.0, 1280.0]) {
    testWidgets('Resident search follows the active theme at width $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      for (final theme in [AppTheme.lightTheme, AppTheme.darkTheme]) {
        await tester.pumpWidget(
          MaterialApp(theme: theme, home: const KaisaSearchPage()),
        );
        await tester.pumpAndSettle();

        final search = tester.widget<TextField>(find.byType(TextField));
        final page = tester.widget<Scaffold>(find.byType(Scaffold));
        expect(search.decoration?.fillColor, theme.colorScheme.surface);
        expect(page.backgroundColor, theme.scaffoldBackgroundColor);
        expect(tester.takeException(), isNull);
      }
    });
  }

  testWidgets('official announcement and its dialog use dark surfaces', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 600);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final dark = AppTheme.darkTheme;
    final published = DateTime.utc(2026, 12, 4);
    final announcement = ResidentOfficialAnnouncement(
      id: 'notice-1',
      title: 'Community center hours',
      body: 'The community center will open at 9 AM.',
      category: 'Community',
      priority: 'urgent',
      publishedAt: published,
      updatedAt: published,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: dark,
        home: Scaffold(
          body: OfficialAnnouncementCard(announcement: announcement),
        ),
      ),
    );

    final surface = find.descendant(
      of: find.byType(OfficialAnnouncementCard),
      matching: find.byType(Material),
    );
    expect(tester.widget<Material>(surface).color, dark.colorScheme.surface);
    expect(
      tester.widget<Text>(find.text('URGENT')).style?.color,
      dark.colorScheme.onErrorContainer,
    );

    await tester.tap(find.text(announcement.title));
    await tester.pumpAndSettle();
    final dialog = tester.element(find.byType(AlertDialog));
    expect(
      Theme.of(dialog).dialogTheme.backgroundColor,
      dark.colorScheme.surface,
    );
    expect(
      find.widgetWithText(SelectableText, announcement.body),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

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
