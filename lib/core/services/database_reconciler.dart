import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Re-fetches through the screen's existing authorized read path. Realtime
/// payloads are invalidation signals and are never merged into visible records.
class DatabaseReconciler with WidgetsBindingObserver {
  DatabaseReconciler({
    required SupabaseClient client,
    required Map<String, PostgresChangeFilter?> tables,
    required Future<void> Function() refresh,
    required bool Function() visible,
  }) : _client = client,
       _refresh = refresh,
       _visible = visible {
    WidgetsBinding.instance.addObserver(this);
    final user = client.auth.currentUser?.id;
    if (user == null) return;
    _watchingUser = user;
    if (tables.isNotEmpty) {
      final channel = client.channel('kaisa-reconcile-${_nextChannel++}');
      for (final entry in tables.entries) {
        channel.onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: entry.key,
          filter: entry.value,
          callback: (_) => _invalidate(),
        );
      }
      _channel = channel.subscribe((status, _) {
        if (status == RealtimeSubscribeStatus.subscribed) _invalidate();
      });
    }
    // Reconcile deletes, visibility changes and missed messages without
    // publishing unrestricted DELETE events or requiring a screen restart.
    _interval = Timer.periodic(const Duration(seconds: 60), (_) => _run());
  }

  static int _nextChannel = 0;
  final SupabaseClient _client;
  final Future<void> Function() _refresh;
  final bool Function() _visible;
  String? _watchingUser;
  RealtimeChannel? _channel;
  Timer? _interval, _debounce;
  bool _disposed = false, _running = false, _pending = false;

  void _invalidate() {
    if (_disposed || !_visible() || _debounce?.isActive == true) return;
    _debounce = Timer(const Duration(milliseconds: 450), _run);
  }

  Future<void> _run() async {
    if (_disposed ||
        _watchingUser == null ||
        !_visible() ||
        _watchingUser != _client.auth.currentUser?.id) {
      return;
    }
    if (_running) {
      _pending = true;
      return;
    }
    _running = true;
    try {
      await _refresh();
    } finally {
      _running = false;
      if (_pending) {
        _pending = false;
        _invalidate();
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _invalidate();
  }

  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _interval?.cancel();
    _debounce?.cancel();
    final channel = _channel;
    if (channel != null) unawaited(_client.removeChannel(channel));
  }
}
