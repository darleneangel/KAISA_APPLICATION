import 'package:supabase_flutter/supabase_flutter.dart';
import 'operations_moderation_model.dart';

class OperationsModerationService {
  OperationsModerationService._();
  static final instance = OperationsModerationService._();
  SupabaseClient get _client => Supabase.instance.client;

  Future<List<Map<String, dynamic>>> eventDecisions() =>
      _read('kaisa_operations_event_decisions');

  Future<List<Map<String, dynamic>>> eventOrganizations() =>
      _read('kaisa_operations_event_organizations');

  Future<void> decideEvent(Map<String, dynamic> params) async {
    _check();
    await _client.rpc('kaisa_event_decision', params: params);
  }

  void _check() {
    final user = _client.auth.currentUser;
    if (user == null ||
        user.appMetadata['is_super_admin'] != true ||
        user.appMetadata['kaisa_lgu_role'] != 'lgu_operations_admin') {
      throw StateError('Operations administrator access required');
    }
  }

  Future<List<Map<String, dynamic>>> _read(String function) async {
    _check();
    final userId = _client.auth.currentUser!.id;
    final result = await _client
        .rpc(function)
        .timeout(const Duration(seconds: 30));
    _check();
    if (_client.auth.currentUser!.id != userId)
      throw StateError('Session changed');
    if (result is! List)
      throw const FormatException('Invalid moderation response');
    return result.map((row) => Map<String, dynamic>.from(row as Map)).toList();
  }

  Future<List<ModerationReport>> fetchReports() async => (await _read(
    'kaisa_operations_moderation_queue',
  )).map(ModerationReport.fromJson).toList();
  Future<List<ModerationAction>> fetchHistory() async => (await _read(
    'kaisa_operations_moderation_history',
  )).map(ModerationAction.fromJson).toList();
  Future<void> review(
    ModerationReport report,
    String next,
    String reason,
  ) async {
    _check();
    final result = await _client
        .rpc(
          'kaisa_operations_review_event_report',
          params: {
            'p_report_id': report.id,
            'p_expected_status': report.status,
            'p_new_status': next,
            'p_reason': reason.trim(),
          },
        )
        .timeout(const Duration(seconds: 30));
    if (result is! Map || result['success'] != true)
      throw const FormatException('Decision not confirmed');
  }
}
