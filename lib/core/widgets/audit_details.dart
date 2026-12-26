import 'package:flutter/material.dart';

class AuditDetails extends StatelessWidget {
  const AuditDetails(this.fields, {super.key});
  final List<(String, String?)> fields;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      scrollable: true,
      title: const Text('Audit Record Details'),
      content: SizedBox(
        width: 550,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (label, value) in fields)
              if (value != null && value.trim().isNotEmpty) ...[
                Text(
                  label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 4),
                SelectableText(value),
                const Divider(height: 20),
              ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

List<(String, String?)> auditReasonFields(String? value) {
  if (value == null || value.trim().isEmpty) return [];
  final match = RegExp(
    r'^(R\d\d — [^:]+)(?::\s*([\s\S]+))?$',
  ).firstMatch(value);
  return match == null
      ? [('Recorded details', value)]
      : [('Decision reason', match[1]), ('Additional remarks', match[2])];
}
