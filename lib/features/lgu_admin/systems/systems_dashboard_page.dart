import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/database_reconciler.dart';
import 'account_management_dialogs.dart';
import 'security_incident_widgets.dart';

class LguItDashboardPage extends StatefulWidget {
  const LguItDashboardPage({super.key});

  @override
  State<LguItDashboardPage> createState() => _LguItDashboardPageState();
}

class _LguItDashboardPageState extends State<LguItDashboardPage> {
  DatabaseReconciler? _sync;
  Map? _summary;
  bool _loading = true, _error = false;

  @override
  void initState() {
    super.initState();
    final client = Supabase.instance.client;
    _sync = DatabaseReconciler(
      client: client,
      tables: const {},
      refresh: () async {
        if (!_loading) await _load(background: true);
      },
      visible: () => mounted && ModalRoute.isCurrentOf(context) != false,
    );
    unawaited(_load());
  }

  @override
  void dispose() {
    _sync?.dispose();
    super.dispose();
  }

  Future<void> _load({bool background = false}) async {
    if (!background) setState(() => _loading = true);
    final client = Supabase.instance.client;
    final user = client.auth.currentUser?.id;
    try {
      final result = await client
          .rpc<Map<String, dynamic>>(
            'kaisa_systems_incident_list',
            params: {'p_limit': 1},
          )
          .timeout(const Duration(seconds: 20));
      if (!mounted) return;
      if (user == null ||
          client.auth.currentUser?.id != user ||
          result['summary'] is! Map) {
        throw StateError('Invalid incident summary');
      }
      setState(() {
        _summary = result['summary'] as Map;
        _error = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _summary = null;
        _error = true;
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => AccountDesign(
    child: Builder(
      builder: (context) {
        final theme = Theme.of(context);
        return ColoredBox(
          color: theme.colorScheme.surface,
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text('Systems Dashboard', style: theme.textTheme.headlineSmall),
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 8,
                children: [
                  Text(
                    'Security incident overview',
                    style: theme.textTheme.titleMedium,
                  ),
                  OutlinedButton.icon(
                    onPressed: _loading ? null : _load,
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('Refresh'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (_loading)
                const LinearProgressIndicator()
              else if (_error)
                const Text('Unable to load the security incident summary.')
              else if (_summary case final summary?) ...[
                IncidentMetrics(summary: summary),
                if (summary['critical_active'] case final num count) ...[
                  const SizedBox(height: 12),
                  Text('Active critical incidents: ${count.toInt()}'),
                ],
              ],
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton(
                  onPressed: () => context.go('/lgu-admin/it/security'),
                  child: const Text('Open Security Management'),
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}
