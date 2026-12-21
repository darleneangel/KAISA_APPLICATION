import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/core/widgets/chart_details_dialog.dart';
import 'package:kaisa_application/features/lgu_admin/community_affairs/community_report_visuals.dart';

void main() {
  testWidgets('legend opens the exact selected count and denominator', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 350,
              child: ReportDistribution(
                counts: [
                  (label: 'Environment', count: 3),
                  (label: 'Health', count: 1),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Environment'));
    await tester.pumpAndSettle();
    expect(find.text('3 records'), findsOneWidget);
    expect(find.text('75.0%'), findsOneWidget);
    await tester.tap(find.byTooltip('Close chart details'));
    await tester.pumpAndSettle();
    expect(find.byType(ChartDetailsDialog), findsNothing);
  });

  testWidgets('compact dark dialog paginates without changing the total', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: ChartDetailsDialog(
            title: 'Verified Attendance',
            subtitle: 'Scoped event totals',
            rows: [
              for (var i = 1; i <= 11; i++)
                (title: 'Event $i', value: '$i', subtitle: null),
            ],
            result: '66 attendance records',
            icon: Icons.event_available_outlined,
          ),
        ),
      ),
    );
    expect(find.text('66 attendance records'), findsOneWidget);
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.text('Event 11'), findsOneWidget);
    expect(find.text('66 attendance records'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
