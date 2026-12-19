import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

enum HealthService {
  authentication('Supabase Authentication', 'Authenticated user lookup'),
  database(
    'PostgreSQL Database API',
    'Authenticated PostgreSQL RPC round trip',
  ),
  storage('Supabase Storage', 'Read-only list in an empty diagnostic prefix'),
  realtime(
    'Supabase Realtime',
    'Authenticated channel join scoped to your profile',
  );

  const HealthService(this.label, this.method);
  final String label;
  final String method;
}

enum HealthStatus {
  operational('Operational'),
  degraded('Degraded'),
  unavailable('Unavailable'),
  notChecked('Not Checked');

  const HealthStatus(this.label);
  final String label;
}

class HealthReading {
  const HealthReading({
    required this.service,
    required this.checkedAt,
    required this.elapsed,
    required this.status,
    this.summary,
  });

  final HealthService service;
  final DateTime checkedAt;
  final Duration elapsed;
  final HealthStatus status;
  final String? summary;

  bool get succeeded =>
      status == HealthStatus.operational || status == HealthStatus.degraded;

  String get responseTime =>
      succeeded ? '${elapsed.inMilliseconds} ms' : '\u2014';
}

class HealthProbe {
  HealthProbe(
    Future<void> Function(HealthService) check, {
    bool Function()? hasSession,
    this.timeout = const Duration(seconds: 6),
  }) : _check = check,
       _hasSession = hasSession ?? _always;

  factory HealthProbe.supabase(SupabaseClient client) {
    final checks = _SupabaseChecks(client);
    return HealthProbe(
      checks.run,
      hasSession: () => client.auth.currentSession != null,
    );
  }

  static const slowThreshold = Duration(milliseconds: 500);
  final Duration timeout;
  final Future<void> Function(HealthService) _check;
  final bool Function() _hasSession;

  static bool _always() => true;

  Future<HealthReading> run(HealthService service) async {
    final watch = Stopwatch()..start();
    var status = HealthStatus.unavailable;
    String? summary;
    try {
      if (!_hasSession()) {
        status = HealthStatus.notChecked;
        summary = 'A current administrator session is required.';
      } else {
        await _check(service).timeout(timeout);
        status = watch.elapsed > slowThreshold
            ? HealthStatus.degraded
            : HealthStatus.operational;
        if (status == HealthStatus.degraded) {
          summary =
              'The check succeeded but exceeded the 500 ms responsiveness threshold.';
        }
      }
    } on TimeoutException {
      summary = 'No response within ${timeout.inMilliseconds} ms.';
    } on AuthException {
      summary = 'The authentication request failed. Check the current session.';
    } on PostgrestException catch (error) {
      summary = error.code == '42501' || error.code == 'PGRST301'
          ? 'The database declined the current session.'
          : 'The database API could not complete the request.';
    } on StorageException {
      summary = 'Storage did not complete the scoped read check.';
    } on _ChannelJoinFailed {
      summary = 'Realtime did not accept the scoped channel subscription.';
    } catch (_) {
      summary = 'The application could not complete the connectivity check.';
    }
    watch.stop();
    return HealthReading(
      service: service,
      checkedAt: DateTime.now(),
      elapsed: watch.elapsed,
      status: status,
      summary: summary,
    );
  }
}

class _ChannelJoinFailed implements Exception {}

class _SupabaseChecks {
  _SupabaseChecks(this.client);
  final SupabaseClient client;

  Future<void> run(HealthService service) async {
    final id = client.auth.currentUser?.id;
    if (id == null) throw const AuthException('Session required');
    switch (service) {
      case HealthService.authentication:
        final response = await client.auth.getUser();
        if (response.user?.id != id) {
          throw const AuthException('Session changed');
        }
      case HealthService.database:
        await client.rpc<void>('kaisa_systems_lifecycle_pre_request');
      case HealthService.storage:
        await client.storage
            .from('kaisa-avatars')
            .list(
              path:
                  '$id/.kaisa-health/${DateTime.now().microsecondsSinceEpoch}',
              searchOptions: const SearchOptions(limit: 1),
            );
      case HealthService.realtime:
        await _join(id);
    }
  }

  Future<void> _join(String id) async {
    final result = Completer<void>();
    final channel = client.channel(
      'kaisa-health-${DateTime.now().microsecondsSinceEpoch}',
    );
    try {
      // Join only. The app writes no fixture and ignores any event payload.
      channel
          .onPostgresChanges(
            event: PostgresChangeEvent.update,
            schema: 'public',
            table: 'resident_profiles',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'user_id',
              value: id,
            ),
            callback: (_) {},
          )
          .subscribe((status, _) {
            if (result.isCompleted) return;
            switch (status) {
              case RealtimeSubscribeStatus.subscribed:
                result.complete();
              case RealtimeSubscribeStatus.timedOut:
                result.completeError(TimeoutException('Realtime join'));
              case RealtimeSubscribeStatus.channelError:
              case RealtimeSubscribeStatus.closed:
                result.completeError(_ChannelJoinFailed());
            }
          }, const Duration(seconds: 5));
      await result.future.timeout(const Duration(seconds: 6));
    } finally {
      // Do not include leave time in the connectivity measurement.
      unawaited(
        client
            .removeChannel(channel)
            .then<void>((_) {}, onError: (Object _) {}),
      );
    }
  }
}

/// The dashboard and System Health share the latest measurements from the
/// signed-in app session. A refresh of the browser starts a new measurement set.
class SystemsHealthSession extends ChangeNotifier {
  SystemsHealthSession._(SupabaseClient client)
    : _owner = client.auth.currentSession?.user.id {
    client.auth.onAuthStateChange.listen((event) {
      final owner = event.session?.user.id;
      if (event.event == AuthChangeEvent.signedOut || owner != _owner) {
        _latest.clear();
        _successes.clear();
        _history.clear();
        _generation++;
        _owner = owner;
        notifyListeners();
      }
    });
  }

  static final _sessions = Expando<SystemsHealthSession>();
  static SystemsHealthSession forClient(SupabaseClient client) =>
      _sessions[client] ??= SystemsHealthSession._(client);

  static const historyLimit = 40;
  String? _owner;
  int _generation = 0;
  int get generation => _generation;
  final _history = <HealthReading>[];
  List<HealthReading> get history => List.unmodifiable(_history);
  final _latest = <HealthService, HealthReading>{};
  final _successes = <HealthService, HealthReading>{};

  Map<HealthService, HealthReading> get latest => Map.unmodifiable(_latest);
  Map<HealthService, HealthReading> get successes =>
      Map.unmodifiable(_successes);

  void record(String? owner, int generation, HealthReading reading) {
    if (owner == null ||
        _owner != owner ||
        _generation != generation ||
        reading.status == HealthStatus.notChecked) {
      return;
    }
    _latest[reading.service] = reading;
    if (reading.succeeded) _successes[reading.service] = reading;
    _history.insert(0, reading);
    if (_history.length > historyLimit) _history.removeLast();
    notifyListeners();
  }
}
