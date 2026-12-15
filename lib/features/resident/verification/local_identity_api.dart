import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

const _localBuild = bool.fromEnvironment('KAISA_ENABLE_LOCAL_IDENTITY_LAB');
bool get localIdentityLabEnabled =>
    !kReleaseMode &&
    _localBuild &&
    (!kIsWeb || const {'127.0.0.1', 'localhost'}.contains(Uri.base.host));

const localPrivacyVersion = 'local-synthetic-v1';

class LocalScreeningException implements Exception {
  const LocalScreeningException(this.message);
  final String message;
}

class LocalCaptureChallenge {
  LocalCaptureChallenge.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      direction = json['direction'] as String,
      expiresAt = DateTime.fromMillisecondsSinceEpoch(
        (json['expires_at'] as int) * 1000,
      );

  final String id;
  final String direction;
  final DateTime expiresAt;
}

class LocalVerificationCase {
  LocalVerificationCase.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      idType = json['id_type'] as String,
      status = json['status'] as String,
      submittedAt = DateTime.fromMillisecondsSinceEpoch(
        (json['submitted_at'] as int) * 1000,
      ),
      decision = json['decision'] as String?,
      screening = (json['screening'] as Map<String, dynamic>?) ?? const {};

  final String id;
  final String idType;
  final String status;
  final DateTime submittedAt;
  final String? decision;
  final Map<String, dynamic> screening;

  String get outcome => screening['outcome'] as String? ?? 'processing';

  String get outcomeLabel => switch (outcome) {
    'passed' => 'Screening passed',
    'retry_required' => 'Capture needs a retry',
    'review_required' => 'Screening needs manual review',
    'processing_error' => 'Screening temporarily unavailable',
    _ => 'Screening in progress',
  };

  String get statusLabel => switch (status) {
    'pending_review' => 'Pending administrator review',
    'capture_pending' => 'Ready for a new capture',
    'review_recorded' => 'Administrator review recorded',
    'approved' => 'Approved for Tier 2',
    'rejected' => 'Application declined',
    _ => 'Processing',
  };
}

abstract interface class ResidentScreeningApi {
  bool get connected;
  Future<LocalCaptureChallenge> challenge();
  Future<LocalVerificationCase?> latest();
  Future<LocalVerificationCase> submit({
    required String idType,
    required LocalCaptureChallenge challenge,
    required Uint8List id,
    required Uint8List selfie,
    required Uint8List turnedSelfie,
    required bool acknowledged,
  });
}

class LocalIdentityApi implements ResidentScreeningApi {
  LocalIdentityApi._();

  static final resident = LocalIdentityApi._();
  static final reviewer = LocalIdentityApi._();
  String? _token;
  @override
  bool get connected => _token != null;

  void connect(String token) => _token = token.trim();
  void disconnect() => _token = null;

  Future<Map<String, dynamic>> _request(
    String path, {
    bool post = false,
    Map<String, dynamic>? body,
  }) async {
    final token = _token;
    if (token == null || token.isEmpty) {
      throw const LocalScreeningException('Enter your local access token.');
    }
    final uri = Uri.http('127.0.0.1:8765', '/v1/$path');
    final headers = {'Authorization': 'Bearer $token'};
    try {
      final request = post
          ? http.post(
              uri,
              headers: {...headers, 'Content-Type': 'application/json'},
              body: body == null ? null : jsonEncode(body),
            )
          : http.get(uri, headers: headers);
      final response = await request.timeout(const Duration(seconds: 75));
      final json = jsonDecode(response.body);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final reason = json is Map ? json['detail'] : null;
        if (response.statusCode == 401) disconnect();
        throw LocalScreeningException(switch (reason) {
          'capture_challenge_expired' =>
            'This capture prompt expired. Start a new selfie capture.',
          'pending_case_exists' =>
            'You already have a case waiting for screening or review.',
          'case_unavailable' =>
            'This case has already been handled. Reload the queue.',
          'image_size_limit' || 'request_size_limit' =>
            'One or more images are too large. Capture them again.',
          'local_token_required' ||
          'role_required' => 'Use the local token for this role.',
          _ => 'The local service could not complete your request.',
        });
      }
      return json as Map<String, dynamic>;
    } on LocalScreeningException {
      rethrow;
    } catch (_) {
      throw const LocalScreeningException(
        'The local screening service is unavailable. Check that it is running.',
      );
    }
  }

  @override
  Future<LocalCaptureChallenge> challenge() async =>
      LocalCaptureChallenge.fromJson(await _request('challenges', post: true));

  @override
  Future<LocalVerificationCase?> latest() async {
    final response = await _request('applications/latest');
    final row = response['application'] as Map<String, dynamic>?;
    return row == null ? null : LocalVerificationCase.fromJson(row);
  }

  @override
  Future<LocalVerificationCase> submit({
    required String idType,
    required LocalCaptureChallenge challenge,
    required Uint8List id,
    required Uint8List selfie,
    required Uint8List turnedSelfie,
    required bool acknowledged,
  }) async => LocalVerificationCase.fromJson(
    await _request(
      'applications',
      post: true,
      body: {
        'id_type': idType,
        'acknowledge_privacy': acknowledged,
        'privacy_version': localPrivacyVersion,
        'challenge_id': challenge.id,
        'id_image': base64Encode(id),
        'selfie': base64Encode(selfie),
        'challenge_selfie': base64Encode(turnedSelfie),
      },
    ),
  );

  Future<List<LocalVerificationCase>> queue() async =>
      ((await _request('review/queue'))['applications'] as List)
          .cast<Map<String, dynamic>>()
          .map(LocalVerificationCase.fromJson)
          .toList();

  Future<List<Map<String, dynamic>>> audit(String caseId) async =>
      ((await _request('review/$caseId/audit'))['events'] as List)
          .cast<Map<String, dynamic>>();

  Future<void> decide(String caseId, String decision) async {
    await _request(
      'review/$caseId/decision',
      post: true,
      body: {'decision': decision},
    );
  }
}
