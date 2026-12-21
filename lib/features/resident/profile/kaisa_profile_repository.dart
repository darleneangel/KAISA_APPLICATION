import 'dart:typed_data';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../widgets/kaisa_account_refresh.dart';

class KaisaProfileRepository {
  KaisaProfileRepository._();
  static final instance = KaisaProfileRepository._();
  final db = Supabase.instance.client;
  String get myId => db.auth.currentUser!.id;

  Future<Map<String, dynamic>?> publicProfile(String uid) async {
    final value = await db.rpc(
      'kaisa_public_profile',
      params: {'p_user_id': uid},
    );
    if (value == null) return null;
    return Map<String, dynamic>.from(value as Map);
  }

  Future<List<Map<String, dynamic>>> posts(String uid) async {
    final value = await db.rpc(
      'kaisa_public_profile_posts',
      params: {'p_user_id': uid},
    );
    return (value as List)
        .map((v) => Map<String, dynamic>.from(v as Map))
        .toList();
  }

  Future<Map<String, dynamic>?> privateProfile() async => await db
      .from('resident_profiles')
      .select(
        'first_name,last_name,middle_name,full_name,birth_date,gender,mobile_number,street_address,province,city_municipality,barangay,bio,avatar_path,interests,skills,profile_completed',
      )
      .eq('user_id', myId)
      .maybeSingle();

  Future<bool> isTier2() async => await db.rpc('kaisa_is_tier2') == true;

  Future<void> saveProfile({required String bio, String? avatarPath}) async {
    await db.rpc(
      'kaisa_set_public_profile',
      params: {'p_bio': bio, 'p_avatar_path': avatarPath},
    );
    notifyKaisaAccountChanged();
  }

  Future<void> savePersonalDetails(Map<String, dynamic> details) async {
    await db
        .from('resident_profiles')
        .update(details)
        .eq('user_id', myId)
        .select('user_id')
        .single();
    notifyKaisaAccountChanged();
  }

  Future<String> uploadAvatar(Uint8List bytes, String mime) async {
    if (bytes.lengthInBytes > 2 * 1024 * 1024) {
      throw StateError('Maximum profile photo size is 2 MB.');
    }
    if (!['image/jpeg', 'image/png', 'image/webp'].contains(mime)) {
      throw StateError('Only JPG, PNG or WEBP photos are supported.');
    }
    final ext = mime == 'image/png'
        ? 'png'
        : mime == 'image/webp'
        ? 'webp'
        : 'jpg';
    final path = '$myId/${DateTime.now().microsecondsSinceEpoch}.$ext';
    await db.storage
        .from('kaisa-avatars')
        .uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(contentType: mime, upsert: false),
        );
    return path;
  }

  String avatarUrl(String path) =>
      db.storage.from('kaisa-avatars').getPublicUrl(path);
  String feedImageUrl(String path) =>
      db.storage.from('kaisa-feed').getPublicUrl(path);

  Future<List<Map<String, dynamic>>> _activityPages(
    String userId,
    Future<List<Map<String, dynamic>>> Function(int start, int end) fetch,
  ) async {
    const pageSize = 250;
    final rows = <Map<String, dynamic>>[];
    while (true) {
      final page = await fetch(rows.length, rows.length + pageSize - 1);
      if (db.auth.currentUser?.id != userId)
        throw StateError('Account changed');
      rows.addAll(page);
      if (page.length < pageSize) return rows;
    }
  }

  Future<List<Map<String, dynamic>>> attendance() {
    final userId = myId;
    return _activityPages(
      userId,
      (start, end) => db
          .from('kaisa_event_registrations')
          .select(
            'event_id,status,registered_at,event:kaisa_events(title,organization_name,category,starts_at,ends_at,location)',
          )
          .eq('user_id', userId)
          .order('registered_at', ascending: false)
          .order('event_id')
          .range(start, end),
    );
  }

  Future<List<Map<String, dynamic>>> checkIns() {
    final userId = myId;
    return _activityPages(
      userId,
      (start, end) => db
          .from('kaisa_event_attendance')
          .select('event_id,checked_in_at,checked_out_at,checked_out_by')
          .eq('user_id', userId)
          .order('event_id')
          .range(start, end),
    );
  }

  Future<List<Map<String, dynamic>>> memberships() => db
      .from('kaisa_organization_memberships')
      .select(
        'organization_id,role,status,reviewed_at,organization:kaisa_organizations(name,category,profile:kaisa_organization_profiles(logo_image))',
      )
      .eq('user_id', myId)
      .eq('status', 'approved');

  Future<int> followedCount() async =>
      (await db
              .from('kaisa_organization_follows')
              .select('organization_id')
              .eq('user_id', myId)
              .count(CountOption.exact))
          .count;

  Future<List<Map<String, dynamic>>> ownReviews(bool organization) => db
      .from(
        organization ? 'kaisa_organization_feedback' : 'kaisa_event_feedback',
      )
      .select()
      .eq('user_id', myId)
      .order('created_at', ascending: false);

  Future<void> submitReview({
    required bool organization,
    required String id,
    required int rating,
    required String comment,
    bool editing = false,
  }) async {
    if (organization && editing) {
      await db.rpc(
        'kaisa_resident_rate_organization',
        params: {
          'p_organization_id': id,
          'p_rating': rating,
          'p_comment': comment,
        },
      );
      return;
    }
    await db
        .from(
          organization ? 'kaisa_organization_feedback' : 'kaisa_event_feedback',
        )
        .insert({
          if (organization) 'organization_id': id else 'event_id': id,
          'user_id': myId,
          'rating': rating,
          if (organization) 'comment': comment else 'feedback': comment,
        });
  }

  Future<Uint8List> certificatePdf(String path) =>
      db.storage.from('kaisa-certificates').download(path);

  Future<Uint8List> certificateImage(String pdfPath) {
    final path = pdfPath.replaceFirst(RegExp(r'\.pdf$'), '.png');
    return db.storage.from('kaisa-certificates').download(path);
  }

  Future<List<Map<String, dynamic>>> certificates() async {
    final result = await db
        .from('kaisa_resident_certificates')
        .select(
          'id,title,issued_at,storage_path,event:kaisa_events(title,organization_name,category)',
        )
        .eq('resident_id', myId)
        .order('issued_at', ascending: false);
    return (result as List)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }
}
