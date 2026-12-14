import 'package:flutter/material.dart';

import '../../../shared/repositories/membership_intake_repository.dart';

Future<MembershipIntake?> editMembershipRequirements(
  BuildContext context,
  MembershipIntake current, {
  required bool forApplicant,
}) => showDialog<MembershipIntake>(
  context: context,
  builder: (_) => _MembershipRequirementsDialog(
    current: current,
    forApplicant: forApplicant,
  ),
);

class _MembershipRequirementsDialog extends StatefulWidget {
  const _MembershipRequirementsDialog({
    required this.current,
    required this.forApplicant,
  });

  final MembershipIntake current;
  final bool forApplicant;

  @override
  State<_MembershipRequirementsDialog> createState() =>
      _MembershipRequirementsDialogState();
}

class _MembershipRequirementsDialogState
    extends State<_MembershipRequirementsDialog> {
  final _form = GlobalKey<FormState>();
  late final _note = TextEditingController(text: widget.current.note);
  late final _link = TextEditingController(text: widget.current.formUrl);
  late final _document = TextEditingController(
    text: widget.current.documentLabel,
  );
  late bool _hasRequirements =
      widget.forApplicant || widget.current.hasRequirements;
  late bool _file = widget.current.fileRequired;
  late bool _formRequested = widget.current.formUrl != null;

  @override
  void dispose() {
    _note.dispose();
    _link.dispose();
    _document.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.forApplicant
          ? 'Request additional files or form'
          : 'Requirements for new applications',
    ),
    content: SizedBox(
      width: 470,
      child: SingleChildScrollView(
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!widget.forApplicant)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Require additional items'),
                  subtitle: Text(
                    _hasRequirements
                        ? 'Choose what applicants need to provide.'
                        : 'Join requests go straight to the review queue.',
                  ),
                  value: _hasRequirements,
                  onChanged: (value) =>
                      setState(() => _hasRequirements = value),
                ),
              if (_hasRequirements) ...[
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Require a supporting file'),
                  subtitle: const Text('PDF, JPG, or PNG, up to 5 MB'),
                  value: _file,
                  onChanged: (value) => setState(() => _file = value ?? false),
                ),
                if (_file)
                  TextFormField(
                    controller: _document,
                    maxLength: 120,
                    decoration: const InputDecoration(
                      labelText: 'Required document name',
                      hintText: 'e.g. PhilSys ID or Barangay clearance',
                      border: OutlineInputBorder(),
                    ),
                    validator: (value) => (value ?? '').trim().isEmpty
                        ? 'Enter the name of the requested document.'
                        : null,
                  ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Include a Google Form'),
                  value: _formRequested,
                  onChanged: (value) =>
                      setState(() => _formRequested = value ?? false),
                ),
                if (_formRequested) ...[
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _link,
                    maxLength: 500,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                      labelText: 'Google Forms link',
                      border: OutlineInputBorder(),
                    ),
                    validator: (input) =>
                        MembershipIntake.googleFormUri(input ?? '') == null
                        ? 'Enter a valid Google Forms response link.'
                        : null,
                  ),
                ],
                const SizedBox(height: 12),
                TextFormField(
                  controller: _note,
                  maxLength: 1000,
                  minLines: 2,
                  maxLines: 5,
                  decoration: const InputDecoration(
                    labelText: 'Instructions / note to applicant',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton.icon(
        icon: const Icon(Icons.check_rounded),
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          Navigator.of(context).pop(
            !_hasRequirements
                ? const MembershipIntake()
                : MembershipIntake(
                    note: _note.text.trim(),
                    fileRequired: _file,
                    documentLabel: _file ? _document.text.trim() : '',
                    formUrl: _formRequested ? _link.text.trim() : null,
                  ),
          );
        },
        label: Text(
          widget.forApplicant ? 'Send to applicant' : 'Save requirements',
        ),
      ),
    ],
  );
}
