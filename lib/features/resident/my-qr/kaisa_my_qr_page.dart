import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:go_router/go_router.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/kaisa_responsive_layout.dart';
import '../profile/kaisa_profile_repository.dart';
import '../profile/kaisa_profile_widgets.dart';
import '../profile/resident_profile_design.dart';

/// Online 60-second QR OR previously downloaded event-specific offline pass.
/// The offline credential contains no PII; it must be prepared with internet.
class KaisaMyQrPage extends StatefulWidget {
  const KaisaMyQrPage({super.key, this.initialEventId, this.fromHome = false});

  final String? initialEventId;
  final bool fromHome;
  @override
  State<KaisaMyQrPage> createState() => _KaisaMyQrPageState();
}

class _KaisaMyQrPageState extends State<KaisaMyQrPage> {
  static const _storage = FlutterSecureStorage();
  final _client = Supabase.instance.client;
  final _profileRepo = KaisaProfileRepository.instance;
  Timer? _timer;
  bool _busy = false;
  bool _offlineMode = false;
  bool _verified = false;
  bool _eventsLoading = true;
  bool _eventsUnavailable = false;
  Map<String, dynamic>? _profile;
  String? _onlineToken, _error;
  DateTime? _onlineExpiry;
  DateTime? _retryAfter;
  List<Map<String, dynamic>> _events = [];
  String? _selectedEvent;
  Map<String, dynamic>? _offlinePass;
  String get _uid => _client.auth.currentUser?.id ?? '';
  String get _passKey => 'kaisa_offline_pass_$_uid';

  @override
  void initState() {
    super.initState();
    _selectedEvent = widget.initialEventId;
    _offlineMode = _selectedEvent != null;
    _restorePass();
    _loadEvents();
    _loadIdentity();
    _issueOnline();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {});
      if (!_offlineMode &&
          !_busy &&
          _onlineExpiry != null &&
          (_retryAfter == null || DateTime.now().isAfter(_retryAfter!)) &&
          DateTime.now().isAfter(
            _onlineExpiry!.subtract(const Duration(seconds: 10)),
          )) {
        _issueOnline();
      }
    });
  }

  Future<void> _loadIdentity() async {
    try {
      final (profile, verified) = await (
        _profileRepo.privateProfile(),
        _profileRepo.isTier2(),
      ).wait;
      if (!mounted) return;
      setState(() {
        _profile = profile;
        _verified = verified;
      });
    } catch (_) {
      // A saved pass must remain available when the network is offline.
    }
  }

  Future<void> _restorePass() async {
    try {
      final saved = await _storage.read(key: _passKey);
      if (saved != null && mounted) {
        final pass = Map<String, dynamic>.from(jsonDecode(saved) as Map);
        if (DateTime.parse('${pass['expires_at']}').isAfter(DateTime.now())) {
          setState(() {
            _offlinePass = pass;
            _selectedEvent ??= '${pass['event_id']}';
          });
        } else {
          await _storage.delete(key: _passKey);
        }
      }
    } catch (_) {
      /* secure storage not accessible, e.g. blocked browser */
    }
  }

  Future<void> _loadEvents() async {
    setState(() {
      _eventsLoading = true;
      _eventsUnavailable = false;
    });
    try {
      final data = await _client.rpc('kaisa_events_catalog');
      final rows = (data as List).cast<Map<String, dynamic>>();
      if (mounted) {
        setState(
          () => _events = rows
              .where(
                (row) =>
                    row['my_status'] == 'registered' &&
                    DateTime.tryParse(
                          '${row['ends_at']}',
                        )?.isAfter(DateTime.now()) ==
                        true,
              )
              .toList(),
        );
      }
    } catch (_) {
      if (mounted) setState(() => _eventsUnavailable = true);
    } finally {
      if (mounted) setState(() => _eventsLoading = false);
    }
  }

  Future<void> _issueOnline() async {
    if (_busy || _offlineMode) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await _client.rpc('kaisa_issue_attendance_qr');
      if (!mounted) return;
      setState(() {
        _onlineToken = '${result['token']}';
        _onlineExpiry = DateTime.parse('${result['expires_at']}').toLocal();
        _retryAfter = null;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _retryAfter = DateTime.now().add(const Duration(seconds: 15));
          _error =
              'Online QR unavailable. Refresh to retry, or open a saved offline pass.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _downloadPass() async {
    final event = _events
        .where((row) => '${row['id']}' == _selectedEvent)
        .firstOrNull;
    if (_busy || event == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final response = await _client.rpc(
        'kaisa_issue_offline_event_pass',
        params: {'p_event_id': event['id']},
      );
      final pass = Map<String, dynamic>.from(response as Map);
      pass['event_title'] = event['title'];
      await _storage.write(key: _passKey, value: jsonEncode(pass));
      if (mounted) setState(() => _offlinePass = pass);
    } catch (e) {
      if (mounted) {
        setState(
          () => _error =
              e is PostgrestException &&
                  e.message == 'KAISA_NO_ACTIVE_EVENT_SESSION'
              ? 'The organizer has not opened an attendance session for this event.'
              : 'Could not save this pass. Check your connection and event registration.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _switchMode(bool offline) {
    setState(() {
      _offlineMode = offline;
      _error = null;
    });
    if (!offline &&
        (_onlineExpiry?.isAfter(DateTime.now()) != true ||
            _onlineToken == null)) {
      _issueOnline();
    }
  }

  String _validUntil(DateTime expiry) {
    final date = expiry.toLocal();
    final localizations = MaterialLocalizations.of(context);
    final time = localizations.formatTimeOfDay(TimeOfDay.fromDateTime(date));
    return '${localizations.formatMediumDate(date)} · $time';
  }

  @override
  Widget build(BuildContext context) {
    final profile = _profile;
    final name = '${profile?['full_name'] ?? 'KAISA Resident'}';
    final avatar = '${profile?['avatar_path'] ?? ''}';
    final location = [
      profile?['barangay'],
      profile?['city_municipality'],
    ].whereType<String>().where((value) => value.trim().isNotEmpty).join(', ');
    final selectedPass =
        _selectedEvent == null || _offlinePass?['event_id'] == _selectedEvent
        ? _offlinePass
        : null;
    final expiry = _offlineMode
        ? DateTime.tryParse('${selectedPass?['expires_at']}')
        : _onlineExpiry;
    final active = expiry?.isAfter(DateTime.now()) == true;
    final offlineToken = selectedPass?['token'] as String?;
    final token = active ? (_offlineMode ? offlineToken : _onlineToken) : null;
    final eventId = _offlinePass?['event_id'];
    final event = _events.firstWhere(
      (row) => row['id'] == eventId,
      orElse: () => const <String, dynamic>{},
    );
    final eventName =
        '${_offlinePass?['event_title'] ?? event['title'] ?? 'Registered event'}';
    return Scaffold(
      backgroundColor: Theme.of(context).brightness == Brightness.light
          ? profileBackdrop
          : null,
      body: ListView(
        children: [
          KaisaAdaptiveContent(
            verticalPadding: 24,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 20,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () {
                      if (context.canPop()) {
                        context.pop();
                      } else {
                        context.go(
                          widget.fromHome
                              ? '/resident/home'
                              : '/resident/profile',
                        );
                      }
                    },
                    icon: const Icon(Icons.arrow_back, size: 18),
                    label: Text(
                      widget.fromHome
                          ? 'Back to Home'
                          : 'Back to Resident Profile',
                    ),
                  ),
                ),
                const ResidentProfileIntro(
                  title: 'Digital Resident ID & QR Pass',
                  description:
                      'Your KAISA credential for attendance at registered civic events.',
                ),
                ResidentProfileColumns(
                  primary: ResidentProfilePanel(
                    padding: EdgeInsets.zero,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        DecoratedBox(
                          decoration: const BoxDecoration(
                            color: profileGreen,
                            border: Border(
                              bottom: BorderSide(color: profileGold, width: 3),
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 12,
                            ),
                            child: Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                const Text(
                                  'KAISA · LUNGSOD NG CAVITE',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                  ),
                                ),
                                ResidentProfileBadge(
                                  _offlineMode
                                      ? 'OFFLINE EVENT PASS'
                                      : 'RESIDENT ATTENDANCE PASS',
                                  gold: true,
                                ),
                              ],
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(18),
                          child: Row(
                            spacing: 14,
                            children: [
                              KaisaProfileAvatar(
                                name: name,
                                url: avatar.isEmpty
                                    ? null
                                    : _profileRepo.avatarUrl(avatar),
                                radius: 27,
                              ),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  spacing: 5,
                                  children: [
                                    Text(
                                      name,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium
                                          ?.copyWith(
                                            fontFamily: 'Plus Jakarta Sans',
                                            fontWeight: FontWeight.w800,
                                          ),
                                    ),
                                    if (location.isNotEmpty) Text(location),
                                    if (_verified || token != null)
                                      const ResidentProfileBadge(
                                        'Tier 2 · Identity verified',
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: profileLow(context),
                            border: Border.symmetric(
                              horizontal: BorderSide(
                                color: profileBorder(context),
                              ),
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 20,
                            ),
                            child: Column(
                              spacing: 13,
                              children: [
                                Container(
                                  width: 248,
                                  constraints: const BoxConstraints(
                                    maxWidth: 248,
                                  ),
                                  padding: const EdgeInsets.all(9),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: profileBorder(context),
                                    ),
                                  ),
                                  child: AspectRatio(
                                    aspectRatio: 1,
                                    child: token == null
                                        ? Center(
                                            child: _busy
                                                ? const CircularProgressIndicator()
                                                : const Icon(
                                                    Icons.qr_code_2,
                                                    size: 80,
                                                    color: Color(0xFF82928B),
                                                  ),
                                          )
                                        : QrImageView(
                                            data: token,
                                            backgroundColor: Colors.white,
                                            semanticsLabel: _offlineMode
                                                ? 'Offline event QR pass'
                                                : 'Live attendance QR code',
                                          ),
                                  ),
                                ),
                                if (_offlineMode && token != null)
                                  Text(eventName, textAlign: TextAlign.center),
                                Text(
                                  token == null
                                      ? (_busy
                                            ? 'Preparing your pass…'
                                            : _offlineMode
                                            ? 'No valid saved pass'
                                            : 'Online QR unavailable')
                                      : (_offlineMode
                                            ? 'Present this pass at its registered event'
                                            : 'This QR refreshes automatically'),
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: profileMuted(context),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          child: Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 10,
                            runSpacing: 6,
                            children: [
                              ResidentProfileBadge(
                                token == null ? 'Pass inactive' : 'Pass active',
                                gold: token == null,
                              ),
                              if (token != null && expiry != null)
                                Text(
                                  'Valid until ${_validUntil(expiry)}',
                                  style: const TextStyle(fontSize: 12),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  secondary: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 16,
                    children: [
                      ResidentProfilePanel(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 12,
                          children: [
                            Text(
                              'Pass Actions',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            SegmentedButton<bool>(
                              segments: const [
                                ButtonSegment(
                                  value: false,
                                  label: Text('Online'),
                                ),
                                ButtonSegment(
                                  value: true,
                                  label: Text('Offline pass'),
                                ),
                              ],
                              selected: {_offlineMode},
                              onSelectionChanged: _busy
                                  ? null
                                  : (value) => _switchMode(value.single),
                            ),
                            if (_offlineMode) ...[
                              const Text(
                                'Save a pass while connected. A saved pass can be shown at its registered event without internet.',
                              ),
                              if (_events.isNotEmpty)
                                DropdownButtonFormField<String>(
                                  key: ValueKey(_selectedEvent),
                                  initialValue:
                                      _events.any(
                                        (event) =>
                                            '${event['id']}' == _selectedEvent,
                                      )
                                      ? _selectedEvent
                                      : null,
                                  decoration: const InputDecoration(
                                    labelText: 'Registered event',
                                    border: OutlineInputBorder(),
                                  ),
                                  isExpanded: true,
                                  items: [
                                    for (final row in _events)
                                      DropdownMenuItem(
                                        value: '${row['id']}',
                                        child: Text(
                                          '${row['title']}',
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                  ],
                                  onChanged: _busy
                                      ? null
                                      : (value) => setState(
                                          () => _selectedEvent = value,
                                        ),
                                )
                              else if (_eventsLoading)
                                const LinearProgressIndicator(
                                  semanticsLabel: 'Loading event registrations',
                                )
                              else
                                Text(
                                  _eventsUnavailable
                                      ? 'Could not load event registrations.'
                                      : 'You have no upcoming registered events.',
                                ),
                              if (_eventsUnavailable)
                                OutlinedButton.icon(
                                  onPressed: _eventsLoading
                                      ? null
                                      : _loadEvents,
                                  icon: const Icon(Icons.refresh),
                                  label: const Text('Retry registrations'),
                                ),
                              FilledButton.icon(
                                onPressed:
                                    _busy ||
                                        !_events.any(
                                          (event) =>
                                              '${event['id']}' ==
                                              _selectedEvent,
                                        )
                                    ? null
                                    : _downloadPass,
                                icon: const Icon(Icons.download_outlined),
                                label: const Text('Save event pass'),
                              ),
                            ] else
                              FilledButton.icon(
                                onPressed: _busy ? null : _issueOnline,
                                icon: const Icon(Icons.refresh),
                                label: const Text('Refresh QR'),
                              ),
                            if (_error != null)
                              Text(
                                _error!,
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                          ],
                        ),
                      ),
                      ResidentProfilePanel(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 12,
                          children: [
                            Text(
                              'Where to Use Your QR Pass',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            _guide(
                              Icons.event_available_outlined,
                              'Event & Bayanihan check-in',
                              'Show your QR code to an authorized event officer.',
                            ),
                            _guide(
                              Icons.wifi_off_outlined,
                              'Offline event attendance',
                              'Use a saved event pass when the venue has limited connectivity.',
                            ),
                          ],
                        ),
                      ),
                      ResidentProfilePanel(
                        accent: profileAccent(context),
                        child: _guide(
                          Icons.shield_outlined,
                          'Keep your pass private',
                          'The QR carries no personal details. Offline attendance is confirmed when the scanner syncs.',
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _guide(IconData icon, String title, String description) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 10,
    children: [
      DecoratedBox(
        decoration: BoxDecoration(
          color: profileLow(context),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Padding(
          padding: const EdgeInsets.all(7),
          child: Icon(icon, size: 18, color: profileAccent(context)),
        ),
      ),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
            Text(
              description,
              style: TextStyle(color: profileMuted(context), fontSize: 13),
            ),
          ],
        ),
      ),
    ],
  );
}
