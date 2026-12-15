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
    final rows = await _eventRows();
    return List<OperationsEvent>.unmodifiable(
      rows.map(OperationsEvent.fromJson),
    );
  }

  Future<OperationsEvent?> fetchEvent(String eventId) async {
    final rows = await _eventRows();
    final row = rows.where((row) => row['id'] == eventId).firstOrNull;
    return row == null ? null : OperationsEvent.fromJson(row);
  }

  Future<List<Map<String, dynamic>>> _eventRows() async {
    _requireOperationsAccess();

    final response = await _client
        .rpc('kaisa_operations_event_monitoring')
        .timeout(const Duration(seconds: 30));

    if (response is! List) {
      throw const FormatException('Invalid event monitoring response.');
    }

    _requireOperationsAccess();
    return response
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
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
