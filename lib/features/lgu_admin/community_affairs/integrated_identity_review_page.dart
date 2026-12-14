import 'package:flutter/material.dart';

import '../../resident/verification/integrated_identity_api.dart';
import '../../resident/verification/local_identity_api.dart';
import '../../resident/verification/local_identity_pages.dart';

class IntegratedIdentityReviewPage extends StatefulWidget {
  const IntegratedIdentityReviewPage({super.key});

  @override
  State<IntegratedIdentityReviewPage> createState() =>
      _IntegratedIdentityReviewPageState();
}

class _IntegratedIdentityReviewPageState
    extends State<IntegratedIdentityReviewPage> {
  final _api = const IntegratedIdentityApi();
  List<LocalVerificationCase>? _cases;
  bool _busy = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final cases = await _api.queue();
      if (mounted) setState(() => _cases = cases);
    } on LocalScreeningException catch (error) {
      if (!mounted) return;
      setState(() {
        _message = error.message;
        _cases = null;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _review(LocalVerificationCase item) async {
    if (_busy) return;
    var confirmed = false;
    final approve = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          scrollable: true,
          title: const Text('Review identity evidence'),
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            spacing: 9,
            children: [
              SelectableText('Application reference · ${item.id}'),
              Text(item.outcomeLabel),
              for (final (field, label) in const [
                ('quality', 'Image quality'),
                ('face_detection', 'Face detection'),
                ('comparison', 'Face comparison'),
                ('liveness', 'Selfie challenge'),
                ('ocr', 'ID text check'),
              ])
                Text(
                  '$label · ${verificationCheckLabel(item.screening[field])}',
                ),
              const Divider(),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  'I independently verified the identity evidence through the approved Community Affairs process.',
                ),
                value: confirmed,
                onChanged: (value) => update(() => confirmed = value ?? false),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Cancel'),
            ),
            OutlinedButton(
              onPressed: confirmed ? () => Navigator.pop(dialog, false) : null,
              child: const Text('Decline application'),
            ),
            FilledButton(
              onPressed: confirmed ? () => Navigator.pop(dialog, true) : null,
              child: const Text('Approve Tier 2'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || approve == null) return;
    setState(() => _busy = true);
    try {
      await _api.decide(item, approve: approve, evidenceChecked: confirmed);
    } on LocalScreeningException catch (error) {
      if (!mounted) return;
      setState(() => _message = error.message);
      return;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) => LocalVerificationFrame(
    title: 'Community Affairs Identity Review',
    actions: [
      IconButton(
        tooltip: 'Refresh applications',
        onPressed: _busy ? null : _load,
        icon: const Icon(Icons.refresh),
      ),
    ],
    children: [
      const Text(
        'Review the screening results alongside independently verified evidence before deciding on Tier 2.',
      ),
      if (_busy) const LinearProgressIndicator(),
      if (_message != null) Text(_message!),
      if (!_busy && _cases?.isEmpty == true)
        const Text('No screened applications are waiting for review.'),
      for (final item in _cases ?? const <LocalVerificationCase>[])
        Card(
          child: ListTile(
            leading: const Icon(Icons.fact_check_outlined),
            title: Text(item.idType),
            subtitle: Text(item.outcomeLabel),
            trailing: const Icon(Icons.chevron_right),
            onTap: _busy ? null : () => _review(item),
          ),
        ),
    ],
  );
}
