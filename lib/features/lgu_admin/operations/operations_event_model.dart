class OperationsEvent {
  const OperationsEvent({
    required this.id,
    required this.title,
    required this.organizationName,
    required this.category,
    required this.description,
    required this.location,
    required this.startsAt,
    required this.endsAt,
    required this.capacity,
    required this.publicationStatus,
    required this.scheduleStatus,
    required this.attendanceTracking,
    required this.registrationMode,
    required this.registrationCount,
    required this.attendanceCount,
    required this.organizationLinkStatus,
    required this.registrationOpensAt,
    required this.registrationClosesAt,
    required this.cancellationReason,
  });

  final String id;
  final String title;
  final String organizationName;
  final String category;
  final String description;
  final String location;

  final DateTime? startsAt;
  final DateTime? endsAt;

  final int? capacity;
  final String publicationStatus;
  final String scheduleStatus;

  final bool? attendanceTracking;
  final String registrationMode;

  final int registrationCount;
  final int attendanceCount;

  final String organizationLinkStatus;

  final DateTime? registrationOpensAt;
  final DateTime? registrationClosesAt;

  final String cancellationReason;

  bool get isPublished => publicationStatus == 'published';

  bool get hasMatchedOrganization => organizationLinkStatus == 'matched';

  double? get attendanceRate =>
      registrationCount == 0 ? null : attendanceCount / registrationCount;

  static String _text(dynamic value, [String fallback = 'Not provided']) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? fallback : text;
  }

  static int _requiredCount(dynamic value) {
    final count = int.tryParse(value.toString());

    if (count == null || count < 0) {
      throw const FormatException('Invalid event count');
    }

    return count;
  }

  static DateTime? _date(dynamic value) {
    if (value == null) return null;

    final parsed = DateTime.tryParse(value.toString());

    // Display all event schedules in Philippine time.
    return parsed?.toUtc().add(const Duration(hours: 8));
  }

  factory OperationsEvent.fromJson(Map<String, dynamic> json) {
    return OperationsEvent(
      id: _text(json['id']),
      title: _text(json['title'], 'Untitled event'),
      organizationName: _text(
        json['organization_name'],
        'Unknown organization',
      ),
      category: _text(json['category'], 'Uncategorized'),
      description: _text(json['description']),
      location: _text(json['location']),
      startsAt: _date(json['starts_at']),
      endsAt: _date(json['ends_at']),
      capacity: int.tryParse(json['capacity']?.toString() ?? ''),
      publicationStatus: _text(json['publication_status'], 'Unknown'),
      scheduleStatus: json['publication_status'] == 'on_hold'
          ? 'On Hold'
          : _text(json['schedule_status'], 'Schedule unavailable'),
      attendanceTracking: json['attendance_tracking'] as bool?,
      registrationMode: _text(json['registration_mode']),
      registrationCount: _requiredCount(json['registration_count']),
      attendanceCount: _requiredCount(json['attendance_count']),
      organizationLinkStatus: _text(
        json['organization_link_status'],
        'unknown',
      ),
      registrationOpensAt: _date(json['registration_opens_at']),
      registrationClosesAt: _date(json['registration_closes_at']),
      cancellationReason: _text(json['cancellation_reason'], ''),
    );
  }
}
