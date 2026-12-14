import 'package:supabase_flutter/supabase_flutter.dart';

import 'operations_event_model.dart';

class OperationsDataService {
  OperationsDataService._();

  static final instance = OperationsDataService._();

  SupabaseClient get _client => Supabase.instance.client;

  void _requireOperationsAccess() {
    final user = _client.auth.currentUser;
    final metadata = user?.appMetadata;

    if (user == null ||
        metadata?['is_super_admin'] != true ||
        metadata?['kaisa_lgu_role'] != 'lgu_operations_admin') {
      throw StateError('Operations administrator access required.');
    }
  }

  Future<List<OperationsEvent>> fetchEvents() async {
    _requireOperationsAccess();

    final response = await _client
        .rpc('kaisa_operations_event_monitoring')
        .timeout(const Duration(seconds: 30));

    if (response is! List) {
      throw const FormatException('Invalid event monitoring response.');
    }

    final events = response.map((record) {
      return OperationsEvent.fromJson(Map<String, dynamic>.from(record as Map));
    }).toList();

    return List<OperationsEvent>.unmodifiable(events);
  }

  Future<List<Map<String, dynamic>>> fetchOrganizations() async {
    _requireOperationsAccess();

    final response = await _client
        .rpc('kaisa_operations_organization_monitoring')
        .timeout(const Duration(seconds: 30));

    if (response is! List) {
      throw const FormatException('Invalid organization monitoring response.');
    }

    return List<Map<String, dynamic>>.unmodifiable(
      response.map((record) => Map<String, dynamic>.from(record as Map)),
    );
  }
}
