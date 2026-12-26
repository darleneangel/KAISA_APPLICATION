import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/organization_membership_model.dart';

class OrganizationMembershipRepository {
  OrganizationMembershipRepository._();

  static final OrganizationMembershipRepository instance =
      OrganizationMembershipRepository._();

  final SupabaseClient _client = Supabase.instance.client;

  Future<List<OrganizationMembership>> forOrganization(
    String organizationId,
  ) async {
    if (organizationId.trim().isEmpty) {
      throw ArgumentError.value(
        organizationId,
        'organizationId',
        'An organization is required.',
      );
    }

    final result = await _client.rpc(
      'kaisa_org_admin_memberships',
      params: {'p_organization_id': organizationId},
    );
    if (result is! List) {
      throw const FormatException('The membership list response is malformed.');
    }
    return result
        .map(
          (row) => OrganizationMembership.fromJson(
            Map<String, dynamic>.from(row as Map),
          ),
        )
        .toList();
  }

  Future<void> reviewMembership({
    required String membershipId,
    required String organizationId,
    required MembershipStatus decision,
    required String reason,
    String? intakeId,
  }) async {
    if (decision != MembershipStatus.approved &&
        decision != MembershipStatus.rejected) {
      throw ArgumentError.value(
        decision,
        'decision',
        'Membership decisions must be approved or rejected.',
      );
    }

    await _client.rpc(
      'kaisa_org_admin_review_membership',
      params: {
        'p_membership_id': membershipId,
        'p_organization_id': organizationId,
        'p_decision': decision.name,
        'p_reason': reason,
        'p_intake_id': intakeId,
      },
    );
  }
}
