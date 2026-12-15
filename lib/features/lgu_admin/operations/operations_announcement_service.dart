import 'package:supabase_flutter/supabase_flutter.dart';
import 'operations_announcement_model.dart';

class OperationsAnnouncementService {
  static final instance = OperationsAnnouncementService();
  SupabaseClient get _client => Supabase.instance.client;
  bool get canPublish => _client.auth.currentUser?.appMetadata['kaisa_can_publish_announcements'] == true;
  Future<List<Map<String,dynamic>>> _rows(String rpc, {Map<String,dynamic>? params}) async {
    final result = await _client.rpc(rpc, params: params).timeout(const Duration(seconds:30));
    if (result is! List) throw const FormatException('Invalid announcement response');
    return result.map((r) => Map<String,dynamic>.from(r as Map)).toList();
  }
  Future<List<OperationsAnnouncement>> list() async => (await _rows('kaisa_operations_announcements_list')).map(OperationsAnnouncement.fromJson).toList();
  Future<List<Map<String,dynamic>>> history() => _rows('kaisa_operations_announcement_history');
  Future<void> manage(String action, {OperationsAnnouncement? existing, String? title, String? body, String? category, String? priority, String? reason}) async {
    await _client.rpc('kaisa_operations_manage_announcement', params: {
      'p_action':action, 'p_id':existing?.id, 'p_expected_version':existing?.version,
      'p_title':title, 'p_body':body, 'p_category':category, 'p_priority':priority, 'p_reason':reason,
    }).timeout(const Duration(seconds:30));
  }
}
