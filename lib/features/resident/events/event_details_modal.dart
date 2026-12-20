import 'package:flutter/material.dart';

import 'kaisa_events_repository.dart';

const _dark = Color(0xFF00301B);

const _gold = Color(0xFFFDBC19);
const _alreadyReported = 'Event already reported.';
typedef PrivateReportSubmitter =
    Future<PrivateReportSubmission> Function(
      String eventId,
      String category,
      String explanation,
    );

class EventDetailsModal extends StatelessWidget {
  const EventDetailsModal({
    super.key,
    required this.title,
    required this.coverAsset,
    this.coverImageUrl,
    required this.event,
    required this.info,
    required this.feedback,
    required this.loading,
    required this.error,
    required this.retry,
    required this.registrationLabel,
    required this.register,
    this.openOrganizer,
    this.loadReportStatus,
    this.submitReport,
  });

  final String title;
  final String? coverAsset;
  final String? coverImageUrl;
  final KaisaEvent? event;
  final Map<String, dynamic>? info;
  final List<Map<String, dynamic>>? feedback;
  final bool loading;
  final String? error;
  final VoidCallback retry;
  final String registrationLabel;
  final VoidCallback? register;
  final VoidCallback? openOrganizer;
  final Future<PrivateReportStatus> Function(String)? loadReportStatus;
  final PrivateReportSubmitter? submitReport;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final data = event;
    final strings = MaterialLocalizations.of(context);
    DateTime manila(DateTime timestamp) =>
        timestamp.toUtc().add(const Duration(hours: 8));
    String time(DateTime timestamp) =>
        strings.formatTimeOfDay(TimeOfDay.fromDateTime(manila(timestamp)));
    final briefing = _parseBriefing(info?['instructions'] as String?);
    final contact = [
      info?['contact_name'] as String?,
      info?['contact_email'] as String?,
    ].whereType<String>().where((value) => value.trim().isNotEmpty).join('\n');
    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: Stack(
        children: [
          ListView(
            children: [
              Container(
                height: 220,
                constraints: const BoxConstraints(minHeight: 200),
                color: _dark,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (coverImageUrl case final imageUrl?)
                      Image.network(
                        imageUrl,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      )
                    else if (coverAsset case final asset?)
                      Image.asset(
                        asset,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0x5500301B), _dark],
                        ),
                      ),
                    ),
                    Align(
                      alignment: AlignmentDirectional.bottomStart,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(24, 60, 24, 24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (data != null)
                              Text(
                                data.category,
                                style: const TextStyle(
                                  color: _gold,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            const SizedBox(height: 8),
                            Text(
                              title,
                              style: Theme.of(context).textTheme.headlineLarge
                                  ?.copyWith(color: Colors.white, fontSize: 25),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (loading)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (error != null || data == null)
                ListTile(
                  title: Text(error ?? 'This event is no longer available.'),
                  trailing: TextButton(
                    onPressed: retry,
                    child: const Text('Retry'),
                  ),
                )
              else ...[
                Material(
                  color: Theme.of(context).colorScheme.surface,
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                    leading: Icon(
                      Icons.groups_outlined,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                    title: Text(
                      data.organization,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurface,
                        decoration: openOrganizer == null
                            ? null
                            : TextDecoration.underline,
                      ),
                    ),
                    subtitle: const Text('Organized by'),
                    trailing: openOrganizer == null
                        ? null
                        : Icon(
                            Icons.chevron_right,
                            color: Theme.of(context).colorScheme.onSurface,
                          ),
                    onTap: openOrganizer,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _ModalPanel(
                        title: 'Date, schedule & assembly venue',
                        children: [
                          LayoutBuilder(
                            builder: (context, constraints) {
                              final width = constraints.maxWidth >= 650
                                  ? (constraints.maxWidth - 24) / 3
                                  : constraints.maxWidth;
                              return Wrap(
                                spacing: 12,
                                runSpacing: 6,
                                children: [
                                  for (final item in [
                                    (
                                      Icons.calendar_today_outlined,
                                      'Date',
                                      strings.formatFullDate(
                                        manila(data.startsAt),
                                      ),
                                    ),
                                    (
                                      Icons.schedule_outlined,
                                      'Schedule',
                                      '${time(data.startsAt)} – ${time(data.endsAt)} PHT',
                                    ),
                                    (
                                      Icons.place_outlined,
                                      'Assembly venue',
                                      data.assemblyVenue.isNotEmpty
                                          ? data.assemblyVenue
                                          : briefing['Assembly venue'] ??
                                                data.location,
                                    ),
                                  ])
                                    SizedBox(
                                      width: width,
                                      child: Material(
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.surfaceContainerHigh,
                                        borderRadius: BorderRadius.circular(8),
                                        child: ListTile(
                                          leading: Icon(
                                            item.$1,
                                            color: Theme.of(
                                              context,
                                            ).colorScheme.onSurface,
                                          ),
                                          title: Text(item.$2),
                                          subtitle: Text(item.$3),
                                        ),
                                      ),
                                    ),
                                ],
                              );
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      _FeedbackPanel(feedback: feedback),
                      const SizedBox(height: 16),
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final briefingPanel = _ModalPanel(
                            title: 'Event description & Bayanihan objectives',
                            children: [
                              Text(
                                data.description.isEmpty
                                    ? 'No description provided.'
                                    : data.description,
                              ),
                              if (data.objectives.isNotEmpty) ...[
                                const Divider(height: 24),
                                Row(
                                  children: [
                                    Icon(
                                      Icons.flag_outlined,
                                      size: 17,
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.onSurface,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Bayanihan objectives',
                                        style: Theme.of(
                                          context,
                                        ).textTheme.titleSmall,
                                      ),
                                    ),
                                  ],
                                ),
                                Text(data.objectives),
                              ],
                              for (final section in [
                                ('Goals', Icons.flag_outlined),
                                ('Intended participants', Icons.people_outline),
                                (
                                  'Required attire or items to bring',
                                  Icons.checkroom_outlined,
                                ),
                                ('Important instructions', Icons.info_outline),
                              ])
                                if (section.$1 != 'Goals' ||
                                    data.objectives.isEmpty) ...[
                                  const Divider(height: 24),
                                  Row(
                                    children: [
                                      Icon(
                                        section.$2,
                                        size: 17,
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.onSurface,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          section.$1,
                                          style: Theme.of(
                                            context,
                                          ).textTheme.titleSmall,
                                        ),
                                      ),
                                    ],
                                  ),
                                  Text(
                                    briefing[section.$1] ??
                                        'No information provided.',
                                  ),
                                ],
                            ],
                          );
                          final actions = _ModalPanel(
                            title: 'Event participation',
                            children: [
                              for (final section in [
                                (
                                  'Registration requirements',
                                  Icons.how_to_reg_outlined,
                                ),
                                (
                                  'Attendance requirements',
                                  Icons.fact_check_outlined,
                                ),
                              ])
                                if (briefing[section.$1]
                                    case final requirement?)
                                  DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: colors.tertiaryContainer,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.all(10),
                                      child: Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Icon(
                                            section.$2,
                                            size: 18,
                                            color: colors.onTertiaryContainer,
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              '${section.$1}\n$requirement',
                                              style: TextStyle(
                                                color:
                                                    colors.onTertiaryContainer,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                              if (data.registrationMode == 'none')
                                const Text(
                                  'Online registration is not required for this event.',
                                )
                              else ...[
                                Text(
                                  '${data.registeredCount} of ${data.capacity} registered',
                                ),
                                LinearProgressIndicator(
                                  value: data.capacity > 0
                                      ? (data.registeredCount / data.capacity)
                                            .clamp(0.0, 1.0)
                                      : 0,
                                  color: colors.primary,
                                  backgroundColor: Theme.of(
                                    context,
                                  ).colorScheme.surfaceContainerHigh,
                                ),
                                if (data.audience == 'Members only')
                                  const Text(
                                    'Registration is limited to approved organization members.',
                                  ),
                                if (data.registrationForm.isNotEmpty) ...[
                                  const Divider(),
                                  Text(
                                    'Required registration form · '
                                    '${data.registrationForm.length} question(s)',
                                    style: Theme.of(
                                      context,
                                    ).textTheme.titleSmall,
                                  ),
                                  for (final field in data.registrationForm)
                                    Text(
                                      '• ${field['label'] ?? 'Question'}'
                                      '${field['required'] == true ? ' (required)' : ''}',
                                    ),
                                ],
                                FilledButton(
                                  onPressed: register,
                                  child: Text(registrationLabel),
                                ),
                              ],
                              if (contact.isNotEmpty) ...[
                                const Divider(),
                                Text(
                                  'Event coordinator',
                                  style: Theme.of(context).textTheme.titleSmall,
                                ),
                                SelectableText(contact),
                              ],
                              const Divider(),
                              _PrivateReportAction(
                                key: ValueKey(data.id),
                                event: data,
                                loadStatus: loadReportStatus,
                                submit: submitReport,
                              ),
                            ],
                          );
                          if (constraints.maxWidth < 690) {
                            return Column(
                              children: [
                                briefingPanel,
                                const SizedBox(height: 16),
                                actions,
                              ],
                            );
                          }
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(flex: 3, child: briefingPanel),
                              const SizedBox(width: 16),
                              Expanded(flex: 2, child: actions),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
          PositionedDirectional(
            top: 12,
            end: 12,
            child: IconButton.filled(
              style: IconButton.styleFrom(
                backgroundColor: _dark,
                foregroundColor: Colors.white,
              ),
              tooltip: 'Close event details',
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close),
            ),
          ),
        ],
      ),
    );
  }
}

Map<String, String> _parseBriefing(String? value) {
  final text = value?.trim() ?? '';
  if (text.isEmpty) return {};
  final sections = RegExp(
    r'^(Assembly venue|Goals|Intended participants|Required attire or items to bring|Important instructions|Sample ratings|Registration requirements|Attendance requirements):[ \t]*',
    multiLine: true,
  ).allMatches(text).toList();
  if (sections.isEmpty) return {'Important instructions': text};
  return {
    if (sections.first.start > 0)
      'Important instructions': text.substring(0, sections.first.start).trim(),
    for (var i = 0; i < sections.length; i++)
      sections[i].group(1)!: text
          .substring(
            sections[i].end,
            i + 1 < sections.length ? sections[i + 1].start : text.length,
          )
          .trim(),
  };
}

class _ModalPanel extends StatelessWidget {
  const _ModalPanel({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Text(
          title,
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
        ...children,
      ],
    ),
  );
}

class _FeedbackPanel extends StatelessWidget {
  const _FeedbackPanel({required this.feedback});

  final List<Map<String, dynamic>>? feedback;

  @override
  Widget build(BuildContext context) {
    final reviews = feedback ?? const <Map<String, dynamic>>[];
    final scores = reviews.map((review) => review['rating'] as num).toList();
    final average = scores.isEmpty
        ? 0.0
        : scores.fold<num>(0, (total, score) => total + score) / scores.length;
    return _ModalPanel(
      title: 'Event ratings & verified participant feedback',
      children: [
        if (scores.isNotEmpty)
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _RatingStars(rating: average),
              Text(
                '${average.toStringAsFixed(1)} / 5 · ${scores.length} verified',
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ],
          ),
        if (reviews.isEmpty)
          Text(
            feedback == null
                ? 'Verified feedback is currently unavailable.'
                : 'No verified feedback yet.',
          )
        else ...[
          for (final review in reviews) ...[
            const Divider(),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              children: [
                _RatingStars(rating: (review['rating'] as num).toDouble()),
                Icon(
                  Icons.verified_outlined,
                  color: Theme.of(context).colorScheme.onSurface,
                  size: 15,
                ),
                const Text('Verified participant'),
              ],
            ),
            Text(review['feedback'] as String),
          ],
        ],
      ],
    );
  }
}

class _RatingStars extends StatelessWidget {
  const _RatingStars({required this.rating});

  final double rating;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '${rating.toStringAsFixed(1)} out of 5 stars',
    child: ExcludeSemantics(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var position = 1; position <= 5; position++)
            Icon(
              rating >= position
                  ? Icons.star_rounded
                  : rating >= position - .5
                  ? Icons.star_half_rounded
                  : Icons.star_outline_rounded,
              color: (Theme.of(context).brightness == Brightness.dark
                  ? _gold
                  : const Color(0xFF946900)),
              size: 17,
            ),
        ],
      ),
    ),
  );
}

class _PrivateReportAction extends StatefulWidget {
  const _PrivateReportAction({
    super.key,
    required this.event,
    this.loadStatus,
    this.submit,
  });

  final KaisaEvent event;
  final Future<PrivateReportStatus> Function(String)? loadStatus;
  final PrivateReportSubmitter? submit;

  @override
  State<_PrivateReportAction> createState() => _PrivateReportActionState();
}

class _PrivateReportActionState extends State<_PrivateReportAction> {
  PrivateReportStatus? _status;
  bool _checking = true;
  bool _dialogOpen = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    setState(() => _checking = true);
    try {
      final load =
          widget.loadStatus ??
          KaisaEventsRepository.instance.getPrivateReportStatus;
      final status = await load(widget.event.id);
      if (mounted) setState(() => _status = status);
    } catch (_) {
      if (mounted) setState(() => _status = null);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _open() async {
    if (_dialogOpen || _checking || _status != PrivateReportStatus.eligible) {
      return;
    }
    setState(() => _dialogOpen = true);
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PrivateReportDialog(
        event: widget.event,
        submit:
            widget.submit ?? KaisaEventsRepository.instance.submitPrivateReport,
        onReported: () {
          if (mounted) {
            setState(() => _status = PrivateReportStatus.alreadyReported);
          }
        },
      ),
    );
    if (mounted) setState(() => _dialogOpen = false);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      OutlinedButton.icon(
        icon: const Icon(Icons.flag_outlined),
        style: OutlinedButton.styleFrom(
          foregroundColor: Theme.of(context).colorScheme.error,
        ),
        onPressed:
            !_checking &&
                !_dialogOpen &&
                _status == PrivateReportStatus.eligible
            ? _open
            : null,
        label: Text(
          _status == PrivateReportStatus.alreadyReported
              ? _alreadyReported
              : 'Submit private report',
        ),
      ),
      if (!_checking && _status == PrivateReportStatus.ineligible)
        const Text('Tier 2 verification is required to report this event.'),
      if (!_checking && _status == null)
        TextButton(
          onPressed: _check,
          child: const Text('Could not check reporting status. Retry'),
        ),
    ],
  );
}

class _PrivateReportDialog extends StatefulWidget {
  const _PrivateReportDialog({
    required this.event,
    required this.submit,
    required this.onReported,
  });

  final KaisaEvent event;
  final PrivateReportSubmitter submit;
  final VoidCallback onReported;

  @override
  State<_PrivateReportDialog> createState() => _PrivateReportDialogState();
}

class _PrivateReportDialogState extends State<_PrivateReportDialog> {
  final _description = TextEditingController();
  String? _category;
  String? _error;
  bool _busy = false;
  PrivateReportSubmission? _result;

  @override
  void dispose() {
    _description.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || _result != null) return;
    final category = _category;
    final explanation = _description.text.trim();
    if (category == null || explanation.length < 10) {
      setState(
        () => _error = 'Choose a category and enter at least 10 characters.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.submit(
        widget.event.id,
        category,
        explanation,
      );
      if (mounted) {
        widget.onReported();
        setState(() => _result = result);
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Could not submit the report. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: AlertDialog(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      icon: Icon(
        Icons.flag_outlined,
        color: Theme.of(context).colorScheme.error,
      ),
      title: const Text('Submit private report'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: 12,
            children: [
              Text(widget.event.title),
              if (_result == PrivateReportSubmission.submitted)
                const Text('Your report was submitted for private review.')
              else if (_result == PrivateReportSubmission.alreadyReported)
                const Text(_alreadyReported)
              else ...[
                const Text(
                  'Your report is sent privately to KAISA Operations.',
                ),
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Report category',
                  ),
                  items: [
                    for (final category in const [
                      'Misleading information',
                      'Inappropriate content',
                      'Fraudulent or suspicious activity',
                      'Unauthorized activity',
                      'Harassment or discrimination',
                      'Safety concerns',
                      'Other',
                    ])
                      DropdownMenuItem(
                        value: category,
                        child: Text(category, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: _busy
                      ? null
                      : (value) => setState(() => _category = value),
                ),
                TextField(
                  controller: _description,
                  enabled: !_busy,
                  minLines: 3,
                  maxLines: 6,
                  maxLength: 2000,
                  decoration: const InputDecoration(labelText: 'Explanation'),
                ),
                if (_error != null)
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(_result != null ? 'Close' : 'Cancel'),
        ),
        if (_result == null)
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: _busy ? null : _submit,
            child: Text(_busy ? 'Submitting…' : 'File private report'),
          ),
      ],
    ),
  );
}
