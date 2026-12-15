import 'operations_event_model.dart';
import 'operations_participation_model.dart';
import 'operations_moderation_model.dart';
import 'operations_announcement_model.dart';

class OperationsReport {
  OperationsReport({
    required this.organizations,
    required this.events,
    required this.participation,
    required this.moderation,
    required this.announcements,
    this.from,
    this.to,
    this.host,
    this.category,
  }) : loadedAt = DateTime.now();
  final List<Map<String, dynamic>> organizations;
  final List<OperationsEvent> events;
  final ParticipationReport participation;
  final List<ModerationReport> moderation;
  final List<OperationsAnnouncement> announcements;
  final DateTime loadedAt;
  final DateTime? from, to;
  final String? host, category;
  String get period => from == null
      ? 'All activity dates'
      : '${ParticipationReport.date(from!)} to ${ParticipationReport.date(to!)}';
  String get scope =>
      '$period | ${host ?? "All event hosts"} | ${category ?? "All event categories"}';
  static const scopeNote =
      'Directory and governance totals are current citywide snapshots. Event schedule totals are current citywide snapshots. Participation uses activity dates in Philippine time and selected event host/category. Counts are not unique people unless explicitly labeled. Separate RPC reads are not an atomic snapshot.';
  Map<String, int> get snapshot => {
    'Visible organizations': organizations.length,
    'Published organizations': organizations
        .where((r) => r['status'] == 'published')
        .length,
    'Visible events': events.length,
    'Published events': events.where((e) => e.isPublished).length,
    'Events without confirmed organization match': events
        .where((e) => !e.hasMatchedOrganization)
        .length,
  };
  Map<String, int> get engagement => {
    for (final e in ParticipationReport.metricLabels.entries)
      e.value: ParticipationReport.count(participation.metrics, e.key),
  };
  Map<String, int> get governance => {
    for (final s in ['pending', 'investigating', 'resolved', 'dismissed'])
      'Moderation: $s': moderation.where((r) => r.status == s).length,
    for (final s in ['draft', 'published', 'archived'])
      'Announcements: $s': announcements.where((r) => r.status == s).length,
  };
  Map<String, int> get eventStatuses =>
      _group(events.map((e) => e.publicationStatus));
  Map<String, int> get eventCategories => _group(events.map((e) => e.category));
  static Map<String, int> _group(Iterable<String> values) {
    final result = <String, int>{};
    for (final v in values) {
      result[v] = (result[v] ?? 0) + 1;
    }
    return result;
  }

  List<List<String>> exportRows() => [
    ['KAISA consolidated operations report'],
    ['Retrieved (PHT)', moderationDate(loadedAt.toIso8601String())],
    ['Participation scope', scope],
    [scopeNote],
    ['Current citywide directory', 'Count'],
    for (final e in snapshot.entries) [e.key, '${e.value}'],
    ['Event publication status', 'Count'],
    for (final e in eventStatuses.entries) [e.key, '${e.value}'],
    ['Event category (citywide)', 'Count'],
    for (final e in eventCategories.entries) [e.key, '${e.value}'],
    ['Filtered participation', 'Count'],
    for (final e in engagement.entries) [e.key, '${e.value}'],
    ['Current citywide governance', 'Count'],
    for (final e in governance.entries) [e.key, '${e.value}'],
    ...activityRows('Month', 'month', participation.monthly),
    ...activityRows(
      'Event host (name)',
      'organization_name',
      participation.organizations,
    ),
    ...activityRows('Event category', 'category', participation.categories),
  ];
  static List<List<String>> activityRows(
    String title,
    String key,
    List<Map<String, dynamic>> rows,
  ) => [
    [title, 'Registrations', 'Check-ins'],
    for (final r in rows)
      [
        ParticipationReport.label(r[key]),
        '${ParticipationReport.count(r, "registrations")}',
        '${ParticipationReport.count(r, "check_ins")}',
      ],
  ];
}
