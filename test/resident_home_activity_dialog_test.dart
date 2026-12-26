import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/features/resident/home/resident_home_activity_dialog.dart';
import 'package:kaisa_application/features/resident/home/resident_home_data.dart';

void main() {
  for (final width in [1100.0, 360.0]) {
    testWidgets('shows styled chart results at width $width', (tester) async {
      await tester.binding.setSurfaceSize(Size(width, 740));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      String? opened;
      await tester.pumpWidget(
        MaterialApp(
          theme: width < 400 ? ThemeData.dark() : ThemeData.light(),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  opened = await showDialog<String>(
                    context: context,
                    builder: (_) => HomeActivityResultsDialog(
                      title: 'November Attendance',
                      kind: HomeActivityKind.attendance,
                      canView: () => true,
                      coverUrl: (_) => null,
                      load: () async => [
                        {
                          'event_id': 'event-1',
                          'credited_hours': 2,
                          'event': {
                            'title': 'Coastal cleanup',
                            'organization_name': 'Civic volunteers',
                            'starts_at': '2026-11-05T01:00:00Z',
                          },
                        },
                      ],
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('1 result'), findsOneWidget);
      expect(find.text('Coastal cleanup'), findsOneWidget);
      expect(find.text('November 5, 2026 9:00 AM PHT'), findsOneWidget);
      expect(find.text('Verified attendance'), findsOneWidget);
      expect(find.textContaining('Bayanihan hours'), findsNothing);
      expect(find.byTooltip('Close activity details'), findsOneWidget);
      await tester.tap(find.text('View Event Details'));
      await tester.pumpAndSettle();
      expect(opened, 'event-1');
      expect(tester.takeException(), isNull);
    });
  }
}
