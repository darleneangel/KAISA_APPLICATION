class ParticipationReport {
  ParticipationReport.fromJson(Map<String, dynamic> json)
    : generatedAt = DateTime.parse(json['generated_at'] as String),
      metrics = Map<String, dynamic>.from(json['metrics'] as Map),
      events = _rows(json['events']),
      monthly = _rows(json['monthly_trends']),
      organizations = _rows(json['organizations']),
      categories = _rows(json['categories']),
      barangays = _rows(json['barangays']),
      hosts = _options((json['filters'] as Map)['organizations']),
      categoryOptions = _options((json['filters'] as Map)['categories']) {
    for (final key in metricLabels.keys) {
      count(metrics, key);
    }
    for (final row in [
      ...events,
      ...monthly,
      ...organizations,
      ...categories,
    ]) {
      count(row, 'registrations');
      count(row, 'check_ins');
    }
    for (final row in events) {
      count(row, 'check_outs');
      count(row, 'unique_attendees');
    }
    for (final row in barangays) {
      count(row, 'unique_attendees');
    }
  }

  final DateTime generatedAt;
  final Map<String, dynamic> metrics;
  final List<Map<String, dynamic>> events,
      monthly,
      organizations,
      categories,
      barangays;
  final List<String> hosts, categoryOptions;

  static const metricLabels = <String, String>{
    'registrations': 'Registration records',
    'unique_registrants': 'Unique registrants',
    'check_ins': 'Recorded attendance',
    'check_outs': 'Historical departure records',
    'unique_attendees': 'Unique attendees',
    'repeat_attendees': 'Repeat attendees',
    'events_with_check_ins': 'Events with recorded attendance',
  };

  static int count(Map<String, dynamic> row, String key) {
    final value = int.tryParse('${row[key]}');
    if (value == null || value < 0)
      throw FormatException('Invalid count: $key');
    return value;
  }

  static String label(dynamic value) =>
      value == null || value.toString().trim().isEmpty
      ? 'Unspecified'
      : value.toString();
  static List<Map<String, dynamic>> _rows(dynamic value) => List.unmodifiable(
    (value as List).map((r) => Map<String, dynamic>.from(r as Map)),
  );
  static List<String> _options(dynamic value) =>
      (value as List).whereType<String>().toSet().toList()..sort();
  static String date(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  static String manila(dynamic value) {
    final d = DateTime.tryParse(value?.toString() ?? '');
    return d == null
        ? 'Unspecified'
        : date(d.toUtc().add(const Duration(hours: 8)));
  }

  static String manilaDateTime(dynamic value) {
    final parsed = DateTime.tryParse(value?.toString() ?? '');
    if (parsed == null) return 'Unspecified';
    final d = parsed.toUtc().add(const Duration(hours: 8));
    final hour = d.hour % 12 == 0 ? 12 : d.hour % 12;
    final minute = d.minute.toString().padLeft(2, '0');
    final suffix = d.hour < 12 ? 'AM' : 'PM';
    const months = <String>[
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    return '${months[d.month - 1]} ${d.day}, ${d.year} $hour:$minute $suffix';
  }
}
