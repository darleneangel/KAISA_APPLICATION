import 'package:supabase_flutter/supabase_flutter.dart';

enum PrivateReportStatus { eligible, alreadyReported, ineligible }

enum PrivateReportSubmission { submitted, alreadyReported }

String? eventRegistrationRequirement(String? instructions) => RegExp(
  r'^Registration requirements:[ \t]*(\S[^\r\n]*)',
  multiLine: true,
  caseSensitive: false,
).firstMatch(instructions ?? '')?.group(1)?.trim();

/// Public event information only. Do not expose participant contact details.
class KaisaEvent {
  const KaisaEvent({
    required this.id,
    required this.title,
    required this.organization,
    required this.category,
    required this.description,
    required this.location,
    required this.startsAt,
    required this.endsAt,
    required this.capacity,
    required this.registeredCount,
    required this.registrationStatus,
    this.eventStatus = 'published',
    this.objectives = '',
    this.assemblyVenue = '',
    this.audience = 'Public',
    this.registrationMode = 'instant',
    this.registrationOpensAt,
    this.registrationClosesAt,
    this.registrationForm = const [],
    this.coverImagePath,
  });
  final String id, title, organization, category, description, location;
  final String objectives, assemblyVenue, audience, registrationMode;
  final DateTime startsAt, endsAt;
  final DateTime? registrationOpensAt, registrationClosesAt;
  final int capacity, registeredCount;
  final String? registrationStatus;
  final List<Map<String, dynamic>> registrationForm;
  final String? coverImagePath;

  final String eventStatus;
  bool get isHeld => eventStatus == 'on_hold';
  bool get isFull => registrationMode != 'none' && registeredCount >= capacity;
  bool get isRegistered =>
      registrationStatus == 'registered' || registrationStatus == 'attended';
  bool get isPast => endsAt.isBefore(DateTime.now());
  bool get isRegistrationOpen =>
      eventStatus == 'published' &&
      registrationMode != 'none' &&
      !isPast &&
      (registrationOpensAt == null ||
          !DateTime.now().isBefore(registrationOpensAt!)) &&
      (registrationClosesAt == null ||
          DateTime.now().isBefore(registrationClosesAt!));
  String get dateLabel =>
      '${_month(startsAt.month)} ${startsAt.day}, ${startsAt.year}';
  String get timeLabel => '${_clock(startsAt)} – ${_clock(endsAt)}';
  String get monthShort => _month(startsAt.month).substring(0, 3).toUpperCase();
  String get statusLabel =>
      eventStatus == 'cancelled' || registrationStatus == 'cancelled'
      ? 'Cancelled'
      : isHeld
      ? 'On Hold'
      : registrationStatus == 'attended'
      ? 'Completed'
      : isPast
      ? 'Completed'
      : 'Upcoming';

  static const _months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
  static String _month(int month) => _months[month - 1];
  static String _clock(DateTime time) {
    final hour = time.hour % 12 == 0 ? 12 : time.hour % 12;
    final min = time.minute.toString().padLeft(2, '0');
    return '$hour:$min ${time.hour < 12 ? 'AM' : 'PM'}';
  }

  static KaisaEvent fromJson(Map<String, dynamic> v) => KaisaEvent(
    id: '${v['id']}',
    eventStatus: '${v['event_status'] ?? 'published'}',
    title: '${v['title'] ?? ''}',
    organization: '${v['organization_name'] ?? 'KAISA'}',
    category: '${v['category'] ?? 'Community'}',
    description: '${v['description'] ?? ''}',
    objectives: '${v['objectives'] ?? ''}',
    assemblyVenue: '${v['assembly_venue'] ?? ''}',
    location: '${v['location'] ?? ''}',
    startsAt: DateTime.parse('${v['starts_at']}').toLocal(),
    endsAt: DateTime.parse('${v['ends_at']}').toLocal(),
    capacity: (v['capacity'] as num).toInt(),
    registeredCount: (v['registered_count'] as num).toInt(),
    registrationStatus: v['my_status']?.toString(),
    audience: '${v['audience'] ?? 'Public'}',
    registrationMode: '${v['registration_mode'] ?? 'instant'}',
    registrationOpensAt: DateTime.tryParse(
      v['registration_opens_at']?.toString() ?? '',
    )?.toLocal(),
    registrationClosesAt: DateTime.tryParse(
      v['registration_closes_at']?.toString() ?? '',
    )?.toLocal(),
    registrationForm: v['registration_form'] is List
        ? (v['registration_form'] as List)
              .whereType<Map>()
              .map((field) => Map<String, dynamic>.from(field))
              .toList()
        : const [],
    coverImagePath: v['cover_image_path']?.toString(),
  );

  Map<String, dynamic> toRouteExtra() => {
    'event_id': id,
    'title': title,
    'organization': organization,
    'category': category,
    'description': description,
    'date': dateLabel,
    'time': timeLabel,
    'location': location,
    'participants': registeredCount,
    'capacity': capacity,
    'objectives': objectives,
    'assembly_venue': assemblyVenue,
    'cover_image_path': coverImagePath,
  };
}

class KaisaEventsRepository {
  KaisaEventsRepository._();
  static final instance = KaisaEventsRepository._();
  SupabaseClient get _client => Supabase.instance.client;

  String? coverImageUrl(String? path) {
    if (path == null || path.isEmpty) return null;
    return _client.storage.from('kaisa-event-covers').getPublicUrl(path);
  }

  Future<Set<String>?> savedEvents() async {
    try {
      final saved = <String>{};
      const pageSize = 250;
      for (var offset = 0; ; offset += pageSize) {
        final rows = await _client
            .from('kaisa_saved_events')
            .select('event_id')
            .order('event_id')
            .range(offset, offset + pageSize - 1);
        saved.addAll(rows.map((row) => row['event_id'] as String));
        if (rows.length < pageSize) return saved;
      }
    } on PostgrestException catch (error) {
      if (error.code == 'PGRST205' || error.code == '42P01') return null;
      rethrow;
    }
  }

  Future<void> setEventSaved(String id, bool saved) async {
    if (saved) {
      try {
        await _client.from('kaisa_saved_events').insert({'event_id': id});
      } on PostgrestException catch (error) {
        if (error.code != '23505') rethrow;
      }
    } else {
      await _client.from('kaisa_saved_events').delete().eq('event_id', id);
    }
  }

  Future<List<KaisaEvent>> listEvents({bool registrationsOnly = false}) async {
    final data = await _client.rpc(
      registrationsOnly ? 'kaisa_my_events' : 'kaisa_events_catalog',
    );
    return (data as List)
        .map((e) => KaisaEvent.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  /// The catalog RPC omits creation dates. This read uses published-event RLS.
  Future<Map<String, DateTime>> publishedEventCreationDates() async {
    const pageSize = 250;
    final dates = <String, DateTime>{};
    for (var offset = 0; ; offset += pageSize) {
      final rows = await _client
          .from('kaisa_events')
          .select('id, created_at')
          .eq('status', 'published')
          .order('id')
          .range(offset, offset + pageSize - 1);
      for (final row in rows) {
        final date = DateTime.tryParse('${row['created_at']}');
        if (date != null) dates[row['id'] as String] = date;
      }
      if (rows.length < pageSize) return dates;
    }
  }

  Future<KaisaEvent?> getEvent(String id) async {
    final events = await listEvents();
    for (final e in events) {
      if (e.id == id) return e;
    }
    final registrations = await listEvents(registrationsOnly: true);
    for (final event in registrations) {
      if (event.id == id) return event;
    }
    return null;
  }

  Future<Map<String, dynamic>?> getPublishedEventInfo(String id) => _client
      .from('kaisa_events')
      .select('instructions, contact_name, contact_email')
      .eq('status', 'published')
      .eq('id', id)
      .maybeSingle();

  Future<List<Map<String, dynamic>>?> getVerifiedFeedback(String id) async {
    try {
      final rows = await _client.rpc(
        'kaisa_event_modal_feedback',
        params: {'p_event_id': id},
      );
      return List<Map<String, dynamic>>.from(rows as List);
    } on PostgrestException catch (error) {
      if (error.code == 'PGRST202') return null;
      rethrow;
    }
  }

  Future<double?> getRatingSummary(KaisaEvent event) async {
    final verified = await getVerifiedFeedback(event.id);
    final scores =
        verified?.map((row) => row['rating'] as num).toList() ?? <num>[];
    if (scores.isEmpty) return null;
    return scores.reduce((a, b) => a + b) / scores.length;
  }

  Future<PrivateReportStatus> getPrivateReportStatus(String eventId) async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return PrivateReportStatus.ineligible;
    final status = await _client.rpc(
      'kaisa_event_private_report_status',
      params: {'p_event_id': eventId},
    );
    if (_client.auth.currentUser?.id != userId) {
      throw StateError('Session changed');
    }
    return switch (status) {
      'eligible' => PrivateReportStatus.eligible,
      'reported' => PrivateReportStatus.alreadyReported,
      'ineligible' => PrivateReportStatus.ineligible,
      _ => throw const FormatException('Invalid report status'),
    };
  }

  Future<PrivateReportSubmission> submitPrivateReport(
    String eventId,
    String category,
    String explanation,
  ) async {
    try {
      await _client.from('kaisa_event_private_reports').insert({
        'event_id': eventId,
        'category': category,
        'explanation': explanation,
      });
      return PrivateReportSubmission.submitted;
    } on PostgrestException catch (error) {
      if (error.code == 'KAR01') return PrivateReportSubmission.alreadyReported;
      rethrow;
    }
  }

  Future<bool> isTier2() async => await _client.rpc('kaisa_is_tier2') == true;
  Future<void> register(
    String eventId, {
    Map<String, String> answers = const {},
  }) async {
    await _client.rpc(
      'kaisa_register_event',
      params: {'p_event_id': eventId, 'p_answers': answers},
    );
  }

  Future<void> cancel(String eventId) async {
    await _client.rpc(
      'kaisa_cancel_event_registration',
      params: {'p_event_id': eventId},
    );
  }
}
