import 'package:supabase_flutter/supabase_flutter.dart';
import 'operations_participation_model.dart';

class OperationsParticipationService {
  OperationsParticipationService._();
  static final instance = OperationsParticipationService._();

  Future<ParticipationReport> fetch({DateTime? from, DateTime? to, String? host, String? category}) async {
    final client = Supabase.instance.client;
    final user = client.auth.currentUser;
    if (user == null || user.appMetadata['is_super_admin'] != true || user.appMetadata['kaisa_lgu_role'] != 'lgu_operations_admin') {
      throw StateError('Operations administrator access required.');
    }
    final response = await client.rpc('kaisa_operations_participation_monitoring', params: {
      'p_from': from == null ? null : ParticipationReport.date(from),
      'p_to': to == null ? null : ParticipationReport.date(to),
      'p_organization': host,
      'p_category': category,
    }).timeout(const Duration(seconds: 30));
    if (client.auth.currentUser?.id != user.id) throw StateError('Session changed.');
    return ParticipationReport.fromJson(Map<String, dynamic>.from(response as Map));
  }
}
