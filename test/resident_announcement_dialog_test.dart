import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/features/resident/announcements/resident_announcements_service.dart';
import 'package:kaisa_application/features/resident/announcements/resident_official_announcements_page.dart';

void main() {
  for (final width in [1200.0, 360.0]) {
    testWidgets('announcement opens and closes at $width', (tester) async {
      await tester.binding.setSurfaceSize(Size(width, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final message = List.filled(
        28,
        'The city will provide updates at the civic center.',
      ).join('\n\n');
      await tester.pumpWidget(
        MaterialApp(
          theme: width < 600 ? ThemeData.dark() : ThemeData.light(),
          home: Scaffold(
            body: OfficialAnnouncementCard(
              announcement: ResidentOfficialAnnouncement(
                id: 'notice',
                title: 'Cavite City advisory',
                body: message,
                category: 'Public advisory',
                priority: 'urgent',
                publishedAt: DateTime.utc(2026, 12, 22, 1),
                updatedAt: DateTime.utc(2026, 12, 22, 2),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Cavite City advisory'));
      await tester.pumpAndSettle();
      final dialog = find.byType(Dialog);
      expect(
        tester
            .getSize(find.byKey(const ValueKey('announcement-details-content')))
            .width,
        width < 600 ? lessThan(width) : greaterThan(750),
      );
      expect(find.textContaining('Published'), findsOneWidget);
      expect(find.textContaining('Updated'), findsOneWidget);
      expect(
        tester.widget<SelectableText>(find.byType(SelectableText)).data,
        message,
      );
      await tester.tap(find.byTooltip('Close announcement'));
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
