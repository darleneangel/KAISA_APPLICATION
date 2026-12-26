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

String reasonLabel(String code) => '$code — ${actionReasons[code]}';

String decisionReason(String code, String remarks) => [
  reasonLabel(code),
  if (remarks.trim().isNotEmpty) remarks.trim(),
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
  Widget build(BuildContext context) => DropdownButtonFormField<String>(
    key: ValueKey(codes.join()),
    initialValue: codes.contains(value) || value == "R10" ? value : null,
    isExpanded: true,
    decoration: const InputDecoration(labelText: 'Decision reason *'),
    hint: const Text('Select a reason'),
    items: [
      for (final code in [...codes, 'R10'])
        DropdownMenuItem(value: code, child: Text(reasonLabel(code))),
    ],
    onChanged: enabled ? onChanged : null,
    validator: (v) => v == null ? 'Select a reason.' : null,
  );
}
