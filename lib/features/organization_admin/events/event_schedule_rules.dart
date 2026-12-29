/// Manila does not observe daylight saving time. Wall-clock values use UTC
/// containers so calendar arithmetic never depends on the device time zone.
abstract final class EventScheduleRules {
  static const manilaOffset = Duration(hours: 8);
  static const passedOpeningMessage =
      'The registration opening time has passed. Choose a future time or open immediately upon publication.';
  static const advanceMessage =
      'Events must be scheduled at least one day in advance to allow sufficient preparation time.';

  static DateTime manilaWallTime(DateTime instant) =>
      instant.toUtc().add(manilaOffset);

  static DateTime toInstant(DateTime wallTime) => DateTime.utc(
    wallTime.year,
    wallTime.month,
    wallTime.day,
    wallTime.hour,
    wallTime.minute,
    wallTime.second,
    wallTime.millisecond,
    wallTime.microsecond,
  ).subtract(manilaOffset);

  static DateTime tomorrow(DateTime wallNow) =>
      DateTime.utc(wallNow.year, wallNow.month, wallNow.day + 1);

  static bool canScheduleOn(DateTime day, DateTime now) => !DateTime.utc(
    day.year,
    day.month,
    day.day,
  ).isBefore(tomorrow(manilaWallTime(now)));

  static String? validate({
    required DateTime now,
    required DateTime start,
    required DateTime end,
    required DateTime? registrationOpen,
    required DateTime? registrationClose,
    required bool startOrEndChanged,
    required bool registrationChanged,
    required bool registrationOpeningChanged,
    required bool registrationEnabled,
    bool publishing = false,
  }) {
    if ((startOrEndChanged || publishing) && start.isBefore(tomorrow(now))) {
      return advanceMessage;
    }
    if ((startOrEndChanged || publishing) && !end.isAfter(start)) {
      return 'The event end time must be after its start time.';
    }
    if (registrationEnabled &&
        (startOrEndChanged || registrationChanged || publishing)) {
      if (registrationOpen == null ||
          registrationClose == null ||
          !registrationClose.isAfter(registrationOpen) ||
          registrationClose.isAfter(start)) {
        return 'Registration must close after it opens and no later than the event start.';
      }
      if (!registrationClose.isAfter(now)) {
        return 'Choose a registration closing time in the future.';
      }
      if (registrationOpeningChanged &&
          registrationOpen.isBefore(now.subtract(const Duration(minutes: 1)))) {
        return 'Choose a registration opening time that has not passed.';
      }
    }
    return null;
  }
}
