import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kaisa_application/features/lgu_admin/systems/system_health_page.dart';
import 'package:kaisa_application/features/lgu_admin/systems/system_health_probe.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('classifies success, slowness, timeout, and no session', () async {
    final quick = HealthProbe((_) async {});
    final operational = await quick.run(HealthService.database);
    expect(operational.status, HealthStatus.operational);
    expect(operational.responseTime, endsWith(' ms'));

    final slow = HealthProbe(
      (_) => Future<void>.delayed(
        HealthProbe.slowThreshold + const Duration(milliseconds: 20),
      ),
    );
    expect(
      (await slow.run(HealthService.realtime)).status,
      HealthStatus.degraded,
    );

    final stalled = HealthProbe(
      (_) => Completer<void>().future,
      timeout: const Duration(milliseconds: 5),
    );
    final timedOut = await stalled.run(HealthService.storage);
    expect(timedOut.status, HealthStatus.unavailable);
    expect(timedOut.succeeded, isFalse);
    expect(timedOut.summary, startsWith('No response'));

    final signedOut = HealthProbe(
      (_) async => fail('No request should run'),
      hasSession: () => false,
    );
    expect(
      (await signedOut.run(HealthService.authentication)).status,
      HealthStatus.notChecked,
    );
  });

  testWidgets('runs four checks, sanitizes failures, and limits retries', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final calls = <HealthService>[];
    final probe = HealthProbe((service) async {
      calls.add(service);
      if (service == HealthService.storage) {
        throw const StorageException('Private request detail');
      }
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SystemHealthPage(probe: probe)),
      ),
    );
    expect(calls, isEmpty);
    await tester.tap(find.text('Run Health Checks'));
    await tester.pumpAndSettle();
    expect(calls, unorderedEquals(HealthService.values));
    expect(find.text('Private request detail'), findsNothing);
    expect(
      find.text('Storage did not complete the scoped read check.'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey(HealthService.storage)));
    await tester.pumpAndSettle();
    expect(find.text('SANITIZED ERROR DESCRIPTION'), findsOneWidget);
    final retry = find.widgetWithText(FilledButton, 'Retry Check');
    expect(tester.widget<FilledButton>(retry).onPressed, isNull);
    await tester.pump(const Duration(seconds: 15));
    expect(tester.widget<FilledButton>(retry).onPressed, isNotNull);
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(calls, hasLength(5));
    expect(calls.last, HealthService.storage);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('renders on a narrow viewport without starting probes', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SystemHealthPage(
            probe: HealthProbe(
              (_) async => fail('Dashboard must wait for user input'),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Run Health Checks'), findsOneWidget);
    expect(find.text('Service connectivity'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  test(
    'SDK probes use an authenticated, read-only RPC and scoped Storage prefix',
    () async {
      const uid = '11111111-1111-4111-8111-111111111111';
      final jwtClaims = base64Url.encode(
        utf8.encode(
          jsonEncode({
            'sub': uid,
            'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
          }),
        ),
      );
      final user = {
        'id': uid,
        'aud': 'authenticated',
        'app_metadata': <String, dynamic>{},
      };
      final calls = <http.Request>[];
      final client = SupabaseClient(
        'https://kaisa-test.invalid',
        'test-key',
        httpClient: MockClient((request) async {
          final Object? data;
          switch (request.url.path) {
            case '/auth/v1/token':
              data = {
                'access_token': 'e30.$jwtClaims.test',
                'token_type': 'bearer',
                'refresh_token': 'test-refresh',
                'expires_in': 3600,
                'user': user,
              };
            case '/auth/v1/logout':
              data = null;
            case '/auth/v1/user':
              calls.add(request);
              data = user;
            case '/rest/v1/rpc/kaisa_systems_lifecycle_pre_request':
              calls.add(request);
              data = null;
            case '/storage/v1/object/list/kaisa-avatars':
              calls.add(request);
              data = [];
            default:
              throw StateError('Unexpected probe endpoint');
          }
          return http.Response(
            jsonEncode(data),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }),
      );
      addTearDown(client.dispose);
      await client.auth.signInWithPassword(
        email: 'tester@example.invalid',
        password: 'test-password',
      );
      final probe = HealthProbe.supabase(client);
      final session = SystemsHealthSession.forClient(client);
      final generation = session.generation;
      for (final service in [
        HealthService.authentication,
        HealthService.database,
        HealthService.storage,
      ]) {
        final reading = await probe.run(service);
        session.record(uid, generation, reading);
        expect(
          reading.succeeded,
          isTrue,
          reason: '${service.label}: ${reading.summary}',
        );
      }
      final reopened = SystemsHealthSession.forClient(client);
      expect(reopened.history.map((r) => r.service), [
        HealthService.storage,
        HealthService.database,
        HealthService.authentication,
      ]);
      await client.auth.signOut();
      await Future<void>.delayed(Duration.zero);
      expect(reopened.history, isEmpty);
      expect(calls, hasLength(3));
      for (final call in calls) {
        expect(call.headers['authorization'], startsWith('Bearer e30.'));
      }
      final request = jsonDecode(calls.last.body) as Map<String, dynamic>;
      expect(request['prefix'], startsWith('$uid/.kaisa-health/'));
      expect(request['limit'], 1);
    },
  );
}
