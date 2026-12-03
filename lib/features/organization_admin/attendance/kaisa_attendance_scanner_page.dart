import 'dart:convert';
import 'dart:async';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../../shared/models/organization_attendance_record.dart';
import '../../resident/widgets/kaisa_resident_design.dart';
import '../widgets/kaisa_org_admin_page_style.dart';

/// Offline scans are provisional. Download roster before losing signal.
/// The cached roster holds token hashes only. Queue is secured at rest by
/// flutter_secure_storage, though an unlocked compromised device remains a risk.
class _LiveAttendanceScannerPage extends StatefulWidget {
  const _LiveAttendanceScannerPage();
  @override
  State<_LiveAttendanceScannerPage> createState() =>
      _LiveAttendanceScannerPageState();
}

class _LiveAttendanceScannerPageState
    extends State<_LiveAttendanceScannerPage> {
  static const _forest = Color(0xFF14532D);
  static const _storage = FlutterSecureStorage();
  final _client = Supabase.instance.client;
  final _scanner = MobileScannerController(
    autoStart: false,
    detectionSpeed: DetectionSpeed.noDuplicates,
    facing: CameraFacing.back,
  );
  final _uuid = const Uuid();
  Timer? _syncTimer;
  String get _uid => _client.auth.currentUser?.id ?? '';
  String get _storageKey => 'kaisa_offline_scanner_$_uid';
  List<Map<String, dynamic>> _events = [];
  Map<String, dynamic>? _roster;
  List<Map<String, dynamic>> _pending = [];
  List<Map<String, dynamic>> _legacyPending = [];
  String? _eventId, _message;
  String? _lastScannedToken;
  DateTime? _lastScannedAt;
  List<OrganizationAttendanceRecord> _attendees = [];
  String? _attendeeError;
  bool _attendeesLoading = false;
  bool _busy = false, _scannerOn = false, _offline = false;
  bool _initializing = true;

  @override
  void initState() {
    super.initState();
    _initialize();
    _syncTimer = Timer.periodic(const Duration(seconds: 35), (_) {
      if (!_initializing && !_busy && _pending.isNotEmpty) _sync();
    });
  }

  Future<void> _initialize() async {
    await _restore();
    if (!mounted) return;
    await _loadEvents();
    if (mounted) setState(() => _initializing = false);
  }

  Future<void> _restore() async {
    try {
      final raw = await _storage.read(key: _storageKey);
      if (raw == null || !mounted) return;
      final data = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      final pending = (data['pending'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      setState(() {
        _roster = data['roster'] == null
            ? null
            : Map<String, dynamic>.from(data['roster'] as Map);
        _pending = pending
            .where((operation) => operation['action'] == 'check_in')
            .toList();
        _legacyPending = pending
            .where((operation) => operation['action'] != 'check_in')
            .toList();
        _eventId ??= _roster?['event_id']?.toString();
      });
    } catch (e) {
      if (mounted) {
        setState(() => _message = 'Could not read secure offline cache: $e');
      }
    }
    if (mounted && _pending.isNotEmpty) await _sync();
  }

  Future<void> _persist() async {
    await _storage.write(
      key: _storageKey,
      value: jsonEncode({
        'roster': _roster,
        'pending': [..._pending, ..._legacyPending],
      }),
    );
  }

  Future<void> _loadEvents() async {
    try {
      final result = await _client.rpc('kaisa_scanner_events');
      final items = (result as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      if (!mounted) return;
      setState(() {
        _events = items;
        if (_eventId == null && items.isNotEmpty) {
          _eventId = '${items.first['event_id']}';
        }
        _offline = false;
      });
      await _loadAttendees();
    } catch (e) {
      if (mounted) {
        setState(() {
          _offline = true;
          _message = 'Could not load assigned events: $e';
        });
      }
    }
  }

  Future<void> _loadAttendees() async {
    final eventId = _eventId;
    if (eventId == null) {
      setState(() {
        _attendees = [];
        _attendeeError = null;
        _attendeesLoading = false;
      });
      return;
    }

    setState(() {
      _attendeesLoading = true;
      _attendeeError = null;
    });
    try {
      final result = await _client.rpc(
        'kaisa_scanner_attendance',
        params: {'p_event_id': eventId},
      );
      final attendees = (result as List)
          .map(
            (row) => OrganizationAttendanceRecord.fromJson(
              Map<String, dynamic>.from(row as Map),
            ),
          )
          .toList();
      if (!mounted || eventId != _eventId) return;
      setState(() {
        _attendees = attendees;
        _attendeesLoading = false;
      });
    } catch (e) {
      if (!mounted || eventId != _eventId) return;
      setState(() {
        _attendeeError = 'Could not load attendees: $e';
        _attendeesLoading = false;
      });
    }
  }

  Future<void> _downloadRoster() async {
    if (_busy || _eventId == null) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final response = await _client.rpc(
        'kaisa_offline_roster',
        params: {'p_event_id': _eventId},
      );
      final data = Map<String, dynamic>.from(response as Map);
      // Preserve unsynced scans; do not silently change their event assignment.
      if (!mounted) return;
      setState(() {
        _roster = data;
        _offline = false;
      });
      await _persist();
      if (mounted) {
        setState(
          () => _message =
              'Offline roster saved securely. You can now scan without internet.',
        );
      }
    } catch (e) {
      if (mounted) setState(() => _message = 'Roster download failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_busy || !_scannerOn || _eventId == null) return;
    final code = capture.barcodes
        .map((barcode) => barcode.rawValue)
        .whereType<String>()
        .where(
          (raw) => raw.startsWith('KAISA1:') || raw.startsWith('KAISAOFF2:'),
        )
        .firstOrNull;
    if (code == null) return;
    final online = RegExp(r'^KAISA1:[0-9a-f]{64}$').hasMatch(code);
    final offlinePass = RegExp(r'^KAISAOFF2:[0-9a-f]{64}$').hasMatch(code);
    if (!online && !offlinePass) {
      setState(() => _message = 'Unrecognized KAISA QR format.');
      return;
    }
    final now = DateTime.now();
    if (_lastScannedToken == code &&
        _lastScannedAt != null &&
        now.difference(_lastScannedAt!) < const Duration(seconds: 3)) {
      return;
    }
    _lastScannedToken = code;
    _lastScannedAt = now;
    setState(() {
      _busy = true;
      _scannerOn = false;
      _message = null;
    });
    try {
      await _scanner.stop();
      if (online) {
        // Always validate and record online QR credentials on the server.
        // The server checks scanner permissions, event registration,
        // active session times, and consumes successful QR credentials.
        final result = await _client.rpc(
          'kaisa_scan_attendance',
          params: {
            'p_event_id': _eventId,
            'p_token': code,
            'p_action': 'check_in',
          },
        );
        if (!mounted) return;
        final record = Map<String, dynamic>.from(result as Map);
        setState(() {
          _offline = false;
          _message =
              'CONFIRMED · ${record['resident_name'] ?? 'Resident'} · '
              'Attendance recorded';
        });
        await _loadAttendees();
      } else {
        // Offline credentials must match a pre-downloaded roster.
        // The queue is provisional until server synchronization succeeds.
        final roster = _roster;
        if (roster == null || '${roster['event_id']}' != _eventId) {
          throw StateError(
            'Download the selected event roster before offline scanning.',
          );
        }
        final utcNow = now.toUtc();
        final opens = DateTime.parse('${roster['opens_at']}');
        final closes = DateTime.parse('${roster['closes_at']}');
        if (utcNow.isBefore(opens) || utcNow.isAfter(closes)) {
          throw StateError('Attendance session is not active.');
        }
        final hash = sha256.convert(utf8.encode(code)).toString();
        final entries = roster['entries'] as List? ?? [];
        final valid = entries.any(
          (entry) =>
              entry is Map &&
              '${entry['hash']}' == hash &&
              DateTime.tryParse('${entry['expires_at']}')?.isAfter(utcNow) ==
                  true,
        );
        if (!valid) {
          throw StateError(
            'Offline QR is unknown or expired; refresh the event roster online.',
          );
        }
        final duplicate = _pending.any(
          (entry) =>
              '${entry['hash']}' == hash &&
              '${entry['action']}' == 'check_in' &&
              '${entry['event_id']}' == _eventId,
        );
        if (duplicate) throw StateError('This action is already pending sync.');
        final operation = <String, dynamic>{
          'operation_id': _uuid.v4(),
          'event_id': _eventId,
          'token': code,
          'hash': hash,
          'action': 'check_in',
          'scanned_at': utcNow.toIso8601String(),
        };
        _pending.add(operation);
        await _persist();
        if (mounted) {
          setState(
            () => _message =
                'OFFLINE · Pending synchronization (${_pending.length}). '
                'Not yet official attendance.',
          );
        }
      }
    } catch (error) {
      if (mounted) {
        setState(() => _message = 'Scan not recorded: $error');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sync() async {
    if (_busy || _pending.isEmpty) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    var synced = 0;
    String? lastError;
    // Preserve the order in which offline check-ins were captured.
    for (final op in List<Map<String, dynamic>>.from(_pending)) {
      try {
        await _client.rpc(
          'kaisa_sync_offline_scan',
          params: {
            'p_operation_id': op['operation_id'],
            'p_event_id': op['event_id'],
            'p_token': op['token'],
            'p_action': op['action'],
            'p_scanned_at': op['scanned_at'],
          },
        );
        _pending.removeWhere((e) => e['operation_id'] == op['operation_id']);
        await _persist();
        synced++;
      } catch (e) {
        lastError = e.toString();
        break; // do not discard rejected scans; staff must review the queue
      }
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _offline = lastError != null;
      _message = lastError == null
          ? '$synced scan(s) confirmed by Supabase. ${_pending.length} remaining.'
          : '$synced synced, ${_pending.length} still pending. Review error: $lastError';
    });
    if (synced > 0) await _loadAttendees();
  }

  Future<void> _resume() async {
    if (_busy || _eventId == null) return;
    setState(() {
      _scannerOn = true;
      _message = null;
    });
    try {
      // Let MobileScanner mount before starting its controller.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !_scannerOn) return;
      await _scanner.start();
    } catch (e) {
      if (mounted) {
        setState(() {
          _scannerOn = false;
          _message = 'Camera error: $e';
        });
      }
    }
  }

  Future<void> _stopCamera() async {
    setState(() => _scannerOn = false);
    await _scanner.stop();
  }

  String _timestamp(DateTime value) {
    final time = value.toLocal();
    String twoDigits(int number) => number.toString().padLeft(2, '0');
    return '${time.year}-${twoDigits(time.month)}-${twoDigits(time.day)} '
        '${twoDigits(time.hour)}:${twoDigits(time.minute)}';
  }

  Widget _attendeeDetail(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelMedium),
        const SizedBox(height: 4),
        SelectableText(value),
      ],
    ),
  );

  Future<void> _showAttendee(OrganizationAttendanceRecord attendee) async {
    final event = _events.firstWhere(
      (item) => '${item['event_id']}' == _eventId,
      orElse: () => {'title': 'Selected event'},
    );
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Attendee details'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _attendeeDetail(
                  'Event',
                  '${event['title'] ?? 'Selected event'}',
                ),
                _attendeeDetail('Attendee', attendee.residentName),
                _attendeeDetail('Resident ID', attendee.residentId),
                _attendeeDetail(
                  'Email',
                  attendee.residentEmail.isEmpty
                      ? 'Not available'
                      : attendee.residentEmail,
                ),
                _attendeeDetail('Time', _timestamp(attendee.checkedInAt)),
                _attendeeDetail('Status', attendee.status),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Widget _attendeeTable() => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Attendance',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              Text('${_attendees.length} attended'),
              IconButton(
                tooltip: 'Refresh attendees',
                onPressed: _attendeesLoading ? null : _loadAttendees,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          if (_attendeesLoading)
            const Padding(
              padding: EdgeInsets.all(20),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_attendeeError != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                _attendeeError!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            )
          else if (_attendees.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 18),
              child: Text('No attendees have checked in for this event yet.'),
            )
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                showCheckboxColumn: false,
                columns: const [
                  DataColumn(label: Text('ATTENDEE')),
                  DataColumn(label: Text('RESIDENT ID')),
                  DataColumn(label: Text('EMAIL')),
                  DataColumn(label: Text('TIME')),
                  DataColumn(label: Text('STATUS')),
                ],
                rows: [
                  for (final attendee in _attendees)
                    DataRow(
                      onSelectChanged: (_) => _showAttendee(attendee),
                      cells: [
                        DataCell(Text(attendee.residentName)),
                        DataCell(Text(attendee.residentId)),
                        DataCell(
                          Text(
                            attendee.residentEmail.isEmpty
                                ? 'Not available'
                                : attendee.residentEmail,
                          ),
                        ),
                        DataCell(Text(_timestamp(attendee.checkedInAt))),
                        DataCell(Text(attendee.status)),
                      ],
                    ),
                ],
              ),
            ),
        ],
      ),
    ),
  );

  @override
  void dispose() {
    _syncTimer?.cancel();
    _scanner.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rosterEvent = _roster?['event_id']?.toString();
    final eventOptions = <String, String>{
      for (final e in _events) '${e['event_id']}': '${e['title']}',
      if (rosterEvent != null &&
          !_events.any((e) => '${e['event_id']}' == rosterEvent))
        rosterEvent: 'Saved offline event',
    };
    if (_initializing) {
      return Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    return Theme(
      data: KaisaTypography.homeTheme(context),
      child: DefaultTextStyle.merge(
        style: KaisaTypography.body(
          TextStyle(
            color: Theme.of(context).colorScheme.onSurface,
            fontSize: 14,
          ),
        ),
        child: Scaffold(
          backgroundColor: Theme.of(context).scaffoldBackgroundColor,
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1400),
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  KaisaResidentDesign.pagePadding(
                    MediaQuery.sizeOf(context).width,
                  ),
                  24,
                  KaisaResidentDesign.pagePadding(
                    MediaQuery.sizeOf(context).width,
                  ),
                  80,
                ),
                children: [
                  const KaisaOrgAdminPageHeader(
                    section: 'Community Operations',
                    title: 'Attendance',
                    subtitle:
                        'Scan resident QR passes and review confirmed check-ins.',
                  ),
                  Card(
                    child: ListTile(
                      leading: Icon(
                        _offline ? Icons.wifi_off : Icons.wifi,
                        color: _forest,
                      ),
                      title: Text(
                        _offline
                            ? 'Offline / connection unavailable'
                            : (_roster == null
                                  ? 'Online · no roster downloaded'
                                  : 'Offline roster cached'),
                      ),
                      subtitle: Text(
                        'Pending synchronization: ${_pending.length} · Offline results are provisional',
                      ),
                    ),
                  ),
                  if (_legacyPending.isNotEmpty)
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.warning_amber_outlined),
                        title: const Text('Older pending actions retained'),
                        subtitle: Text(
                          '${_legacyPending.length} action(s) from an older scanner version remain on this device and will not be uploaded. This scanner records check-ins only.',
                        ),
                      ),
                    ),
                  const SizedBox(height: 12),
                  if (eventOptions.isNotEmpty)
                    DropdownButtonFormField<String>(
                      key: ValueKey(_eventId),
                      initialValue: eventOptions.containsKey(_eventId)
                          ? _eventId
                          : null,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Assigned event',
                        border: OutlineInputBorder(),
                      ),
                      items: eventOptions.entries
                          .map(
                            (e) => DropdownMenuItem(
                              value: e.key,
                              child: Text(
                                e.value,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: _busy
                          ? null
                          : (v) async {
                              if (_scannerOn) await _stopCamera();
                              if (!mounted) return;
                              setState(() {
                                _eventId = v;
                                _attendees = [];
                              });
                              await _loadAttendees();
                            },
                    ),
                  if (eventOptions.isEmpty)
                    const Text(
                      'No assigned events cached. Connect to the internet to load your assigned events.',
                    ),
                  const SizedBox(height: 12),
                  const Text(
                    'Online QR check-ins are confirmed by Supabase. Offline event passes require a downloaded roster and remain provisional until synced.',
                    style: TextStyle(fontSize: 12, color: _forest),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: _busy || _eventId == null
                        ? null
                        : _downloadRoster,
                    icon: const Icon(Icons.download_for_offline),
                    label: const Text('Prepare / refresh offline roster'),
                  ),
                  const SizedBox(height: 12),
                  if (_eventId != null)
                    Container(
                      height: 315,
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        color: Colors.black,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: _scannerOn
                          ? MobileScanner(
                              controller: _scanner,
                              onDetect: _onDetect,
                            )
                          : const Center(
                              child: Icon(
                                Icons.qr_code_scanner,
                                size: 80,
                                color: Colors.white,
                              ),
                            ),
                    ),
                  if (_message != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: SelectableText(_message!),
                        ),
                      ),
                    ),
                  if (_eventId != null) ...[
                    const SizedBox(height: 12),
                    _attendeeTable(),
                  ],
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _busy || _eventId == null
                        ? null
                        : (_scannerOn ? _stopCamera : _resume),
                    icon: Icon(
                      _scannerOn
                          ? Icons.stop_circle_outlined
                          : Icons.qr_code_scanner,
                    ),
                    label: Text(
                      _scannerOn ? 'Stop Camera' : 'Start Camera / Scan',
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _busy || _pending.isEmpty ? null : _sync,
                    icon: const Icon(Icons.sync),
                    label: Text('Sync ${_pending.length} pending scan(s)'),
                  ),
                  const SizedBox(height: 12),
                  TextButton.icon(
                    onPressed: _busy ? null : _loadEvents,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Refresh assigned events'),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Before leaving internet coverage: each resident downloads an event pass and each scanner downloads the event roster. Only staff assigned to the event can download its roster. Revocations and remote changes cannot be detected while offline. Scans must sync within 72 hours and may require review.',
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class KaisaAttendanceScannerPage extends StatelessWidget {
  const KaisaAttendanceScannerPage({super.key});

  @override
  Widget build(BuildContext context) => const _LiveAttendanceScannerPage();
}
