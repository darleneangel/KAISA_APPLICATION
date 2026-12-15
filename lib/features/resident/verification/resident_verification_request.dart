import 'package:supabase_flutter/supabase_flutter.dart';

enum ResidentVerificationDecision {
  pending,
  approved,
  rejected;

  String get label => switch (this) {
    pending => 'Pending',
    approved => 'Approved',
    rejected => 'Rejected',
  };
}

class ResidentVerificationRequest {
  const ResidentVerificationRequest({
    required this.decision,
    this.submittedAt,
    this.reviewedAt,
    this.reason,
  });

  final ResidentVerificationDecision decision;
  final DateTime? submittedAt;
  final DateTime? reviewedAt;
  final String? reason;

  static Future<ResidentVerificationRequest?> latest(
    SupabaseClient client,
  ) async {
    final account = client.auth.currentUser;
    if (account == null)
      throw StateError('Verification requires a signed-in resident.');

    final row = await client
        .from('kaisa_identity_requests')
        .select('status, submitted_at, reviewed_at, review_note')
        .eq('user_id', account.id)
        .order('submitted_at', ascending: false)
        .order('id', ascending: false)
        .limit(1)
        .maybeSingle();

    if (row == null) return null;
    return ResidentVerificationRequest(
      decision: ResidentVerificationDecision.values.byName(
        row['status'] as String,
      ),
      submittedAt: DateTime.tryParse('${row['submitted_at']}'),
      reason: row['review_note'] as String?,
      reviewedAt: DateTime.tryParse('${row['reviewed_at']}'),
    );
  }
}
