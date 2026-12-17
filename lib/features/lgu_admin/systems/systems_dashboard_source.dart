import 'package:supabase_flutter/supabase_flutter.dart';

typedef DashboardRpc =
    Future<Object?> Function(String name, Map<String, dynamic> params);

const dashboardRoles = {
  'resident': 'Residents',
  'organization_admin': 'Organization Administrators',
  'organization_officer': 'Organization Staff',
  'community': 'Community Affairs Administrators',
  'operations': 'Operations Administrators',
  'systems': 'Systems Administrators',
  'other': 'Unassigned or incomplete classification',
  'unrecognized': 'Unrecognized directory role',
};

typedef DashboardAccounts = ({
  Map<String, int> counts,
  Map<String, int> roles,
  List<DateTime> created,
});
const dashboardAuditDays = 90;

typedef DashboardRoleOverview = ({int mismatches, int lguAssigned});
typedef DashboardEvent = ({String action, String source, DateTime time});
typedef DashboardAudit = ({
  List<DashboardEvent> events,
  bool complete,
  DateTime asOf,
});
typedef DashboardIncidents = ({
  Map<String, int> counts,
  Map<String, int> severities,
  List<DashboardEvent> updates,
  bool updatesComplete,
  List<({String severity, String status, DateTime time})> attention,
});

class SystemsDashboardSource {
  SystemsDashboardSource({DashboardRpc? rpc}) : _customRpc = rpc;

  final DashboardRpc? _customRpc;

  Future<Object?> _response(
    String name, [
    Map<String, dynamic> params = const {},
  ]) async {
    final custom = _customRpc;
    final client = custom == null ? Supabase.instance.client : null;
    final user = client?.auth.currentUser;
    if (client != null &&
        (user?.appMetadata['is_super_admin'] != true ||
            user?.appMetadata['kaisa_lgu_role'] != 'lgu_it_admin')) {
      throw StateError('Systems administrator access required');
    }
    final result =
        await (custom != null
                ? custom(name, params)
                : client!.rpc<dynamic>(name, params: params))
            .timeout(const Duration(seconds: 15));
    if (client != null && client.auth.currentUser?.id != user?.id) {
      throw StateError('Account changed');
    }
    return result;
  }

  Future<Map<String, dynamic>> _read(
    String name, [
    Map<String, dynamic> params = const {},
  ]) async => (await _response(name, params)) as Map<String, dynamic>;

  List<Map<String, dynamic>> _rows(Map<String, dynamic> value) =>
      (value['rows'] as List).cast<Map<String, dynamic>>();

  Map<String, int> _counts(Object? value, Iterable<String> keys) => {
    for (final key in keys) key: (value as Map)[key] as int,
  };

  Future<DashboardAccounts> accounts(DateTime cutoff) async {
    final created = <DateTime>[];
    final seen = <String>{};
    final roles = {for (final key in dashboardRoles.keys) key: 0};
    const statuses = ['enabled', 'suspended', 'unconfirmed', 'archived'];
    final counts = {for (final status in statuses) status: 0};
    Map<String, int>? expected;
    const size = 50;

    for (var offset = 0; ; offset += size) {
      final data = await _read('kaisa_systems_account_directory', {
        'p_limit': size,
        'p_offset': offset,
      });
      final summary = _counts(data['summary'], ['total', ...statuses]);
      expected ??= summary;
      if (summary['total'] != data['total'] ||
          !expected.entries.every(
            (entry) => summary[entry.key] == entry.value,
          )) {
        throw const FormatException('Account directory changed during refresh');
      }
      final rows = _rows(data);
      for (final row in rows) {
        if (!seen.add(row['id'] as String)) continue;
        final status = row['status'] as String;
        if (!counts.containsKey(status)) {
          throw const FormatException('Unrecognized account status');
        }
        counts[status] = counts[status]! + 1;
        final rawRole = row['role'];
        final role = switch (rawRole) {
          null || '' => 'other',
          String value when dashboardRoles.containsKey(value) => value,
          _ => 'unrecognized',
        };
        roles[role] = roles[role]! + 1;
        final date = DateTime.parse(row['created_at'] as String);
        if (!date.isBefore(cutoff)) created.add(date);
      }
      if (rows.length < size || offset + size >= expected['total']!) break;
    }
    if (seen.length != expected['total'] ||
        !counts.entries.every((entry) => expected![entry.key] == entry.value)) {
      throw const FormatException(
        'Account totals disagree with unique directory records',
      );
    }
    return (
      counts: {'total': seen.length, ...counts},
      roles: roles,
      created: created,
    );
  }

  Future<DashboardRoleOverview> roleOverview() async {
    final data = await _read('kaisa_systems_roles_permissions');
    final counts = _counts(data, ['role_mismatches', 'lgu_assigned']);
    if (counts.values.any((count) => count < 0)) {
      throw const FormatException('Invalid role overview');
    }
    return (
      mismatches: counts['role_mismatches']!,
      lguAssigned: counts['lgu_assigned']!,
    );
  }

  Future<DashboardAudit> audit({String? source, DateTime? since}) async {
    const size = 50;
    final logs = <DashboardEvent>[];
    final seen = <(String, String)>{};
    late DateTime asOf;
    var complete = false;
    for (var offset = 0; ; offset += size) {
      final data = await _read('kaisa_systems_security_logs', {
        'p_days': dashboardAuditDays,
        'p_source': source,
        'p_limit': size,
        'p_offset': offset,
        if (source == 'auth') 'p_search': 'login',
      });
      final rows = _rows(data);
      // The database uses a rolling window on each request. Use the latest
      // lower bound to avoid claiming coverage for expired records.
      asOf = DateTime.parse(data['as_of'] as String);
      final total = data['total'] as int;
      if (total < offset + rows.length) {
        throw const FormatException('Inconsistent audit totals');
      }
      for (final row in rows) {
        final eventSource = row['source'] as String;
        if (source != null && source != eventSource) {
          throw const FormatException('Unexpected audit source');
        }
        if (!seen.add((eventSource, row['event_id'] as String))) {
          throw const FormatException('Audit changed during refresh');
        }
        logs.add((
          action: row['action'] as String,
          source: eventSource,
          time: DateTime.parse(row['created_at'] as String),
        ));
      }
      complete = logs.length == total;
      if (complete ||
          rows.length < size ||
          (since != null && logs.last.time.isBefore(since))) {
        break;
      }
    }
    logs.sort((a, b) => b.time.compareTo(a.time));
    return (events: logs, complete: complete, asOf: asOf);
  }

  Future<DashboardIncidents> incidents({DateTime? since}) async {
    const activeStatuses = ['open', 'investigating'];
    const severityKeys = ['critical', 'high', 'medium', 'low'];
    const keys = [
      'open',
      'investigating',
      'resolved',
      'dismissed',
      'critical_active',
    ];
    Future<Map<String, dynamic>> list([String? status, int offset = 0]) =>
        _read('kaisa_systems_incident_list', {
          'p_status': status,
          'p_limit': 50,
          'p_offset': offset,
        });

    final latest = await list();
    final counts = _counts(latest['summary'], keys);
    final latestRows = _rows(latest);
    final total = latest['total'] as int;
    if (counts.values.any((value) => value < 0) ||
        keys.take(4).fold<int>(0, (sum, key) => sum + counts[key]!) != total ||
        counts['critical_active']! >
            counts['open']! + counts['investigating']!) {
      throw const FormatException('Invalid incident summary');
    }

    final active =
        <String, ({String severity, String status, DateTime time})>{};
    void addActive(List<Map<String, dynamic>> rows, [String? expected]) {
      for (final row in rows) {
        final status = row['status'] as String;
        if (expected != null && expected != status) continue;
        if (!activeStatuses.contains(status)) continue;
        active[row['id'] as String] = (
          severity: row['severity'] as String,
          status: status,
          time: DateTime.parse(row['updated_at'] as String),
        );
      }
    }

    addActive(latestRows);
    for (final status in activeStatuses) {
      if (active.values.where((row) => row.status == status).length >=
          counts[status]!) {
        continue;
      }
      try {
        for (var offset = 0; offset < counts[status]!; offset += 50) {
          final page = await list(status, offset);
          final summary = _counts(page['summary'], keys);
          if (page['total'] != counts[status] ||
              !summary.entries.every(
                (entry) => counts[entry.key] == entry.value,
              )) {
            break;
          }
          final rows = _rows(page);
          addActive(rows, status);
          if (rows.length < 50) break;
        }
      } catch (_) {
        // The verified overview remains available after a supplemental failure.
      }
    }
    final complete =
        activeStatuses.every(
          (status) =>
              active.values.where((row) => row.status == status).length ==
              counts[status],
        ) &&
        active.values.every((row) => severityKeys.contains(row.severity)) &&
        active.values.where((row) => row.severity == 'critical').length ==
            counts['critical_active'];
    final sorted = active.values.toList()
      ..sort((a, b) => b.time.compareTo(a.time));
    final updateRows = {for (final row in latestRows) row['id'] as String: row};
    var updatesComplete = updateRows.length == total;
    if (!updatesComplete && since != null) {
      try {
        for (var offset = 50; offset < total; offset += 50) {
          if (DateTime.parse(
            updateRows.values.last['updated_at'] as String,
          ).isBefore(since)) {
            updatesComplete = true;
            break;
          }
          final page = await list(null, offset);
          final summary = _counts(page['summary'], keys);
          if (page['total'] != total ||
              !counts.entries.every(
                (entry) => summary[entry.key] == entry.value,
              )) {
            break;
          }
          final rows = _rows(page);
          for (final row in rows) {
            updateRows.putIfAbsent(row['id'] as String, () => row);
          }
          updatesComplete = updateRows.length == total;
          if (rows.length < 50) break;
        }
      } catch (_) {
        updatesComplete = false;
      }
    }
    final updates = <DashboardEvent>[];
    for (final entry in updateRows.entries) {
      final row = entry.value;
      final time = DateTime.parse(row['updated_at'] as String);
      if (since != null && time.isBefore(since)) continue;
      try {
        final history =
            (await _response('kaisa_systems_incident_history', {
                  'p_id': entry.key,
                }))
                as List;
        if (history.length != row['version']) {
          throw const FormatException(
            'Incident history changed during refresh',
          );
        }
        updates.addAll([
          for (final item in history.cast<Map<String, dynamic>>())
            (
              action: item['previous_status'] == null
                  ? 'security_incident_recorded'
                  : 'security_incident_${item['new_status']}',
              source: 'incident',
              time: DateTime.parse(item['created_at'] as String),
            ),
        ]);
      } catch (_) {
        updatesComplete = false;
      }
    }
    return (
      counts: counts,
      severities: {
        'critical': counts['critical_active']!,
        if (complete)
          for (final severity in severityKeys.skip(1))
            severity: sorted.where((item) => item.severity == severity).length,
      },
      attention: sorted.take(3).toList(),
      updates: updates..sort((a, b) => b.time.compareTo(a.time)),
      updatesComplete: updatesComplete,
    );
  }
}
