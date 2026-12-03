import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/shared/models/organization_attendance_record.dart';

void main() {
  Map<String, dynamic> attendeeFixture({
    Object? checkedInAt = '2026-12-03T08:45:00Z',
  }) => {
    'resident_id': 'a89295a6-a54c-48c4-b1c2-831f2ec73c09',
    'resident_name': 'Amina Reyes',
    'resident_email': 'amina@example.invalid',
    'checked_in_at': checkedInAt,
    'status': 'ATTENDED',
  };

  test('maps confirmed attendee details from the database response', () {
    final attendee = OrganizationAttendanceRecord.fromJson(attendeeFixture());

    expect(attendee.residentId, 'a89295a6-a54c-48c4-b1c2-831f2ec73c09');
    expect(attendee.residentName, 'Amina Reyes');
    expect(attendee.residentEmail, 'amina@example.invalid');
    expect(attendee.checkedInAt, DateTime.utc(2026, 12, 3, 8, 45));
    expect(attendee.status, 'ATTENDED');
  });

  test('rejects invalid check-in timestamps', () {
    expect(
      () => OrganizationAttendanceRecord.fromJson(
        attendeeFixture(checkedInAt: 'not-a-time'),
      ),
      throwsFormatException,
    );
    final invalidStatus = attendeeFixture()..['status'] = 'REGISTERED';
    expect(
      () => OrganizationAttendanceRecord.fromJson(invalidStatus),
      throwsFormatException,
    );
  });
}
