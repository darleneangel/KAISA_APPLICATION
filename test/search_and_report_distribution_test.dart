import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/core/search/search_query.dart';
import 'package:kaisa_application/features/lgu_admin/community_affairs/community_report_visuals.dart';

void main() {
  test(
    'search ignores case and extra spaces and matches partial words across fields',
    () {
      final query = SearchQuery('  CaRi   WELL  ');
      expect(query.text, 'CaRi WELL');
      expect(query.matches(['Wellness Fair', 'Caridad']), isTrue);
      expect(query.matches(['Coastal Cleanup', null, 'Caridad']), isFalse);
      expect(SearchQuery(' \t ').matches([]), isTrue);
    },
  );

  testWidgets('distribution has legible legends at narrow and wide widths', (
    tester,
  ) async {
    for (final width in [280.0, 700.0]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            brightness: width < 400 ? Brightness.dark : Brightness.light,
          ),
          home: Center(
            child: SizedBox(
              width: width,
              child: const ReportDistribution(
                counts: [
                  (label: 'Coastal Environment', count: 3),
                  (label: 'Community Health', count: 1),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Coastal Environment'), findsOneWidget);
      expect(find.textContaining('75.0%'), findsOneWidget);
      expect(find.textContaining('25.0%'), findsOneWidget);
    }
    await tester.pumpWidget(
      const MaterialApp(
        home: ReportDistribution(counts: [(label: 'Environment', count: 0)]),
      ),
    );
    expect(find.text('No records in this scope.'), findsOneWidget);
  });
}
