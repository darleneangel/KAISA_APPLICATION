import 'package:supabase_flutter/supabase_flutter.dart';
import 'operations_reports_model.dart';
import 'operations_data_service.dart';
import 'operations_participation_service.dart';
import 'operations_moderation_service.dart';
import 'operations_announcement_service.dart';
import 'operations_event_model.dart';
import 'operations_participation_model.dart';
import 'operations_moderation_model.dart';
import 'operations_announcement_model.dart';

class OperationsReportsService {
  static final instance = OperationsReportsService();
  String requireAccess() {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null ||
        user.appMetadata['is_super_admin'] != true ||
        user.appMetadata['kaisa_lgu_role'] != 'lgu_operations_admin') {
      throw StateError('Operations access required');
    }
    return user.id;
  }

  Future<OperationsReport> fetch({
    DateTime? from,
    DateTime? to,
    String? host,
    String? category,
  }) async {
    final id = requireAccess();
    final results = await Future.wait<Object>([
      OperationsDataService.instance.fetchOrganizations(),
      OperationsDataService.instance.fetchEvents(),
      OperationsParticipationService.instance.fetch(
        from: from,
        to: to,
        host: host,
        category: category,
      ),
      OperationsModerationService.instance.fetchReports(),
      OperationsAnnouncementService.instance.list(),
    ]);
    if (requireAccess() != id) throw StateError('Session changed');
    return OperationsReport(
      organizations: results[0] as List<Map<String, dynamic>>,
      events: results[1] as List<OperationsEvent>,
      participation: results[2] as ParticipationReport,
      moderation: results[3] as List<ModerationReport>,
      announcements: results[4] as List<OperationsAnnouncement>,
      from: from,
      to: to,
      host: host,
      category: category,
    );
  }
}
