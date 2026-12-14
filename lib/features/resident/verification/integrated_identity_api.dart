import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'local_identity_api.dart';

final _base = _configuredBase();

Uri? _configuredBase() {
  final uri = Uri.tryParse(
    const String.fromEnvironment('KAISA_IDENTITY_API_URL'),
  );
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    return null;
  }
  return uri;
}

bool get integratedIdentityEnabled => _base != null;

class IntegratedIdentityApi implements ResidentScreeningApi {
  const IntegratedIdentityApi();

  @override
  bool get connected => Supabase.instance.client.auth.currentSession != null;

  Future<Map<String, dynamic>> _request(
    String path, {
    bool post = false,
    Map<String, dynamic>? body,
  }) async {
    final token = Supabase.instance.client.auth.currentSession?.accessToken;
    final base = _base;
    if (base == null || token == null) {
      throw const LocalScreeningException(
        'Sign in to access identity screening.',
      );
    }
    final root = base.toString().replaceFirst(RegExp(r'/+$'), '');
    final uri = Uri.parse('$root/v1/$path');
    final headers = {
      'Authorization': 'Bearer $token',
      'Content-Type': 'application/json',
    };
    final request = http.Request(post ? 'POST' : 'GET', uri)
      ..followRedirects = false
      ..headers.addAll(headers);
    if (body != null) request.body = jsonEncode(body);
    final client = http.Client();
    try {
      final response = await client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 80));
      final json = jsonDecode(response.body);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return json as Map<String, dynamic>;
      }
      final detail = json is Map ? json['detail'] : null;
      throw LocalScreeningException(switch (detail) {
        'pending_case_exists' => 'An application is already awaiting review.',
        'id_unreadable' =>
          'The ID image could not be opened. Choose a clear JPG, PNG, or WEBP and start a new capture.',
        'capture_challenge_expired' =>
          'The capture prompt expired. Start a new capture.',
        'image_size_limit' ||
        'request_size_limit' => 'One or more images are too large.',
        'community_affairs_required' =>
          'Community Affairs Super Admin access is required.',
        'review_could_not_be_recorded' =>
          'The decision could not be recorded. Refresh the queue before retrying.',
        'sign_in_required' || 'verified_session_required' =>
          'Sign in again with your verified account.',
        _ => 'Identity screening is temporarily unavailable. Please try again.',
      });
    } on LocalScreeningException {
      rethrow;
    } catch (_) {
      throw const LocalScreeningException(
        'Identity screening is temporarily unavailable. Please try again.',
      );
    } finally {
      client.close();
    }
  }

  @override
  Future<LocalCaptureChallenge> challenge() async =>
      LocalCaptureChallenge.fromJson(await _request('challenges', post: true));

  @override
  Future<LocalVerificationCase?> latest() async {
    final payload = await _request('applications/latest');
    final value = payload['application'];
    return value == null
        ? null
        : LocalVerificationCase.fromJson(value as Map<String, dynamic>);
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
        'privacy_version': 'kaisa-tier2-v1',
        'challenge_id': challenge.id,
        'id_image': base64Encode(id),
        'selfie': base64Encode(selfie),
        'challenge_selfie': base64Encode(turnedSelfie),
      },
    ),
  );

  Future<List<LocalVerificationCase>> queue() async {
    final payload = await _request('review/queue');
    return (payload['applications'] as List)
        .cast<Map<String, dynamic>>()
        .map(LocalVerificationCase.fromJson)
        .toList();
  }

  Future<void> decide(
    LocalVerificationCase item, {
    required bool approve,
    required bool evidenceChecked,
  }) async {
    await _request(
      'review/${item.id}/decision',
      post: true,
      body: {'approve': approve, 'evidence_checked': evidenceChecked},
    );
  }
}

String verificationCheckLabel(Object? status) => switch (status) {
  'matched' => 'Name and birth date matched the profile',
  'supported' || 'detected' || 'passed' => 'Check supported',
  'review_required' || 'inconclusive' => 'Needs manual review',
  'retry' || 'unreadable' => 'Capture could not be read clearly',
  'unavailable' => 'Check unavailable',
  _ => 'Check pending',
};
