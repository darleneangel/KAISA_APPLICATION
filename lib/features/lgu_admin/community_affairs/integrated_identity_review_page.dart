import '../../../core/search/search_query.dart';
import 'package:flutter/material.dart';

import '../../resident/verification/integrated_identity_api.dart';
import '../../resident/verification/local_identity_api.dart';
import '../../resident/widgets/kaisa_resident_design.dart';
import 'verification_review_design.dart';

class IntegratedIdentityReviewPage extends StatefulWidget {
  const IntegratedIdentityReviewPage({
    super.key,
    this.api = const IntegratedIdentityApi(),
  });

  final IntegratedIdentityApi api;

  @override
  State<IntegratedIdentityReviewPage> createState() =>
      _IntegratedIdentityReviewPageState();
}

class _IntegratedIdentityReviewPageState
    extends State<IntegratedIdentityReviewPage> {
  final _search = TextEditingController();
  List<LocalVerificationCase>? _cases;
  bool _busy = false;
  String? _message;
  String? _outcome;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({String? confirmation}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
      _cases = null;
    });
    try {
      final cases = await widget.api.queue();
      if (!mounted) return;
      setState(() {
        _cases = cases;
        _message = confirmation;
      });
    } on LocalScreeningException catch (error) {
      if (mounted) setState(() => _message = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _submitted(LocalVerificationCase item) {
    final date = item.submittedAt.toUtc().add(const Duration(hours: 8));
    final day = MaterialLocalizations.of(context).formatMediumDate(date);
    return '$day · ${TimeOfDay.fromDateTime(date).format(context)} PHT';
  }

  List<(String, String)> _facts(LocalVerificationCase item) => [
    ('Application ID', item.id),
    ('Request', 'Resident Tier 2'),
    ('ID type', item.idType),
    ('Submitted', _submitted(item)),
    ('Screening outcome', item.outcomeLabel),
    ('Status', item.statusLabel),
  ];

  Future<void> _summary(LocalVerificationCase item) async {
    if (_busy) return;
    final openReview = await showDialog<bool>(
      context: context,
      builder: (dialog) => VerificationReviewDialog(
        title: 'Application Summary',
        subtitle: item.statusLabel,
        width: 560,
        onClose: () => Navigator.pop(dialog),
        body: VerificationFacts(fields: _facts(item)),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Close'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(dialog, true),
            icon: const Icon(Icons.arrow_forward, size: 17),
            label: const Text('Open Review'),
          ),
        ],
      ),
    );
    if (!mounted || openReview != true || _busy) return;
    await _review(item);
  }

  Future<void> _review(LocalVerificationCase item) async {
    final approve = await showDialog<bool>(
      context: context,
      builder: (_) => _IntegratedReviewDialog(item: item, facts: _facts(item)),
    );
    if (!mounted || approve == null || _busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await widget.api.decide(item, approve: approve, evidenceChecked: true);
    } on LocalScreeningException catch (error) {
      if (mounted) setState(() => _message = error.message);
      return;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (mounted) await _load(confirmation: 'Review decision recorded.');
  }

  @override
  Widget build(BuildContext context) {
    final cases = _cases ?? const [];
    final query = _search.text.trim().toLowerCase();
    final visible = cases
        .where(
          (item) =>
              (_outcome == null || item.outcome == _outcome) &&
              SearchQuery(query).matches(['${item.id} ${item.idType}']),
        )
        .toList();
    final theme = KaisaTypography.homeTheme(context);
    final color = theme.colorScheme;
    return Theme(
      data: theme,
      child: ColoredBox(
        color: theme.brightness == Brightness.light
            ? const Color(0xFFF9F9FF)
            : theme.scaffoldBackgroundColor,
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            padding: const EdgeInsets.all(20),
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1250),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 14,
                    children: [
                      Text(
                        'KAISA / LGU VERIFICATION',
                        style: TextStyle(
                          color: color.primary,
                          fontWeight: FontWeight.w700,
                          fontSize: 11,
                          letterSpacing: .8,
                        ),
                      ),
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 12,
                        runSpacing: 8,
                        children: [
                          Text(
                            'Verification Applications',
                            style: theme.textTheme.headlineLarge,
                          ),
                          OutlinedButton.icon(
                            onPressed: _busy ? null : _load,
                            icon: const Icon(Icons.refresh),
                            label: const Text('Refresh queue'),
                          ),
                        ],
                      ),
                      const VerificationNotice(
                        'Review screening outcomes and independently confirm identity evidence before submitting a Tier 2 decision.',
                      ),
                      if (_busy) const LinearProgressIndicator(),
                      if (_message != null)
                        Semantics(
                          liveRegion: true,
                          child: VerificationNotice(_message!),
                        ),
                      if (_cases != null) ...[
                        Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          children: [
                            for (final (label, count) in [
                              ('In review queue', cases.length),
                              (
                                'Screening passed',
                                cases
                                    .where((item) => item.outcome == 'passed')
                                    .length,
                              ),
                              (
                                'Needs manual review',
                                cases
                                    .where(
                                      (item) =>
                                          item.outcome == 'review_required',
                                    )
                                    .length,
                              ),
                            ])
                              VerificationPanel(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '$count',
                                      style: KaisaTypography.metric(
                                        TextStyle(
                                          color: color.primary,
                                          fontSize: 24,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    Text(label),
                                  ],
                                ),
                              ),
                          ],
                        ),
                        VerificationPanel(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            spacing: 10,
                            children: [
                              Text(
                                'Find applications',
                                style: theme.textTheme.titleLarge,
                              ),
                              TextField(
                                controller: _search,
                                onChanged: (_) => setState(() {}),
                                decoration: const InputDecoration(
                                  prefixIcon: Icon(Icons.search),
                                  hintText: 'Search application ID or ID type',
                                  border: OutlineInputBorder(),
                                ),
                              ),
                              Wrap(
                                spacing: 8,
                                children: [
                                  for (final (String? outcome, String label)
                                      in [
                                        (null, 'All outcomes'),
                                        ('passed', 'Screening passed'),
                                        (
                                          'review_required',
                                          'Needs manual review',
                                        ),
                                        ('retry_required', 'Capture retry'),
                                        (
                                          'processing_error',
                                          'Processing error',
                                        ),
                                      ])
                                    ChoiceChip(
                                      label: Text(label),
                                      selected: _outcome == outcome,
                                      onSelected: (_) =>
                                          setState(() => _outcome = outcome),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        VerificationPanel(
                          padding: EdgeInsets.zero,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Padding(
                                padding: const EdgeInsets.all(14),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Application directory',
                                      style: theme.textTheme.titleLarge,
                                    ),
                                    Text(
                                      '${visible.length} matching applications',
                                      style: theme.textTheme.bodySmall,
                                    ),
                                  ],
                                ),
                              ),
                              if (visible.isEmpty)
                                const Padding(
                                  padding: EdgeInsets.all(14),
                                  child: Text(
                                    'No screened applications match this view.',
                                  ),
                                ),
                              for (final item in visible) ...[
                                const Divider(height: 1),
                                ListTile(
                                  leading: Icon(
                                    Icons.badge_outlined,
                                    color: color.primary,
                                  ),
                                  title: Text(item.idType),
                                  subtitle: Text(
                                    '${item.outcomeLabel}\n${_submitted(item)}',
                                  ),
                                  isThreeLine: true,
                                  trailing: const Icon(Icons.chevron_right),
                                  onTap: _busy ? null : () => _summary(item),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _IntegratedReviewDialog extends StatefulWidget {
  const _IntegratedReviewDialog({required this.item, required this.facts});
  final LocalVerificationCase item;
  final List<(String, String)> facts;

  @override
  State<_IntegratedReviewDialog> createState() =>
      _IntegratedReviewDialogState();
}

class _IntegratedReviewDialogState extends State<_IntegratedReviewDialog> {
  bool _confirmed = false;
  bool? _approve;

  @override
  Widget build(BuildContext context) => VerificationReviewDialog(
    title: 'Identity & Credential Review',
    subtitle: widget.item.statusLabel,
    onClose: () => Navigator.pop(context),
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        VerificationPanel(
          padding: EdgeInsets.zero,
          tinted: true,
          child: ExpansionTile(
            initiallyExpanded: true,
            title: const Text('Application details'),
            childrenPadding: const EdgeInsets.symmetric(horizontal: 14),
            children: [VerificationFacts(fields: widget.facts)],
          ),
        ),
        VerificationPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Screening checks',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              VerificationFacts(
                fields: [
                  for (final (field, label) in const [
                    ('quality', 'Image quality'),
                    ('face_detection', 'Face detection'),
                    ('comparison', 'Face comparison'),
                    ('liveness', 'Selfie challenge'),
                    ('ocr', 'ID text check'),
                  ])
                    (
                      label,
                      verificationCheckLabel(widget.item.screening[field]),
                    ),
                ],
              ),
            ],
          ),
        ),
        Text(
          'Manual review decision',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        VerificationPanel(
          padding: EdgeInsets.zero,
          child: CheckboxListTile(
            title: const Text(
              'I independently verified the identity evidence through the approved Community Affairs process.',
            ),
            value: _confirmed,
            onChanged: (value) => setState(() => _confirmed = value ?? false),
          ),
        ),
        DropdownButtonFormField<bool>(
          decoration: const InputDecoration(
            labelText: 'Decision',
            border: OutlineInputBorder(),
          ),
          items: const [
            DropdownMenuItem(value: true, child: Text('Approve Tier 2')),
            DropdownMenuItem(value: false, child: Text('Decline application')),
          ],
          onChanged: (value) => setState(() => _approve = value),
        ),
      ],
    ),
    actions: [
      OutlinedButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _confirmed && _approve != null
            ? () => Navigator.pop(context, _approve)
            : null,
        child: const Text('Save decision'),
      ),
    ],
  );
}
