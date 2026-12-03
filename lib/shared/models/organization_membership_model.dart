enum MembershipStatus { pending, approved, rejected, withdrawn }

extension MembershipStatusLabel on MembershipStatus {
  String get label {
    switch (this) {
      case MembershipStatus.pending:
        return 'Pending';
      case MembershipStatus.approved:
        return 'Approved';
      case MembershipStatus.rejected:
        return 'Rejected';
      case MembershipStatus.withdrawn:
        return 'Withdrawn';
    }
  }
}

class OrganizationMembership {
  final String id;
  final String organizationId;
  final String residentId;
  final String residentName;
  final String residentEmail;
  final DateTime requestedAt;
  final MembershipStatus status;
  final DateTime? reviewedAt;

  const OrganizationMembership({
    required this.id,
    required this.organizationId,
    required this.residentId,
    required this.residentName,
    required this.residentEmail,
    required this.requestedAt,
    this.status = MembershipStatus.pending,
    this.reviewedAt,
  });

  factory OrganizationMembership.fromJson(Map<String, dynamic> json) {
    String requiredString(String key) {
      final value = json[key];
      if (value is! String || value.trim().isEmpty) {
        throw FormatException('Membership response is missing "$key".');
      }
      return value;
    }

    DateTime requiredDate(String key) {
      final value = json[key];
      if (value is! String) {
        throw FormatException('Membership response is missing "$key".');
      }
      final date = DateTime.tryParse(value);
      if (date == null) {
        throw FormatException('Membership response has an invalid "$key".');
      }
      return date;
    }

    final rawStatus = requiredString('status');
    final status = MembershipStatus.values.where(
      (value) => value.name == rawStatus,
    );
    if (status.isEmpty) {
      throw FormatException('Membership response has an invalid status.');
    }

    final rawReviewedAt = json['reviewed_at'];
    final reviewedAt = rawReviewedAt == null
        ? null
        : rawReviewedAt is String
        ? DateTime.tryParse(rawReviewedAt)
        : null;
    if (rawReviewedAt != null && reviewedAt == null) {
      throw FormatException(
        'Membership response has an invalid "reviewed_at".',
      );
    }

    return OrganizationMembership(
      id: requiredString('id'),
      organizationId: requiredString('organization_id'),
      residentId: requiredString('resident_id'),
      residentName: requiredString('resident_name'),
      residentEmail: json['resident_email'] as String? ?? '',
      requestedAt: requiredDate('requested_at'),
      status: status.first,
      reviewedAt: reviewedAt,
    );
  }

  OrganizationMembership copyWith({
    MembershipStatus? status,
    DateTime? reviewedAt,
  }) {
    return OrganizationMembership(
      id: id,
      organizationId: organizationId,
      residentId: residentId,
      residentName: residentName,
      residentEmail: residentEmail,
      requestedAt: requestedAt,
      status: status ?? this.status,
      reviewedAt: reviewedAt ?? this.reviewedAt,
    );
  }
}
