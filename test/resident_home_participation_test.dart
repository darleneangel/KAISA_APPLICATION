import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kaisa_application/features/resident/home/resident_home_data.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test(
    'drill-down requests own registrations and verified attendance separately',
    () async {
      final claims = base64Url.encode(
        utf8.encode(
          jsonEncode({
            'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 600,
          }),
        ),
      );
      final requests = <Uri>[];
      final client = SupabaseClient(
        'https://test.invalid',
        'test-key',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
        httpClient: MockClient((request) async {
          final uri = request.url;
          if (uri.path.endsWith('/token')) {
            return http.Response(
              jsonEncode({
                'access_token': 'e30.$claims.test',
                'token_type': 'bearer',
                'refresh_token': 'test',
                'user': {'id': 'resident-1', 'aud': 'authenticated'},
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          requests.add(uri);
          return http.Response(
            '[]',
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }),
      );
      addTearDown(client.dispose);
      await client.auth.signInWithPassword(
        email: 'resident@example.com',
        password: 'fixture',
      );
      final month = DateTime.utc(2026, 12);
      await loadHomeActivity(client, (
        kind: HomeActivityKind.registrations,
        month: month,
        status: null,
        category: null,
        excludedCategories: null,
      ));
      await loadHomeActivity(client, (
        kind: HomeActivityKind.attendance,
        month: month,
        status: null,
        category: 'Health',
        excludedCategories: null,
      ));
      expect(requests.map((uri) => uri.pathSegments.last), [
        'kaisa_event_registrations',
        'kaisa_event_attendance',
      ]);
      expect(
        requests.every(
          (uri) => uri.queryParameters['user_id'] == 'eq.resident-1',
        ),
        isTrue,
      );
      expect(
        requests.first.queryParameters['status'],
        'in.("registered","attended")',
      );
      expect(requests.last.queryParameters['checked_in_by'], 'not.is.null');
      expect(
        requests.last.queryParametersAll['checked_in_at'],
        containsAll([
          'not.is.null',
          'gte.2026-11-30T16:00:00.000Z',
          'lt.2026-12-31T16:00:00.000Z',
        ]),
      );
    },
  );

  test(
    'activity drill-down uses the same Manila calendar month as the chart',
    () {
      final (start, end) = homeActivityMonthBounds(DateTime.utc(2026, 12));
      expect(start, DateTime.utc(2026, 11, 30, 16));
      expect(end, DateTime.utc(2026, 12, 31, 16));
      expect(homeRegistrationStatuses['Completed'], 'attended');
    },
  );
  test('counts attended categories and uses credited hours from events', () {
    final result = ResidentHomeData.summarizeParticipation([
      {'category': 'Environment', 'bayanihan_hours': 1.5},
      {'category': 'Environment', 'bayanihan_hours': 0},
      {'category': 'Health', 'bayanihan_hours': 2},
    ]);
    expect(result.categories, {'Environment': 2, 'Health': 1});
    expect(result.credit, const Duration(hours: 3, minutes: 30));
  });

  test('distinguishes empty attendance from unavailable event credit', () {
    final empty = ResidentHomeData.summarizeParticipation([]);
    expect(empty.categories, isEmpty);
    expect(empty.credit, Duration.zero);
    final incomplete = ResidentHomeData.summarizeParticipation([null]);
    expect(incomplete.categories, {'Uncategorized': 1});
    expect(incomplete.credit, isNull);
  });
}
