import 'package:flutter/material.dart';

class VerificationSelfieSection extends StatelessWidget {
  const VerificationSelfieSection({
    super.key,
    required this.description,
    this.onFrontCapture,
    this.onPromptedCapture,
    this.frontCaptured = false,
    this.promptedCaptured = false,
    this.showPrompted = true,
  });

  final String description;
  final VoidCallback? onFrontCapture, onPromptedCapture;
  final bool frontCaptured, promptedCaptured, showPrompted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card.outlined(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            Row(
              spacing: 8,
              children: [
                Icon(
                  Icons.face_retouching_natural_outlined,
                  color: theme.colorScheme.primary,
                ),
                Expanded(
                  child: Text(
                    'Live selfie',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            Text(description),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: onFrontCapture,
                  icon: Icon(
                    frontCaptured
                        ? Icons.check_circle_outline
                        : Icons.camera_alt_outlined,
                  ),
                  label: Text(
                    frontCaptured
                        ? 'Retake front-facing selfie'
                        : 'Capture front-facing selfie',
                  ),
                ),
                if (showPrompted)
                  OutlinedButton.icon(
                    onPressed: onPromptedCapture,
                    icon: Icon(
                      promptedCaptured
                          ? Icons.check_circle_outline
                          : Icons.camera_alt_outlined,
                    ),
                    label: Text(
                      promptedCaptured
                          ? 'Retake prompted selfie'
                          : 'Capture prompted selfie',
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
