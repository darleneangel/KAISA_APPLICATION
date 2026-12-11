import 'package:flutter/material.dart';

import '../../resident/verification/local_identity_api.dart';
import '../../resident/verification/local_identity_pages.dart';

class LocalIdentityReviewPage extends StatefulWidget {
  const LocalIdentityReviewPage({super.key});

  @override
  State<LocalIdentityReviewPage> createState() =>
      _LocalIdentityReviewPageState();
}

class _LocalIdentityReviewPageState extends State<LocalIdentityReviewPage> {
  final _api = LocalIdentityApi.reviewer;
  List<LocalVerificationCase> _cases = const [];
  bool _busy = false;
  String? _notice;

  Future<void> _work(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      await action();
    } on LocalScreeningException catch (error) {
      if (mounted) setState(() => _notice = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _load() async {
    final cases = await _api.queue();
    if (mounted) setState(() => _cases = cases);
  }

  void _connect(String token) => _work(() async {
    _api.connect(token);
    try {
      await _load();
    } catch (_) {
      _api.disconnect();
      rethrow;
    }
  });

  void _review(LocalVerificationCase item) => _work(() async {
    final history = await _api.audit(item.id);
    if (!mounted) return;
    final decision = await showDialog<String>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: const Text('Review screening case'),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 6,
              children: [
                Text('${item.idType} · ${item.outcomeLabel}'),
                for (final (field, label) in const [
                  ('quality', 'Image quality'),
                  ('face_detection', 'Face detection'),
                  ('comparison', 'Face comparison'),
                  ('liveness', 'Selfie challenge'),
                ])
                  Text('$label: ${_readable(item.screening[field])}'),
                const Divider(),
                const Text('Audit history'),
                for (final event in history)
                  Text(
                    '${_readable(event['actor'])} · ${_readable(event['action'])}',
                  ),
              ],
            ),
          ),
          for (final (value, label) in const [
            ('request_recapture', 'Request new capture'),
            ('escalate_for_policy_review', 'Refer for policy review'),
            ('record_manual_review', 'Record review completed'),
          ])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialog, value),
              child: Text(label),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (!mounted || decision == null) return;
    await _api.decide(item.id, decision);
    await _load();
    if (mounted) setState(() => _notice = 'Review decision recorded.');
  });

  String _readable(Object? code) =>
      code is String ? code.replaceAll('_', ' ') : 'Unavailable';

  @override
  Widget build(BuildContext context) => LocalVerificationFrame(
    title: 'Community Affairs Screening Queue',
    children: [
      const Text(
        'Local review workspace. Flagged screenings appear first. Review decisions record the next step in the lab case.',
      ),
      if (!_api.connected)
        LocalLabTokenField(onConnect: _connect, busy: _busy)
      else ...[
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.tonalIcon(
            onPressed: _busy ? null : () => _work(_load),
            icon: const Icon(Icons.refresh),
            label: const Text('Refresh queue'),
          ),
        ),
        if (_cases.isEmpty && !_busy)
          const Text('There are no cases waiting for review.'),
        for (final item in _cases)
          Card(
            child: ListTile(
              title: Text(item.outcomeLabel),
              subtitle: Text('${item.idType} · ${item.id.substring(0, 8)}'),
              trailing: const Icon(Icons.chevron_right),
              enabled: !_busy,
              onTap: () => _review(item),
            ),
          ),
      ],
      if (_busy)
        const LinearProgressIndicator(semanticsLabel: 'Loading review cases'),
      if (_notice != null) Text(_notice!),
    ],
  );
}
