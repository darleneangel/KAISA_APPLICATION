String moderationText(Object? value, [String fallback = 'Not provided']) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? fallback : text;
}

String moderationDate(Object? value) {
  final date = DateTime.tryParse(value?.toString() ?? '');
  if (date == null) return 'Not recorded';
  final ph = date.toUtc().add(const Duration(hours: 8));
  return '${ph.toIso8601String().substring(0, 16).replaceFirst('T', ' ')} PHT';
}

String moderationLabel(String status) => switch (status) {
  'pending' => 'Pending review',
  'investigating' => 'Investigating',
  'resolved' => 'Resolved',
  'dismissed' => 'Dismissed',
  _ => status,
};

class ModerationReport {
  final Map<String, dynamic> data;
  ModerationReport.fromJson(Map<String, dynamic> json)
    : data = Map.unmodifiable(json) {
    if (id.isEmpty ||
        ![
          'pending',
          'investigating',
          'resolved',
          'dismissed',
        ].contains(status)) {
      throw const FormatException('Invalid moderation report');
    }
  }
  String get id => moderationText(data['report_id'], '');
  String get status => moderationText(data['moderation_status'], '');
  String get title => moderationText(data['event_title'], 'Event unavailable');
  String get host => moderationText(data['organization_name']);
  String get category => moderationText(data['report_category']);
  String get explanation => moderationText(data['explanation']);
  String get reportedAt => moderationDate(data['reported_at']);
  bool get historicalDuplicate => data['historical_duplicate'] == true;
  bool get closed => status == 'resolved' || status == 'dismissed';
}

class ModerationAction {
  final Map<String, dynamic> data;
  ModerationAction.fromJson(Map<String, dynamic> json)
    : data = Map.unmodifiable(json);
  String get reportId => moderationText(data['report_id']);
  String get title => moderationText(data['event_title'], 'Event unavailable');
  String get previous =>
      moderationLabel(moderationText(data['previous_status']));
  String get next => moderationLabel(moderationText(data['new_status']));
  String get reason => moderationText(data['reason']);
  String get actor => moderationText(data['administrator_name']);
  String get actorId => moderationText(data['performed_by']);
  String get date => moderationDate(data['created_at']);
}
