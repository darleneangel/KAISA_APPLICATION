import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../shared/repositories/membership_intake_repository.dart';
import '../widgets/kaisa_resident_design.dart';

Future<({String statement, String skills, MembershipDocument? document})?>
showMembershipApplication(
  BuildContext context,
  String name,
  MembershipIntake requirements,
) => showDialog(
  context: context,
  builder: (_) =>
      _MembershipApplicationDialog(name: name, requirements: requirements),
);

class _MembershipApplicationDialog extends StatefulWidget {
  const _MembershipApplicationDialog({
    required this.name,
    required this.requirements,
  });

  final String name;
  final MembershipIntake requirements;

  @override
  State<_MembershipApplicationDialog> createState() =>
      _MembershipApplicationDialogState();
}

class _MembershipApplicationDialogState
    extends State<_MembershipApplicationDialog> {
  final _statement = TextEditingController();
  final _skills = TextEditingController();
  MembershipDocument? _document;
  bool _picking = false;
  String? _documentError;

  Future<void> _pickDocument() async {
    setState(() {
      _picking = true;
      _documentError = null;
    });
    try {
      final document = await const MembershipIntakeRepository().pickDocument();
      if (mounted && document != null) setState(() => _document = document);
    } on FormatException catch (error) {
      if (mounted) setState(() => _documentError = error.message);
    } catch (_) {
      if (mounted) setState(() => _documentError = 'Unable to open that file.');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  void dispose() {
    _statement.dispose();
    _skills.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final requirements = widget.requirements;
    return AlertDialog(
      title: Text('Request to join ${widget.name}?'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('The organization will review your application.'),
              if (requirements.note.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(requirements.note),
              ],
              if (requirements.fileRequired) ...[
                const SizedBox(height: 10),
                Text('Required document: ${requirements.documentName}'),
                const Text('PDF, JPG, or PNG, up to 5 MB'),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _picking ? null : _pickDocument,
                  icon: const Icon(Icons.upload_file),
                  label: Text(
                    _document == null ? 'Choose document' : 'Replace document',
                  ),
                ),
                if (_document case final document?) Text(document.name),
                if (_documentError case final error?)
                  Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
              if (requirements.formUrl != null) ...[
                const SizedBox(height: 10),
                const Text(
                  'Complete the required Google Form from your pending application after you submit.',
                ),
              ],
              const SizedBox(height: 16),
              TextField(
                controller: _statement,
                maxLength: 2000,
                minLines: 2,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'Application statement (optional)',
                  border: OutlineInputBorder(),
                ),
              ),
              TextField(
                controller: _skills,
                maxLength: 300,
                decoration: const InputDecoration(
                  labelText: 'Relevant skills (optional)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed:
              _picking || (requirements.fileRequired && _document == null)
              ? null
              : () => Navigator.of(context).pop((
                  statement: _statement.text.trim(),
                  skills: _skills.text.trim(),
                  document: _document,
                )),
          child: const Text('Submit request'),
        ),
      ],
    );
  }
}

class MembershipApplicationPanel extends StatefulWidget {
  const MembershipApplicationPanel({
    super.key,
    required this.organizationId,
    required this.onRefresh,
  });

  final String organizationId;
  final Future<void> Function() onRefresh;

  @override
  State<MembershipApplicationPanel> createState() =>
      _MembershipApplicationPanelState();
}

class _MembershipApplicationPanelState
    extends State<MembershipApplicationPanel> {
  final _repository = const MembershipIntakeRepository();
  late Future<MembershipIntake?> _application = _repository.residentApplication(
    widget.organizationId,
  );
  bool _busy = false;

  Future<void> _save(
    Future<bool> Function() operation,
    String successMessage,
  ) async {
    setState(() => _busy = true);
    try {
      if (!await operation() || !mounted) return;
      _message(successMessage);
      setState(
        () => _application = _repository.residentApplication(
          widget.organizationId,
        ),
      );
    } on FormatException catch (error) {
      _message(error.message);
    } catch (_) {
      _message('Unable to update your application. Refresh and try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _message(String message) {
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _openForm(String link) async {
    try {
      final uri = MembershipIntake.googleFormUri(link);
      if (uri != null &&
          await launchUrl(uri, mode: LaunchMode.externalApplication))
        return;
    } catch (_) {
      // Keep the application open for another attempt.
    }
    _message('Unable to open the Google Form.');
  }

  @override
  Widget build(BuildContext context) => KaisaResidentCard(
    child: FutureBuilder<MembershipIntake?>(
      future: _application,
      builder: (context, snapshot) {
        final intake = snapshot.data;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.schedule_outlined),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Membership request pending',
                    style: KaisaTypography.heading(
                      const TextStyle(fontSize: 18),
                    ),
                  ),
                ),
                IconButton(
                  onPressed: _busy ? null : widget.onRefresh,
                  tooltip: 'Refresh membership status',
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
            if (snapshot.connectionState == ConnectionState.waiting)
              const LinearProgressIndicator()
            else if (snapshot.hasError)
              const Text('Unable to load application requirements.')
            else if (intake == null || !intake.hasRequirements)
              const Text('The organization is reviewing your request.')
            else ...[
              if (intake.note.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(intake.note),
                ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (intake.fileRequired)
                    if (intake.documents.isNotEmpty)
                      Chip(
                        avatar: const Icon(Icons.check),
                        label: Text('${intake.documentName} submitted'),
                      )
                    else
                      OutlinedButton.icon(
                        onPressed: _busy
                            ? null
                            : () => _save(() async {
                                final document = await _repository
                                    .pickDocument();
                                if (document == null || !mounted) return false;
                                await _repository.uploadDocument(
                                  intake,
                                  document,
                                );
                                return true;
                              }, '${intake.documentName} submitted.'),
                        icon: const Icon(Icons.upload_file),
                        label: Text('Upload ${intake.documentName}'),
                      ),
                  if (intake.formUrl case final link?)
                    OutlinedButton.icon(
                      onPressed: () => _openForm(link),
                      icon: const Icon(Icons.open_in_new),
                      label: const Text('Open Google Form'),
                    ),
                  if (intake.formUrl != null && !intake.formConfirmed)
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => _save(() async {
                              await _repository.confirmForm(intake);
                              return true;
                            }, 'Form confirmation recorded.'),
                      child: const Text('I submitted the form'),
                    ),
                  if (intake.formConfirmed)
                    const Chip(
                      avatar: Icon(Icons.check),
                      label: Text('Form marked submitted'),
                    ),
                ],
              ),
              if (_busy) const LinearProgressIndicator(),
            ],
          ],
        );
      },
    ),
  );
}
