class OrganizationAttendanceRecord {
  const OrganizationAttendanceRecord({
    required this.residentId,
    required this.residentName,
    required this.residentEmail,
    required this.checkedInAt,
    required this.status,
  });

  final String residentId;
  final String residentName;
  final String residentEmail;
  final DateTime checkedInAt;
  final String status;

  static const attendedStatus = 'ATTENDED';

  factory OrganizationAttendanceRecord.fromJson(Map<String, dynamic> json) {
    String requiredString(String key) {
      final value = json[key];
      if (value is! String || value.trim().isEmpty) {
        throw FormatException('Attendance response is missing "$key".');
      }
      return value;
    }

    final rawTime = json['checked_in_at'];
    final checkedInAt = rawTime is String ? DateTime.tryParse(rawTime) : null;
    if (checkedInAt == null) {
      throw const FormatException(
        'Attendance response has an invalid "checked_in_at".',
      );
    }
    if (json['status'] != attendedStatus) {
      throw const FormatException(
        'Attendance response has an invalid "status".',
      );
    }

    return OrganizationAttendanceRecord(
      residentId: requiredString('resident_id'),
      residentName: requiredString('resident_name'),
      residentEmail: json['resident_email'] as String? ?? '',
      checkedInAt: checkedInAt,
      status: attendedStatus,
    );
  }
}
