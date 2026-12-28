import 'package:flutter/material.dart';

const actionReasons = <String, String>{
  'R01': 'Requirements complete',
  'R02': 'Incomplete requirements',
  'R03': 'Invalid or inconsistent information',
  'R04': 'Duplicate submission',
  'R05': 'Policy non-compliance',
  'R06': 'Unable to verify submitted information',
  'R07': 'Unauthorized activity',
  'R08': 'Requested by authorized party',
  'R09': 'Corrective action completed',
  'R10': 'Other reason',
};

const reasonDefinitions = <String, String>{
  'R01':
      'All required information and evidence are present. Use after checking the requirements for approval.',
  'R02':
      'One or more required items are missing. Use when the applicant must supply additional material.',
  'R03':
      'Submitted details are invalid or conflict with each other. Use when a correction is needed.',
  'R04':
      'The same request has already been submitted. Use after identifying the original record.',
  'R05':
      'An applicable policy or requirement may have been breached. Use to flag a concern for review or document a confirmed breach.',
  'R06':
      'Available evidence is insufficient to verify the claim. Use when checks cannot establish the facts.',
  'R07':
      'An activity lacks the necessary permission. Use after checking the applicable authorization.',
  'R08':
      'An authorized person requested the action. Use after verifying their authority and request.',
  'R09':
      'The required correction has been completed. Use after confirming the issue has been addressed.',
  'R10':
      'None of the listed reasons applies. Explain the decision factually and omit unnecessary personal details.',
};

String reasonLabel(String code) => '$code — ${actionReasons[code]}';

String decisionReason(String code, String remarks) => [
  reasonLabel(code),
  if (code == 'R10' && remarks.trim().isNotEmpty) remarks.trim(),
].join(': ');

class ActionReason extends StatelessWidget {
  const ActionReason({
    super.key,
    required this.codes,
    required this.onChanged,
    this.value,
    this.enabled = true,
  });
  final List<String> codes;
  final String? value;
  final bool enabled;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final available = {...codes, 'R10'};
    final selected = available.contains(value) ? value : null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String>(
          key: ValueKey(codes.join()),
          initialValue: selected,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Decision reason *',
            border: OutlineInputBorder(),
          ),
          hint: const Text('Select a reason'),
          items: [
            for (final code in available)
              DropdownMenuItem(
                value: code,
                child: Text(
                  actionReasons[code] ?? code,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: enabled ? onChanged : null,
          validator: (v) => v == null ? 'Select a reason.' : null,
        ),
        if (selected != null) ReasonDefinition(code: selected, asCard: true),
      ],
    );
  }
}

class ReasonDefinition extends StatelessWidget {
  const ReasonDefinition({super.key, required this.code, this.asCard = false});
  final String code;
  final bool asCard;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final definition = reasonDefinitions[code];
    if (definition == null) return const SizedBox.shrink();
    if (!asCard) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Text(
          '$definition\nAudit reference: $code',
          style: theme.textTheme.bodySmall,
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: colors.surfaceContainerLow,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: colors.outlineVariant),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.info_outline, size: 20, color: colors.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'What this reason means',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(definition, style: theme.textTheme.bodyMedium),
                  const SizedBox(height: 8),
                  Text(
                    'Audit reference: $code',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shared reference modal for administrator settings. This is presentation only
/// and does not change any reason identifier or recorded decision.
Future<void> showAdministrativeReasonCodesReference(BuildContext context) =>
    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final theme = Theme.of(dialogContext);
        final colors = theme.colorScheme;
        return Dialog(
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560, maxHeight: 720),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(
                  height: 5,
                  child: ColoredBox(color: Color(0xFFFBBB19)),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 8, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Administrative Reason Codes',
                          style: theme.textTheme.titleLarge?.copyWith(
                            color: colors.primary,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(dialogContext).pop(),
                        icon: Icon(Icons.close, color: colors.primary),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Use these standardized reasons to document administrative decisions consistently. Codes are retained as references in audit history.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                            height: 1.5,
                          ),
                        ),
                        const SizedBox(height: 18),
                        for (final entry in actionReasons.entries) ...[
                          Text(
                            reasonLabel(entry.key),
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: colors.primary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            reasonDefinitions[entry.key]!,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colors.onSurfaceVariant,
                              height: 1.5,
                            ),
                          ),
                          if (entry.key != 'R10') ...[
                            const SizedBox(height: 12),
                            const Divider(height: 1),
                            const SizedBox(height: 14),
                          ],
                        ],
                      ],
                    ),
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  child: TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    child: const Text('Close'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
