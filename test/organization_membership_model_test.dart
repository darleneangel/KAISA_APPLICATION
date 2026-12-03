import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/shared/models/organization_membership_model.dart';

void main() {
  const organizationId = 'c93c2f68-9b51-4e78-8e61-67c22f44c55a';

  Map<String, dynamic> membershipFixture({
    String status = 'pending',
    String? reviewedAt,
  }) => {
    'id': '5c7d91d4-e834-4f82-9c78-5fb7a261ed3d',
    'organization_id': organizationId,
    'resident_id': 'a89295a6-a54c-48c4-b1c2-831f2ec73c09',
    'resident_name': 'Amina Reyes',
    'resident_email': 'amina@example.invalid',
    'requested_at': '2026-12-01T09:30:00Z',
    'status': status,
    'reviewed_at': reviewedAt,
  };

  test('maps a pending database membership without inventing review data', () {
    final membership = OrganizationMembership.fromJson(membershipFixture());

    expect(membership.organizationId, organizationId);
    expect(membership.residentName, 'Amina Reyes');
    expect(membership.residentEmail, 'amina@example.invalid');
    expect(membership.requestedAt, DateTime.utc(2026, 12, 1, 9, 30));
    expect(membership.status, MembershipStatus.pending);
    expect(membership.reviewedAt, isNull);
  });

  test('maps reviewed and withdrawn membership statuses', () {
    final approved = OrganizationMembership.fromJson(
      membershipFixture(status: 'approved', reviewedAt: '2026-12-02T10:00:00Z'),
    );
    final withdrawn = OrganizationMembership.fromJson(
      membershipFixture(status: 'withdrawn'),
    );

    expect(approved.status, MembershipStatus.approved);
    expect(approved.reviewedAt, DateTime.utc(2026, 12, 2, 10));
    expect(withdrawn.status, MembershipStatus.withdrawn);
    expect(withdrawn.status.label, 'Withdrawn');
  });

  test('rejects malformed or unknown membership data', () {
    expect(
      () =>
          OrganizationMembership.fromJson(membershipFixture(status: 'unknown')),
      throwsFormatException,
    );

    final invalidDate = membershipFixture()..['requested_at'] = 'not-a-date';
    expect(
      () => OrganizationMembership.fromJson(invalidDate),
      throwsFormatException,
    );
  });
}
