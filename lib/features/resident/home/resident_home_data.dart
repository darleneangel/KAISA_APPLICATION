import 'package:supabase_flutter/supabase_flutter.dart';

import '../events/kaisa_events_repository.dart';

/// Cavite's civil time is UTC+08:00 throughout the year.
DateTime caviteTime(DateTime value) =>
    value.toUtc().add(const Duration(hours: 8));

class ResidentHomeData {
  const ResidentHomeData({
    required this.residentId,
    required this.profile,
    required this.verified,
    required this.months,
    required this.categories,
    required this.groupedCategories,
    required this.registrations,
    required this.checkIns,
    required this.statusCounts,
    required this.upcomingRegistrations,
    required this.attendance,
    required this.memberships,
    required this.certificates,
    required this.recentCertificates,
  });

  // A null section means its query failed. A successful empty list still
  // represents a real zero and has its own empty state in the dashboard.
  final String residentId;
  final Map<String, dynamic>? profile;
  final bool? verified;
  final List<DateTime> months;
  final List<int>? registrations, checkIns;
  final Map<String, int>? categories, statusCounts;
  final bool groupedCategories;
  final List<KaisaEvent>? upcomingRegistrations;
  final Duration? attendance;
  final int? memberships, certificates;
  final List<Map<String, dynamic>>? recentCertificates;

  static Future<ResidentHomeData?> load(SupabaseClient client) async {
    final user = client.auth.currentUser;
    if (user == null) return null;
    final uid = user.id;
    final now = DateTime.now();
    final today = caviteTime(now);
    final boundary = List.generate(
      7,
      (index) => DateTime.utc(today.year, today.month - 5 + index),
    );
    final months = boundary.take(6).toList();

    final (
      profile,
      verified,
      catalog,
      registrations,
      checkIns,
      statuses,
      participation,
      (memberships, certificates, recentCertificates),
    ) = await (
      _section(
        () => client
            .from('resident_profiles')
            .select('first_name, full_name, barangay, city_municipality')
            .eq('user_id', uid)
            .maybeSingle(),
      ),
      _section(() async => await client.rpc('kaisa_is_tier2') == true),
      _section(
        () async => (await client.rpc<List<dynamic>>('kaisa_events_catalog'))
            .map(
              (item) =>
                  KaisaEvent.fromJson(Map<String, dynamic>.from(item as Map)),
            )
            .toList(),
      ),
      _section(
        () => _monthly(
          client,
          uid,
          'kaisa_event_registrations',
          'registered_at',
          boundary,
        ),
      ),
      _section(
        () => _monthly(
          client,
          uid,
          'kaisa_event_attendance',
          'checked_in_at',
          boundary,
        ),
      ),
      _section(() => _statuses(client, uid)),
      _section(() => _participation(client, uid)),
      (
        _section(
          () => client
              .from('kaisa_organization_memberships')
              .count(CountOption.exact)
              .eq('user_id', uid)
              .eq('status', 'approved'),
        ),
        _section(
          () => client
              .from('kaisa_resident_certificates')
              .count(CountOption.exact)
              .eq('resident_id', uid),
        ),
        _section(
          () => client
              .from('kaisa_resident_certificates')
              .select('id,title,issued_at')
              .eq('resident_id', uid)
              .order('issued_at', ascending: false)
              .limit(3),
        ),
      ).wait,
    ).wait;

    final List<KaisaEvent>? upcoming = catalog
        ?.where((event) => event.startsAt.isAfter(now))
        .toList();
    upcoming?.sort(
      (first, second) => first.startsAt.compareTo(second.startsAt),
    );
    if (client.auth.currentUser?.id != uid) return null;

    return ResidentHomeData(
      residentId: uid,
      profile: profile,
      verified: verified,
      months: months,
      categories: participation?.categories,
      groupedCategories: participation?.grouped ?? false,
      registrations: registrations,
      checkIns: checkIns,
      statusCounts: statuses,
      upcomingRegistrations: upcoming
          ?.where((event) => event.isRegistered)
          .take(3)
          .toList(),
      attendance: participation?.credit,
      memberships: memberships,
      certificates: certificates,
      recentCertificates: recentCertificates,
    );
  }

  static Future<T?> _section<T>(Future<T> Function() query) async {
    try {
      return await query();
    } catch (_) {
      return null;
    }
  }

  static Future<List<int>> _monthly(
    SupabaseClient client,
    String uid,
    String table,
    String dateField,
    List<DateTime> boundary,
  ) => Future.wait([
    for (var index = 0; index < boundary.length - 1; index++)
      client
          .from(table)
          .count(CountOption.exact)
          .eq('user_id', uid)
          .filter(
            table == 'kaisa_event_attendance' ? 'checked_in_by' : 'status',
            table == 'kaisa_event_attendance' ? 'not.is' : 'in',
            table == 'kaisa_event_attendance' ? null : '(registered,attended)',
          )
          .gte(
            dateField,
            boundary[index]
                .subtract(const Duration(hours: 8))
                .toIso8601String(),
          )
          .lt(
            dateField,
            boundary[index + 1]
                .subtract(const Duration(hours: 8))
                .toIso8601String(),
          ),
  ]);

  static Future<Map<String, int>> _statuses(
    SupabaseClient client,
    String uid,
  ) async {
    const states = homeRegistrationStatuses;
    final results = await Future.wait([
      for (final value in states.values)
        client
            .from('kaisa_event_registrations')
            .count(CountOption.exact)
            .eq('user_id', uid)
            .eq('status', value),
    ]);
    return Map.fromIterables(states.keys, results);
  }

  static Future<({Map<String, int> categories, Duration? credit, bool grouped})>
  _participation(SupabaseClient client, String uid) async {
    const pageSize = 250;
    final events = <String, Map<String, dynamic>?>{};
    for (var offset = 0; ; offset += pageSize) {
      final rows = await client
          .from('kaisa_event_attendance')
          .select('id,event_id,event:kaisa_events(category,bayanihan_hours)')
          .eq('user_id', uid)
          .not('checked_in_by', 'is', null)
          .not('checked_in_at', 'is', null)
          .order('id')
          .range(offset, offset + pageSize - 1);
      for (final row in rows) {
        events[row['event_id'] as String] =
            row['event'] as Map<String, dynamic>?;
      }
      if (rows.length < pageSize) break;
    }
    return summarizeParticipation(events.values);
  }

  static ({Map<String, int> categories, Duration? credit, bool grouped})
  summarizeParticipation(Iterable<Map<String, dynamic>?> events) {
    final categories = <String, int>{};
    var minutes = 0;
    var complete = true;
    for (final event in events) {
      final label = homeParticipationCategory(event);
      categories.update(label, (value) => value + 1, ifAbsent: () => 1);
      final hours = event?['bayanihan_hours'];
      if (hours is num) {
        minutes += (hours * 60).round();
      } else {
        complete = false;
      }
    }
    final sorted = categories.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    if (sorted.length <= 4) {
      return (
        categories: Map.fromEntries(sorted),
        credit: complete ? Duration(minutes: minutes) : null,
        grouped: false,
      );
    }
    final leading = sorted.where((entry) => entry.key != 'Other').take(3);
    return (
      categories: {
        ...Map.fromEntries(leading),
        'Other': sorted
            .where((entry) => !leading.contains(entry))
            .fold(0, (total, entry) => total + entry.value),
      },
      credit: complete ? Duration(minutes: minutes) : null,
      grouped: true,
    );
  }
}

enum HomeActivityKind { registrations, attendance }

const homeRegistrationStatuses = {
  'Confirmed': 'registered',
  'Cancelled': 'cancelled',
  'Completed': 'attended',
};

typedef HomeActivityFilter = ({
  HomeActivityKind kind,
  DateTime? month,
  String? status,
  String? category,
  Set<String>? excludedCategories,
});

String homeParticipationCategory(Map<String, dynamic>? event) {
  final category = (event?['category'] as String?)?.trim();
  return category == null || category.isEmpty ? 'Uncategorized' : category;
}

(DateTime, DateTime) homeActivityMonthBounds(DateTime month) {
  const offset = Duration(hours: 8);
  return (
    DateTime.utc(month.year, month.month).subtract(offset),
    DateTime.utc(month.year, month.month + 1).subtract(offset),
  );
}

Future<List<Map<String, dynamic>>> loadHomeActivity(
  SupabaseClient client,
  HomeActivityFilter filter,
) async {
  final uid = client.auth.currentUser?.id;
  if (uid == null) throw StateError('Sign in to view your activity.');
  final attendance = filter.kind == HomeActivityKind.attendance;
  final table = attendance
      ? 'kaisa_event_attendance'
      : 'kaisa_event_registrations';
  final dateColumn = attendance ? 'checked_in_at' : 'registered_at';
  var query = client
      .from(table)
      .select(
        'id,event_id,$dateColumn,${attendance ? '' : 'status,'}event:kaisa_events(title,organization_name,starts_at,category,bayanihan_hours,cover_image_path)',
      )
      .eq('user_id', uid);
  if (attendance) {
    query = query.not('checked_in_by', 'is', null).not(dateColumn, 'is', null);
  } else if (filter.status case final status?) {
    query = query.eq('status', status);
  } else {
    query = query.inFilter('status', ['registered', 'attended']);
  }
  if (filter.month case final month?) {
    final (start, end) = homeActivityMonthBounds(month);
    query = query
        .gte(dateColumn, start.toIso8601String())
        .lt(dateColumn, end.toIso8601String());
  }
  const limit = 200;
  final results = <Map<String, dynamic>>[];
  for (var offset = 0; ; offset += limit) {
    final rows = await query
        .order(dateColumn, ascending: false)
        .order('id')
        .range(offset, offset + limit - 1);
    if (uid != client.auth.currentUser?.id) {
      throw StateError('Resident session changed.');
    }
    final completedIds = attendance
        ? <String>[]
        : [
            for (final row in rows)
              if (row['status'] == 'attended') row['event_id'] as String,
          ];
    final verifiedIds = completedIds.isEmpty
        ? <String>{}
        : (await client
                  .from('kaisa_event_attendance')
                  .select('event_id')
                  .eq('user_id', uid)
                  .inFilter('event_id', completedIds)
                  .not('checked_in_by', 'is', null)
                  .not('checked_in_at', 'is', null))
              .map((row) => row['event_id'] as String)
              .toSet();
    if (uid != client.auth.currentUser?.id) {
      throw StateError('Resident session changed.');
    }
    for (final row in rows) {
      final event = row['event'] as Map<String, dynamic>?;
      final category = homeParticipationCategory(event);
      final excluded = filter.excludedCategories;
      if (excluded != null
          ? excluded.contains(category)
          : filter.category != null && filter.category != category) {
        continue;
      }
      results.add({
        ...row,
        if (attendance || verifiedIds.contains(row['event_id']))
          'credited_hours': event?['bayanihan_hours'],
      });
    }
    if (rows.length < limit) return results;
  }
}
