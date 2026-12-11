import 'package:supabase_flutter/supabase_flutter.dart';

import '../events/kaisa_events_repository.dart';
import '../organizations/kaisa_organizations_repository.dart';

/// Cavite's civil time is UTC+08:00 throughout the year.
DateTime caviteTime(DateTime value) =>
    value.toUtc().add(const Duration(hours: 8));

class ResidentHomeData {
  const ResidentHomeData({
    required this.profile,
    required this.verified,
    required this.months,
    required this.communityJoins,
    required this.categories,
    required this.registrations,
    required this.checkIns,
    required this.statusCounts,
    required this.upcomingRegistrations,
    required this.attendance,
    required this.notices,
  });

  // A null section means its query failed. A successful empty list still
  // represents a real zero and has its own empty state in the dashboard.
  final Map<String, dynamic>? profile;
  final bool? verified;
  final List<DateTime> months;
  final List<int>? communityJoins, registrations, checkIns;
  final Map<String, int>? categories, statusCounts;
  final List<KaisaEvent>? upcomingRegistrations;
  final Duration? attendance;
  final List<Map<String, dynamic>>? notices;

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
    final eventsRepository = KaisaEventsRepository.instance;

    final (
      profile,
      verified,
      catalog,
      registrations,
      checkIns,
      statuses,
      attendance,
      notices,
    ) = await (
      _section(
        () => client
            .from('resident_profiles')
            .select('first_name, full_name, barangay, city_municipality')
            .eq('user_id', uid)
            .maybeSingle(),
      ),
      _section(eventsRepository.isTier2),
      _section(eventsRepository.listEvents),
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
      _section(() => _attendanceDuration(client, uid)),
      _section(KaisaOrganizationsRepository.instance.followedAnnouncements),
    ).wait;

    final List<KaisaEvent>? upcoming = catalog
        ?.where((event) => event.startsAt.isAfter(now))
        .toList();
    upcoming?.sort(
      (first, second) => first.startsAt.compareTo(second.startsAt),
    );
    final Map<String, int>? categories = switch (upcoming) {
      null => null,
      final events => _eventCategories(events.take(100)),
    };
    final List<int>? community = switch (catalog) {
      null => null,
      final events => [
        for (var index = 0; index < months.length; index++)
          events
              .where((event) {
                final start = caviteTime(event.startsAt);
                return !start.isBefore(boundary[index]) &&
                    start.isBefore(boundary[index + 1]);
              })
              .fold(0, (int total, event) => total + event.registeredCount),
      ],
    };

    return ResidentHomeData(
      profile: profile,
      verified: verified,
      months: months,
      communityJoins: community,
      categories: categories,
      registrations: registrations,
      checkIns: checkIns,
      statusCounts: statuses,
      upcomingRegistrations: upcoming
          ?.where((event) => event.isRegistered)
          .take(3)
          .toList(),
      attendance: attendance,
      notices: notices?.take(3).toList(),
    );
  }

  static Future<T?> _section<T>(Future<T> Function() query) async {
    try {
      return await query();
    } catch (_) {
      return null;
    }
  }

  static Map<String, int> _eventCategories(Iterable<KaisaEvent> events) {
    final counts = <String, int>{};
    for (final event in events) {
      final category = event.category.trim();
      final label = category.isEmpty ? 'Uncategorized' : category;
      counts.update(label, (count) => count + 1, ifAbsent: () => 1);
    }
    final ordered = counts.entries.toList()
      ..sort((first, second) {
        final countOrder = second.value.compareTo(first.value);
        return countOrder == 0 ? first.key.compareTo(second.key) : countOrder;
      });
    if (ordered.length <= 4) return Map.fromEntries(ordered);
    final leading = ordered
        .where((entry) => entry.key != 'Other')
        .take(3)
        .toList();
    final omitted = ordered.where((entry) => !leading.contains(entry));
    return {
      ...Map.fromEntries(leading),
      'Other': omitted.fold(0, (total, entry) => total + entry.value),
    };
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
    const states = {
      'Confirmed': 'registered',
      'Cancelled': 'cancelled',
      'Completed': 'attended',
    };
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

  static Future<Duration> _attendanceDuration(
    SupabaseClient client,
    String uid,
  ) async {
    const pageSize = 250;
    var total = Duration.zero;
    for (var offset = 0; ; offset += pageSize) {
      final rows = await client
          .from('kaisa_event_attendance')
          .select('id, checked_in_at, checked_out_at')
          .eq('user_id', uid)
          .not('checked_out_by', 'is', null)
          .not('checked_out_at', 'is', null)
          .order('id')
          .range(offset, offset + pageSize - 1);
      for (final row in rows) {
        final start = DateTime.tryParse('${row['checked_in_at']}');
        final end = DateTime.tryParse('${row['checked_out_at']}');
        if (start != null && end != null && end.isAfter(start)) {
          total += end.difference(start);
        }
      }
      if (rows.length < pageSize) return total;
    }
  }
}
