class OperationsAnnouncement {
  OperationsAnnouncement.fromJson(Map<String, dynamic> j)
    : id = j['id'] as String,
      title = j['title'] as String,
      body = j['body'] as String,
      category = j['category'] as String,
      priority = j['priority'] as String,
      status = j['status'] as String,
      version = j['version'] as int,
      updatedAt = DateTime.parse(j['updated_at'] as String);
  final String id, title, body, category, priority, status;
  final int version;
  final DateTime updatedAt;
}
const announcementCategories = ['General Announcement','Community Advisory','Public Notice','Emergency Advisory','Community Program','Reminder'];
const announcementPriorities = ['general','important','urgent'];
