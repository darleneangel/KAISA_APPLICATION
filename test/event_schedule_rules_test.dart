import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/features/organization_admin/events/event_schedule_rules.dart';

void main() {
  final now = EventScheduleRules.manilaWallTime(DateTime.utc(2026, 12, 1, 16));
  final today = DateTime.utc(2026, 12, 2, 10);
  final tomorrow = DateTime.utc(2026, 12, 3, 10);

  String? validate(
    DateTime start, {
    DateTime? end,
    DateTime? open,
    DateTime? close,
    bool changed = true,
    bool registrationEnabled = false,
    bool publishing = false,
  }) => EventScheduleRules.validate(
    now: now,
    start: start,
    end: end ?? start.add(const Duration(hours: 1)),
    registrationOpen: open,
    registrationClose: close,
    startOrEndChanged: changed,
    registrationChanged: registrationEnabled,
    registrationOpeningChanged: registrationEnabled,
    registrationEnabled: registrationEnabled,
    publishing: publishing,
  );

  test('Manila calendar rolls over at 16:00 UTC', () {
    expect(now, DateTime.utc(2026, 12, 2));
    expect(
      validate(today.subtract(const Duration(days: 1))),
      EventScheduleRules.advanceMessage,
    );
    expect(validate(today), EventScheduleRules.advanceMessage);
    expect(validate(tomorrow), isNull);
    final boundary = DateTime.utc(2026, 12, 1, 16);
    expect(EventScheduleRules.canScheduleOn(today, boundary), isFalse);
    expect(EventScheduleRules.canScheduleOn(tomorrow, boundary), isTrue);
    expect(
      EventScheduleRules.toInstant(tomorrow),
      DateTime.utc(2026, 12, 3, 2),
    );
  });

  test('enforces event and registration ordering', () {
    expect(validate(tomorrow, end: tomorrow), contains('end time'));
    expect(
      validate(tomorrow, open: now, close: tomorrow, registrationEnabled: true),
      isNull,
    );
    expect(
      validate(
        tomorrow,
        open: now,
        close: tomorrow.add(const Duration(minutes: 1)),
        registrationEnabled: true,
      ),
      contains('no later'),
    );
    expect(
      validate(
        tomorrow,
        open: now.subtract(const Duration(hours: 3)),
        close: now.subtract(const Duration(hours: 1)),
        registrationEnabled: true,
      ),
      contains('future'),
    );
  });

  test(
    'allows historical non-scheduling updates and blocks republishing old dates',
    () {
      expect(validate(today, changed: false), isNull);
      expect(
        validate(today, changed: false, publishing: true),
        EventScheduleRules.advanceMessage,
      );
    },
  );
}
