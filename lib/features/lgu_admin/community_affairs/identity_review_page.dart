import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../shared/repositories/verification_case_repository.dart';
import 'verification_review_design.dart';

/// Review for the fictional verification workspace.
class IdentityReviewPage extends StatefulWidget {
  const IdentityReviewPage({
    super.key,
    required this.applicationId,
    this.asDialog = false,
  });

  final String applicationId;
  final bool asDialog;

  @override
  State<IdentityReviewPage> createState() => _IdentityReviewPageState();
}

class _IdentityReviewPageState extends State<IdentityReviewPage> {
  final _repo = VerificationCaseRepository.instance;
  final _reason = TextEditingController();
  final _checklist = [false, false, false];
  String _decision = 'Resubmission';
  String? _notice;
  bool _saving = false;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  void _back() {
    if (widget.asDialog) {
      Navigator.pop(context);
    } else {
      context.go('/lgu-admin/verification/applications');
    }
  }

  Future<void> _submit() async {
    final app = _repo.find(widget.applicationId);
    if (app == null || !app.needsAction || app.archived || _saving) return;
    final decision = _decision;
    final reason = _reason.text.trim();
    if (decision == 'Approved' && _checklist.any((checked) => !checked)) {
      setState(
        () => _notice = 'Complete all checklist items before demo approval.',
      );
      return;
    }
    if (reason.length < 10) {
      setState(
        () =>
            _notice = 'Enter at least 10 characters explaining your decision.',
      );
      return;
    }
    setState(() {
      _notice = null;
      _saving = true;
    });
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('Confirm $decision?'),
        content: const Text(
          'This decision updates the fictional application locally.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (confirmed != true) {
      setState(() => _saving = false);
      return;
    }
    final saved = _repo.recordDecision(widget.applicationId, decision, reason);
    setState(() {
      _saving = false;
      if (!saved) {
        _notice = 'Decision was not saved. Check the application status.';
      }
    });
    if (saved) _back();
  }

  List<(String, String)> _facts(VerificationApplication app) {
    final date = MaterialLocalizations.of(
      context,
    ).formatMediumDate(app.submitted);
    final time = TimeOfDay.fromDateTime(app.submitted).format(context);
    return [
      ('Application ID', app.id),
      ('Request type', app.type),
      ('Purpose', app.purpose),
      ('Submission platform', app.platform),
      ('Submitted', '$date · $time'),
      ('Priority', app.priority),
      ('Status', app.status),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final app = _repo.find(widget.applicationId);
    final canReview = app != null && app.needsAction && !app.archived;
    return PopScope(
      canPop: !_saving,
      child: VerificationReviewDialog(
        title: app?.name ?? 'Identity & Credential Review',
        subtitle: app == null
            ? 'Fictional application'
            : '${app.id} · ${app.status} · Fictional application',
        onClose: () {
          if (!_saving) _back();
        },
        body: app == null
            ? const Text('Application not found in the demo queue.')
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  const VerificationNotice(
                    'Development preview. Decisions apply to fictional records.',
                  ),
                  LayoutBuilder(
                    builder: (context, bounds) {
                      final columns = bounds.maxWidth >= 480 ? 3 : 2;
                      const gap = 8.0;
                      final width =
                          (bounds.maxWidth - (columns - 1) * gap) / columns;
                      return Wrap(
                        spacing: gap,
                        runSpacing: gap,
                        children: [
                          for (final (label, value) in _facts(
                            app,
                          ).skip(1).take(5))
                            SizedBox(
                              width: width,
                              child: VerificationPanel(
                                tinted: true,
                                padding: const EdgeInsets.all(10),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      label,
                                      style: Theme.of(
                                        context,
                                      ).textTheme.bodySmall,
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      value,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                  Row(
                    children: [
                      for (final (index, label) in [
                        'ID evidence unavailable',
                        'Selfie evidence unavailable',
                      ].indexed) ...[
                        if (index > 0) const SizedBox(width: 8),
                        Expanded(
                          child: VerificationPanel(
                            tinted: true,
                            child: Column(
                              children: [
                                Icon(
                                  Icons.lock_outline,
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                                const SizedBox(height: 6),
                                Text(label, textAlign: TextAlign.center),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  VerificationPanel(
                    tinted: true,
                    padding: EdgeInsets.zero,
                    child: ExpansionTile(
                      leading: const Icon(Icons.info_outline),
                      title: const Text('View full application details'),
                      childrenPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                      ),
                      children: [VerificationFacts(fields: _facts(app))],
                    ),
                  ),
                  if (canReview) ...[
                    Text(
                      'Manual review decision',
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    for (final (index, label) in const [
                      'Submitted material was reviewed',
                      'Required fields are consistent',
                      'Applicable verification policy was checked',
                    ].indexed)
                      VerificationPanel(
                        padding: EdgeInsets.zero,
                        child: CheckboxListTile(
                          value: _checklist[index],
                          title: Text(label),
                          onChanged: _saving
                              ? null
                              : (value) => setState(
                                  () => _checklist[index] = value ?? false,
                                ),
                        ),
                      ),
                    DropdownButtonFormField<String>(
                      initialValue: _decision,
                      decoration: const InputDecoration(
                        labelText: 'Decision',
                        border: OutlineInputBorder(),
                      ),
                      items: [
                        for (final decision in const [
                          'Approved',
                          'Rejected',
                          'Resubmission',
                        ])
                          DropdownMenuItem(
                            value: decision,
                            child: Text(decision),
                          ),
                      ],
                      onChanged: _saving
                          ? null
                          : (value) =>
                                setState(() => _decision = value ?? _decision),
                    ),
                    TextField(
                      controller: _reason,
                      maxLines: 3,
                      maxLength: 400,
                      enabled: !_saving,
                      decoration: const InputDecoration(
                        labelText: 'Decision reason (min 10 characters)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ] else
                    const Text('This application is closed for review.'),
                ],
              ),
        feedback: _notice == null
            ? null
            : Text(
                _notice!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
        actions: [
          OutlinedButton(
            onPressed: _saving ? null : _back,
            child: Text(canReview ? 'Cancel' : 'Return to queue'),
          ),
          if (canReview)
            FilledButton.icon(
              onPressed: _saving ? null : _submit,
              icon: const Icon(Icons.check_circle_outline),
              label: const Text('Save decision'),
            ),
        ],
      ),
    );
  }
}
