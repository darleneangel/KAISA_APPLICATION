import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/database_reconciler.dart';
import '../../../core/theme/kaisa_responsive_layout.dart';
import '../widgets/kaisa_resident_hero.dart';
import 'integrated_identity_api.dart';
import 'local_identity_api.dart';
import 'local_identity_pages.dart';
import 'resident_verification_request.dart';

typedef ResidentVerificationStatus = ({
  ResidentVerificationRequest? request,
  bool? tier2,
});

class VerificationStatusPage extends StatelessWidget {
  const VerificationStatusPage({super.key, this.loadStatus});

  final Future<ResidentVerificationStatus> Function()? loadStatus;

  @override
  Widget build(BuildContext context) => localIdentityLabEnabled
      ? const LocalResidentStatusPage()
      : integratedIdentityEnabled
      ? const LocalResidentStatusPage(appIntegrated: true)
      : _ResidentVerificationStatusPage(
          loadStatus: loadStatus ?? _loadStatus,
          synchronize: loadStatus == null,
        );

  static Future<ResidentVerificationStatus> _loadStatus() async {
    final client = Supabase.instance.client;
    Future<bool?> loadTier() async {
      try {
        return await client.rpc('kaisa_is_tier2') as bool?;
      } catch (_) {
        // The request can still be shown when the separate tier lookup fails.
        return null;
      }
    }

    final (request, tier2) = await (
      ResidentVerificationRequest.latest(client),
      loadTier(),
    ).wait;
    return (request: request, tier2: tier2);
  }
}

class _ResidentVerificationStatusPage extends StatefulWidget {
  const _ResidentVerificationStatusPage({
    required this.loadStatus,
    required this.synchronize,
  });
  final bool synchronize;

  final Future<ResidentVerificationStatus> Function() loadStatus;

  @override
  State<_ResidentVerificationStatusPage> createState() =>
      _ResidentVerificationStatusPageState();
}

class _ResidentVerificationStatusPageState
    extends State<_ResidentVerificationStatusPage> {
  late Future<ResidentVerificationStatus> _status;
  DatabaseReconciler? _reconciler;

  @override
  void initState() {
    super.initState();
    _status = widget.loadStatus();
    if (widget.synchronize) {
      final client = Supabase.instance.client;
      final user = client.auth.currentUser?.id;
      if (user != null) {
        _reconciler = DatabaseReconciler(
          client: client,
          tables: {
            'kaisa_notifications': PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'recipient_id',
              value: user,
            ),
            'kaisa_entitlements': PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'user_id',
              value: user,
            ),
          },
          refresh: _refresh,
          visible: () => mounted && ModalRoute.isCurrentOf(context) != false,
        );
      }
    }
  }

  @override
  void dispose() {
    _reconciler?.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final request = widget.loadStatus();
    setState(() {
      _status = request;
    });
    try {
      await request;
    } catch (_) {
      // FutureBuilder displays the error and a retry action.
    }
  }

  void _back() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/resident/profile');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: BackButton(onPressed: _back),
      title: const Text('Verification Status'),
    ),
    body: SafeArea(
      top: false,
      child: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            KaisaAdaptiveContent(
              maxWidth: 760,
              verticalPadding: 22,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 20,
                children: [
                  const KaisaResidentHero(
                    eyebrow: 'Account status',
                    title: 'Identity verification',
                    subtitle:
                        'Track the latest decision on your Tier 2 request.',
                    icon: Icons.shield_outlined,
                  ),
                  FutureBuilder<ResidentVerificationStatus>(
                    future: _status,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const _StatusPanel(
                          children: [
                            Text('Checking verification status…'),
                            LinearProgressIndicator(
                              semanticsLabel: 'Loading verification status',
                            ),
                          ],
                        );
                      }
                      if (snapshot.hasError || !snapshot.hasData) {
                        return _StatusPanel(
                          children: [
                            Text(
                              'Verification status unavailable',
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            const Text(
                              'Check your connection and try refreshing.',
                            ),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: FilledButton.tonalIcon(
                                onPressed: _refresh,
                                icon: const Icon(Icons.refresh),
                                label: const Text('Retry'),
                              ),
                            ),
                          ],
                        );
                      }
                      return _RequestStatus(
                        status: snapshot.requireData,
                        onRefresh: _refresh,
                      );
                    },
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: () => context.go('/resident/profile'),
                      icon: const Icon(Icons.person_outline),
                      label: const Text('Back to Profile'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _RequestStatus extends StatelessWidget {
  const _RequestStatus({required this.status, required this.onRefresh});

  final ResidentVerificationStatus status;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final request = status.request;
    final decision = request?.decision;
    final scheme = Theme.of(context).colorScheme;
    final (title, description, icon, tone) = switch (decision) {
      ResidentVerificationDecision.pending => (
        'Verification Pending',
        'Your request is awaiting review. You can keep using KAISA in the meantime.',
        Icons.hourglass_top_rounded,
        scheme.primary,
      ),
      ResidentVerificationDecision.approved => (
        'Identity Verified',
        'An authorized reviewer approved your identity verification request.',
        Icons.verified_outlined,
        scheme.primary,
      ),
      ResidentVerificationDecision.rejected => (
        'Verification Unsuccessful',
        'You can submit a new request with a clear photo of your government-issued ID.',
        Icons.info_outline_rounded,
        scheme.error,
      ),
      null => (
        'No verification request yet',
        'Start identity verification when you are ready to submit your government-issued ID.',
        Icons.badge_outlined,
        scheme.primary,
      ),
    };
    final dateFormat = MaterialLocalizations.of(context);
    return _StatusPanel(
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            Icon(icon, color: tone, size: 32),
            Expanded(
              child: Text(
                title,
                style: Theme.of(
                  context,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
        Text(description),
        if (request != null || status.tier2 != null) const Divider(),
        if (decision != null)
          _StatusRow(label: 'Request status', value: decision.label),
        if (status.tier2 case final tier2?)
          _StatusRow(
            label: 'Current access',
            value: tier2 ? 'Tier 2' : 'Tier 1',
          ),
        if (request?.submittedAt case final date?)
          _StatusRow(
            label: 'Submitted',
            value: dateFormat.formatFullDate(date.toLocal()),
          ),
        if (request?.reason case final String reason
            when decision == ResidentVerificationDecision.rejected &&
                reason.trim().isNotEmpty)
          _StatusRow(label: 'Disapproval reason', value: reason),
        if (request?.reviewedAt case final date?)
          _StatusRow(
            label: 'Reviewed',
            value: dateFormat.formatFullDate(date.toLocal()),
          ),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            if (decision == null ||
                decision == ResidentVerificationDecision.rejected)
              FilledButton.icon(
                onPressed: () => context.go('/resident/identity-verification'),
                icon: const Icon(Icons.badge_outlined),
                label: Text(
                  decision == null ? 'Start verification' : 'Submit again',
                ),
              ),
            FilledButton.tonalIcon(
              onPressed: onRefresh,
              icon: const Icon(Icons.refresh),
              label: const Text('Refresh status'),
            ),
          ],
        ),
      ],
    );
  }
}

class _StatusPanel extends StatelessWidget {
  const _StatusPanel({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card.outlined(
      color: scheme.surface,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: children,
        ),
      ),
    );
  }
}

class _StatusRow extends StatelessWidget {
  const _StatusRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 12,
    children: [
      Expanded(
        child: Text(
          label,
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ),
      Expanded(
        flex: 2,
        child: Text(
          value,
          textAlign: TextAlign.end,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
    ],
  );
}
