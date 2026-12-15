import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final _supabaseUrl =
    Platform.environment['SUPABASE_URL'] ??
    const String.fromEnvironment('SUPABASE_URL');
final _supabaseKey =
    Platform.environment['SUPABASE_ANON_KEY'] ??
    const String.fromEnvironment('SUPABASE_ANON_KEY');
final _testEmail = Platform.environment['KAISA_SUPABASE_TEST_EMAIL'] ?? '';
final _testPassword =
    Platform.environment['KAISA_SUPABASE_TEST_PASSWORD'] ?? '';
final _organizationId =
    Platform.environment['KAISA_SUPABASE_TEST_ORGANIZATION_ID'] ?? '';

String? get _configurationError {
  final missing = <String>[
    if (_supabaseUrl.isEmpty) 'SUPABASE_URL',
    if (_supabaseKey.isEmpty) 'SUPABASE_ANON_KEY',
    if (_testEmail.isEmpty) 'KAISA_SUPABASE_TEST_EMAIL',
    if (_testPassword.isEmpty) 'KAISA_SUPABASE_TEST_PASSWORD',
    if (_organizationId.isEmpty) 'KAISA_SUPABASE_TEST_ORGANIZATION_ID',
  ];
  return missing.isEmpty
      ? null
      : 'Live Supabase test requires: ${missing.join(', ')}';
}

String _dateParam(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';

List<Map<String, dynamic>> _rows(Object? value) {
  if (value is! List) return [];
  return value.map((row) => Map<String, dynamic>.from(row as Map)).toList();
}

Map<String, dynamic> _map(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'fetches reports and attendance from the live Supabase project',
    skip: _configurationError,
    () async {
      SharedPreferences.setMockInitialValues({});
      await Supabase.initialize(
        url: _supabaseUrl,
        publishableKey: _supabaseKey,
        authOptions: const FlutterAuthClientOptions(
          autoRefreshToken: false,
          localStorage: EmptyLocalStorage(),
        ),
      );

      final client = Supabase.instance.client;
      try {
        final auth = await client.auth.signInWithPassword(
          email: _testEmail,
          password: _testPassword,
        );
        expect(auth.user, isNotNull);

        final to = DateTime.now();
        final from = to.subtract(const Duration(days: 89));
        final reportParams = {
          'p_organization_id': _organizationId,
          'p_from': _dateParam(from),
          'p_to': _dateParam(to),
          'p_event_id': null,
          'p_event_status': 'all',
        };
        final report = _map(
          await client.rpc('kaisa_admin_reports_v4', params: reportParams),
        );

        expect(report['event_summary'], isA<List>());
        expect(report['metrics'], isA<Map>());
        expect(report['attendance_trend'], isA<List>());
        expect(report['category_summary'], isA<List>());
        expect(report['recent_feedback'], isA<List>());
        expect(report['rating_distribution'], isA<List>());

        final attendance = _map(
          await client.rpc(
            'kaisa_admin_report_attendance_v4',
            params: {
              ...reportParams,
              'p_status': 'all',
              'p_offset': 0,
              'p_limit': 25,
            },
          ),
        );
        final events = _rows(report['event_summary']);
        final attendanceRows = _rows(attendance['rows']);
        final eventIds = events.map((event) => '${event['event_id']}').toSet();

        expect(attendance['total'], isA<num>());
        expect(attendanceRows.length, lessThanOrEqualTo(25));
        expect(
          attendanceRows.every(
            (row) =>
                eventIds.contains('${row['event_id']}') &&
                row.containsKey('attendance_at') &&
                !row.containsKey('checked_out_at'),
          ),
          isTrue,
        );
      } finally {
        if (client.auth.currentSession != null) {
          await client.auth.signOut();
        }
        await Supabase.instance.dispose();
      }
    },
  );
}
