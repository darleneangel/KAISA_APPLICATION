import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

typedef MembershipDocument = ({
  String name,
  Uint8List bytes,
  String extension,
  String mimeType,
});

class MembershipIntake {
  const MembershipIntake({
    this.id,
    this.note = '',
    this.fileRequired = false,
    this.documentLabel = '',
    this.formUrl,
    this.formConfirmed = false,
    this.statement = '',
    this.skills = '',
    this.barangay = '',
    this.tier2 = false,
    this.documents = const [],
  });

  final String? id, formUrl;
  final String note, statement, skills, barangay, documentLabel;
  final bool fileRequired, formConfirmed, tier2;
  final List<String> documents;

  bool get hasRequirements =>
      note.isNotEmpty || fileRequired || formUrl != null;
  String get documentName =>
      documentLabel.isEmpty ? 'Supporting document' : documentLabel;
  bool get complete =>
      (!fileRequired || documents.isNotEmpty) &&
      (formUrl == null || formConfirmed);

  factory MembershipIntake.fromJson(Map<String, dynamic> row) =>
      MembershipIntake(
        id: row['intake_id'] as String?,
        note: row['note'] as String? ?? '',
        fileRequired: row['file_required'] == true,
        documentLabel: row['document_label'] as String? ?? '',
        formUrl: row['form_url'] as String?,
        formConfirmed: row['form_confirmed'] == true,
        statement: row['statement'] as String? ?? '',
        skills: row['skills'] as String? ?? '',
        barangay: row['barangay'] as String? ?? '',
        tier2: row['tier2'] == true,
        documents: List<String>.from(row['documents'] as List? ?? const []),
      );

  static Uri? googleFormUri(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.hasPort ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment) {
      return null;
    }
    final path = uri.path;
    if ((uri.host == 'forms.gle' &&
            RegExp(r'^/[A-Za-z0-9_-]+$').hasMatch(path)) ||
        (uri.host == 'docs.google.com' &&
            RegExp(
              r'^/forms/d/(e/)?[A-Za-z0-9_-]+/viewform$',
            ).hasMatch(path))) {
      return uri;
    }
    return null;
  }
}

class MembershipIntakeRepository {
  const MembershipIntakeRepository();

  SupabaseClient get _db => Supabase.instance.client;
  StorageFileApi get _storage => _db.storage.from('kaisa-membership-documents');

  Future<MembershipIntake?> requirements(String organizationId) async {
    try {
      final rows = await _db
          .from('kaisa_org_membership_requirements')
          .select('note, file_required, document_label, form_url')
          .eq('organization_id', organizationId)
          .limit(1);
      // Reading a list preserves PostgREST's error code for a missing table.
      return rows.isEmpty
          ? const MembershipIntake()
          : MembershipIntake.fromJson(rows.single);
    } on PostgrestException catch (error) {
      if (error.code == 'PGRST205' ||
          error.code == '42P01' ||
          error.code == '404') {
        return null;
      }
      rethrow;
    }
  }

  Future<Map<String, MembershipIntake>> adminApplications(
    String organizationId,
  ) async {
    try {
      final rows =
          await _db.rpc(
                'kaisa_org_admin_membership_intake',
                params: {'p_organization_id': organizationId},
              )
              as List;
      return {
        for (final row in rows)
          row['membership_id'] as String: MembershipIntake.fromJson(
            Map<String, dynamic>.from(row as Map),
          ),
      };
    } on PostgrestException catch (error) {
      if (error.code == 'PGRST202') return const {};
      rethrow;
    }
  }

  Future<MembershipIntake?> residentApplication(String organizationId) async {
    try {
      final row = await _db.rpc(
        'kaisa_resident_membership_intake',
        params: {'p_organization_id': organizationId},
      );
      return row == null
          ? null
          : MembershipIntake.fromJson(Map<String, dynamic>.from(row as Map));
    } on PostgrestException catch (error) {
      if (error.code == 'PGRST202') return null;
      rethrow;
    }
  }

  Future<void> saveRequirements(
    String organizationId,
    MembershipIntake requirements, {
    String? membershipId,
    String? intakeId,
  }) async {
    await _db.rpc(
      'kaisa_org_admin_set_membership_requirements',
      params: {
        'p_organization_id': organizationId,
        'p_membership_id': membershipId,
        'p_intake_id': intakeId,
        'p_note': requirements.note,
        'p_file_required': requirements.fileRequired,
        'p_form_url': requirements.formUrl,
        'p_document_label': requirements.documentLabel,
      },
    );
  }

  Future<void> confirmForm(MembershipIntake application) async {
    await _db.rpc(
      'kaisa_confirm_membership_form',
      params: {
        'p_intake_id': application.id,
        'p_form_url': application.formUrl,
      },
    );
  }

  Future<MembershipDocument?> pickDocument() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'],
    );
    if (picked.isEmpty) return null;
    final file = picked.single;
    const maxBytes = 5 * 1024 * 1024;
    final content = BytesBuilder();
    await for (final chunk in file.readAsByteStream()) {
      if (content.length + chunk.length > maxBytes) {
        throw const FormatException('Choose a PDF, JPG, or PNG up to 5 MB.');
      }
      content.add(chunk);
    }
    final bytes = content.takeBytes();
    if (bytes.isEmpty) {
      throw const FormatException('Choose a PDF, JPG, or PNG up to 5 MB.');
    }

    bool startsWith(List<int> header) =>
        bytes.length >= header.length &&
        List.generate(
          header.length,
          (index) => bytes[index] == header[index],
        ).every((match) => match);
    final (extension, mimeType) = switch (bytes) {
      _ when startsWith([0x25, 0x50, 0x44, 0x46, 0x2D]) => (
        'pdf',
        'application/pdf',
      ),
      _ when startsWith([0xFF, 0xD8, 0xFF]) => ('jpg', 'image/jpeg'),
      _ when startsWith([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) => (
        'png',
        'image/png',
      ),
      _ => throw const FormatException('Choose a valid PDF, JPG, or PNG.'),
    };
    return (
      name: file.name,
      bytes: bytes,
      extension: extension,
      mimeType: mimeType,
    );
  }

  Future<void> uploadDocument(
    MembershipIntake application,
    MembershipDocument document,
  ) async {
    final id = application.id;
    if (id == null || !application.fileRequired) {
      throw StateError(
        'This application does not have an active document requirement.',
      );
    }
    await _storage.uploadBinary(
      '$id/supporting-document.${document.extension}',
      document.bytes,
      fileOptions: FileOptions(contentType: document.mimeType),
    );
  }

  Future<Uint8List> downloadDocument(String path) => _storage.download(path);

  Future<bool> viewDocument(String path) async {
    final url = await _storage.createSignedUrl(path, 60);
    return launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }
}
