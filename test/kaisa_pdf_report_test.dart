import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/core/services/kaisa_pdf_report.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Manila formatting preserves calendar dates and converts instants', () {
    expect(KaisaPdfReport.date('2026-12-20'), 'December 20, 2026');
    expect(
      KaisaPdfReport.date('2026-12-20T01:00:00Z', withTime: true),
      'December 20, 2026 9:00 AM',
    );
    expect(KaisaPdfReport.date('2026-12-19T16:00:00Z'), 'December 20, 2026');
  });

  test('renders single-page and multipage inspection samples', () async {
    final dir = Platform.environment['KAISA_PDF_INSPECTION_DIR'];
    final live = Platform.environment['KAISA_PDF_LIVE_METRICS'];
    final metrics = live == null
        ? <String, dynamic>{
            'registrations': 27,
            'check_ins': 4,
            'unique_attendees': 2,
          }
        : Map<String, dynamic>.from(jsonDecode(live) as Map);
    final single = await KaisaPdfReport.build(
      category: 'LGU Operations Administration',
      title: 'Participation Summary',
      scope: 'All available dates | All organizations',
      preparedBy: 'Operations Administrator',
      headings: const ['Metric', 'Recorded count'],
      rows: [
        ['Registration records', '${metrics['registrations']}'],
        ['Recorded check-ins', '${metrics['check_ins']}'],
        ['Unique attendees', '${metrics['unique_attendees']}'],
      ],
      summary: {
        'Registration records': '${metrics['registrations']}',
        'Recorded check-ins': '${metrics['check_ins']}',
        'Unique attendees': '${metrics['unique_attendees']}',
      },
    );
    final multi = await KaisaPdfReport.build(
      category: 'Organization Administration',
      title: 'Attendance Verification Fixture',
      preparedBy: 'Organization Administrator',
      generatedAt: DateTime.utc(2026, 12, 20, 1),
      headings: const [
        'Resident',
        'Organization and activity',
        'Attendance',
        'Hours',
      ],
      rows: [
        for (var i = 1; i <= 110; i++)
          [
            'María Peña $i',
            i == 8
                ? '${List.filled(310, 'Long account activity description').join(' ')} CONTINUATION END'
                : 'Cavite City Association for Community Participation and Volunteer Service',
            i.isEven ? 'Verified' : 'Pending',
            '$i',
          ],
        ['FINAL RECORD', 'Final organization', 'Archived', '3'],
      ],
      notes: const ['Verification fixture.'],
    );
    expect(ascii.decode(single.take(4).toList()), '%PDF');
    expect(ascii.decode(multi.take(4).toList()), '%PDF');
    expect(multi.length, greaterThan(single.length));
    if (dir != null) {
      await File('$dir/single.pdf').writeAsBytes(single);
      await File('$dir/multi.pdf').writeAsBytes(multi);
    }
  });
}
