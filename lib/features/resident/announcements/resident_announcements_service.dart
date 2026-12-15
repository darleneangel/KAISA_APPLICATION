import 'package:supabase_flutter/supabase_flutter.dart';

class ResidentOfficialAnnouncement {
  const ResidentOfficialAnnouncement({required this.id, required this.title,
    required this.body, required this.category, required this.priority,
    required this.publishedAt, required this.updatedAt});
  final String id, title, body, category, priority;
  final DateTime publishedAt, updatedAt;

  factory ResidentOfficialAnnouncement.fromJson(Map<String, dynamic> json) =>
      ResidentOfficialAnnouncement(
        id: json['id'] as String,
        title: json['title'] as String,
        body: json['body'] as String,
        category: json['category'] as String,
        priority: json['priority'] as String,
        publishedAt: DateTime.parse(json['published_at'] as String),
        updatedAt: DateTime.parse(json['updated_at'] as String),
      );
}

class ResidentAnnouncementsService {
  const ResidentAnnouncementsService();

  Future<List<ResidentOfficialAnnouncement>> fetch() async {
    final client = Supabase.instance.client;
    final user = client.auth.currentUser;
    if (user == null) throw StateError('Resident sign-in required.');
    final response = await client.rpc('kaisa_resident_official_announcements')
        .timeout(const Duration(seconds: 25));
    if (client.auth.currentUser?.id != user.id) {
      throw StateError('Account changed. Refresh announcements.');
    }
    if (response is! List) throw const FormatException('Invalid announcement response');
    return List.unmodifiable(response.map((row) =>
        ResidentOfficialAnnouncement.fromJson(Map<String, dynamic>.from(row as Map))));
  }
}
