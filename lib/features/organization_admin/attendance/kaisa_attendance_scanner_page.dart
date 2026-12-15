import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../../core/services/database_reconciler.dart';
import '../../../shared/models/organization_attendance_record.dart';
import '../../../shared/organization/kaisa_organization_access.dart';
import '../../resident/widgets/kaisa_resident_design.dart';
import '../invitations/kaisa_org_admin_gate.dart';
import '../widgets/kaisa_org_admin_page_style.dart';

enum _ScanOutcome { confirmed, queued, error }

typedef _ScanResult = ({String message, _ScanOutcome outcome});

/// Offline scans are provisional. Download roster before losing signal.
/// The cached roster holds token hashes only. Queue is secured at rest by
/// flutter_secure_storage, though an unlocked compromised device remains a risk.
class _LiveAttendanceScannerPage extends StatefulWidget {
  const _LiveAttendanceScannerPage({super.key, this.initialEventId});
  final String? initialEventId;
  @override
  State<_LiveAttendanceScannerPage> createState() =>
      _LiveAttendanceScannerPageState();
}

class _LiveAttendanceScannerPageState
    extends State<_LiveAttendanceScannerPage> {
  static const _storage = FlutterSecureStorage();
  final _client = Supabase.instance.client;
  final _uuid = const Uuid();
  Timer? _syncTimer;
  DatabaseReconciler? _reconciler;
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
  bool _busy = false, _scannerOpen = false, _offline = false;
  bool _refreshingEvents = false;
  String _search = '';
  int _visibleCount = 12;
  final _searchController = TextEditingController();
  bool _initializing = true;

  @override
  void initState() {
    super.initState();
    _initialize();
    _syncTimer = Timer.periodic(const Duration(seconds: 35), (_) {
      if (!_initializing && !_scannerOpen && !_busy && _pending.isNotEmpty) {
        _sync();
      }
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
        final rosterEventId = _roster?['event_id']?.toString();
        if (widget.initialEventId == null ||
            rosterEventId == widget.initialEventId) {
          _eventId ??= rosterEventId;
        }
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
    if (_refreshingEvents) return;
    setState(() => _refreshingEvents = true);
    try {
      final result = await _client.rpc('kaisa_scanner_events');
      final items = (result as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      if (!mounted) return;
      setState(() {
        _events = items;
        final preferredId = _initializing && widget.initialEventId != null
            ? widget.initialEventId
            : _eventId;
        if (items.any((event) => event['event_id'] == preferredId)) {
          _eventId = preferredId;
        } else if (_initializing && widget.initialEventId != null) {
          _eventId = null;
          _message = 'QR attendance is unavailable for the selected event.';
        } else {
          _eventId = items.firstOrNull?['event_id']?.toString();
        }
        if (_eventId != preferredId) _clearAttendanceView();
        _offline = false;
      });
      _watchAttendance();
      await _loadAttendees();
    } catch (e) {
      if (mounted) {
        setState(() {
          _offline = true;
          _message = 'Could not load assigned events: $e';
        });
      }
    } finally {
      if (mounted) setState(() => _refreshingEvents = false);
    }
  }

  void _watchAttendance() {
    _reconciler?.dispose();
    final id = _eventId;
    if (id == null) return;
    final filter = PostgresChangeFilter(
      type: PostgresChangeFilterType.eq,
      column: 'event_id',
      value: id,
    );
    _reconciler = DatabaseReconciler(
      client: _client,
      tables: {
        'kaisa_event_attendance': filter,
        'kaisa_event_registrations': filter,
      },
      refresh: () async {
        if (_eventId == id &&
            !_initializing &&
            !_scannerOpen &&
            !_busy &&
            !_refreshingEvents &&
            !_attendeesLoading &&
            !_offline) {
          await _loadAttendees();
        }
      },
      visible: () => mounted && ModalRoute.isCurrentOf(context) != false,
    );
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

  Future<_ScanResult?> _recordScan(String code) async {
    if (!mounted || _busy || _eventId == null) return null;
    final online = RegExp(r'^KAISA1:[0-9a-f]{64}$').hasMatch(code);
    final offlinePass = RegExp(r'^KAISAOFF2:[0-9a-f]{64}$').hasMatch(code);
    if (!online && !offlinePass) {
      const message = 'Unrecognized KAISA QR format.';
      setState(() => _message = message);
      return (message: message, outcome: _ScanOutcome.error);
    }
    final now = DateTime.now();
    if (_lastScannedToken == code &&
        _lastScannedAt != null &&
        now.difference(_lastScannedAt!) < const Duration(seconds: 3)) {
      return null;
    }
    _lastScannedToken = code;
    _lastScannedAt = now;
    setState(() {
      _busy = true;
      _message = null;
    });
    var outcome = _ScanOutcome.error;
    try {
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
        if (!mounted) return null;
        final record = Map<String, dynamic>.from(result as Map);
        outcome = _ScanOutcome.confirmed;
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
        outcome = _ScanOutcome.queued;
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
    final message = _message;
    return message == null ? null : (message: message, outcome: outcome);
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

  Future<void> _openScanner() async {
    if (_busy || _refreshingEvents || _scannerOpen || _eventId == null) return;
    setState(() {
      _scannerOpen = true;
      _message = null;
    });
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _AttendanceCameraDialog(
          eventName: _eventName,
          offline: _offline,
          recordScan: _recordScan,
        ),
      );
    } finally {
      if (mounted) setState(() => _scannerOpen = false);
    }
  }

  Map<String, dynamic>? get _selectedEvent =>
      _events.where((event) => event['event_id'] == _eventId).firstOrNull;

  String get _eventName =>
      _selectedEvent?['title']?.toString() ?? 'Saved offline event';

  bool get _hasRoster => _eventId != null && _roster?['event_id'] == _eventId;

  bool get _controlsLocked => _busy || _refreshingEvents || _scannerOpen;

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

  Widget _sectionTitle(String title) => Text(
    title,
    style: KaisaTypography.heading(Theme.of(context).textTheme.titleLarge!),
  );

  Widget _attendeeTable() {
    final colors = Theme.of(context).colorScheme;
    final results = _attendees
        .where(
          (person) =>
              person.residentName.toLowerCase().contains(_search) ||
              person.residentId.toLowerCase().contains(_search) ||
              person.residentEmail.toLowerCase().contains(_search),
        )
        .toList();
    final access = KaisaOrgAdminAccessScope.maybeOf(context);
    final organizationId = access?.organizationId;
    final canOpenReports =
        access?.isAdmin == true ||
        access?.permissions.contains(KaisaOrgPermissionKeys.reportsView) ==
            true;
    return KaisaOrgAdminPageSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              _sectionTitle('Confirmed attendance'),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (canOpenReports &&
                      organizationId != null &&
                      _eventId != null)
                    IconButton(
                      tooltip: 'Open attendance report',
                      onPressed: _controlsLocked
                          ? null
                          : () => context.go(
                              Uri(
                                path: '/organization-admin/reports',
                                queryParameters: {
                                  'organizationId': organizationId,
                                  'eventId': _eventId!,
                                },
                              ).toString(),
                            ),
                      icon: const Icon(Icons.summarize_outlined),
                    ),
                  IconButton(
                    tooltip: 'Refresh attendees',
                    onPressed:
                        _attendeesLoading || _eventId == null || _controlsLocked
                        ? null
                        : _loadAttendees,
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_eventId != null) ...[
            TextField(
              controller: _searchController,
              onChanged: (value) => setState(() {
                _search = value.trim().toLowerCase();
                _visibleCount = 12;
              }),
              decoration: InputDecoration(
                hintText: 'Search by name, ID, or email',
                prefixIcon: const Icon(Icons.search),
                border: const OutlineInputBorder(),
                suffixIcon: _search.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        onPressed: () => setState(() {
                          _searchController.clear();
                          _search = '';
                          _visibleCount = 12;
                        }),
                        icon: const Icon(Icons.close),
                      ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (_attendeesLoading)
            const LinearProgressIndicator()
          else if (_attendeeError != null)
            Text(_attendeeError!, style: TextStyle(color: colors.error))
          else if (_eventId == null)
            const Text('Select an event to view its attendance.')
          else if (results.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                _search.isEmpty
                    ? 'No confirmed check-ins yet.'
                    : 'No attendees match your search.',
              ),
            )
          else ...[
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors.surfaceContainerLow,
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Attendee',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    Text(
                      'Check-in time',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    SizedBox(width: 24),
                  ],
                ),
              ),
            ),
            for (final attendee in results.take(_visibleCount)) ...[
              Material(
                type: MaterialType.transparency,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                  leading: CircleAvatar(
                    backgroundColor: colors.primaryContainer,
                    foregroundColor: colors.onPrimaryContainer,
                    child: Text(
                      attendee.residentName
                              .trim()
                              .characters
                              .firstOrNull
                              ?.toUpperCase() ??
                          '?',
                    ),
                  ),
                  title: Text(
                    attendee.residentName,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _timestamp(attendee.checkedInAt),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(width: 4),
                      Icon(Icons.chevron_right, color: colors.onSurfaceVariant),
                    ],
                  ),
                  onTap: () => _showAttendee(attendee),
                ),
              ),
              const Divider(height: 1),
            ],
            if (results.length > _visibleCount)
              TextButton(
                onPressed: () => setState(() => _visibleCount += 12),
                child: Text(
                  'Show more (${results.length - _visibleCount} remaining)',
                ),
              ),
          ],
        ],
      ),
    );
  }

  void _clearAttendanceView() {
    _attendees = [];
    _searchController.clear();
    _search = '';
    _visibleCount = 12;
  }

  Widget _eventPanel() {
    final colors = Theme.of(context).colorScheme;
    final rosterEvent = _roster?['event_id']?.toString();
    final options = <String, String>{
      for (final event in _events) '${event['event_id']}': '${event['title']}',
      if (rosterEvent != null &&
          !_events.any((event) => '${event['event_id']}' == rosterEvent))
        rosterEvent: 'Saved offline event',
    };
    final session = _selectedEvent ?? (_hasRoster ? _roster : null);
    final opens = DateTime.tryParse('${session?['opens_at']}');
    final closes = DateTime.tryParse('${session?['closes_at']}');
    final picker = options.isEmpty
        ? const Text('No assigned events available. Refresh when connected.')
        : DropdownButtonFormField<String>(
            key: ValueKey(_eventId),
            initialValue: options.containsKey(_eventId) ? _eventId : null,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Assigned event',
              border: OutlineInputBorder(),
            ),
            items: [
              for (final entry in options.entries)
                DropdownMenuItem(
                  value: entry.key,
                  child: Text(entry.value, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: _controlsLocked
                ? null
                : (value) {
                    setState(() {
                      _eventId = value;
                      _message = null;
                      _clearAttendanceView();
                    });
                    _watchAttendance();
                    _loadAttendees();
                  },
          );
    final connection = _AttendanceBadge(
      text: _offline ? 'Connection unavailable' : 'Connected',
      icon: _offline ? Icons.cloud_off_outlined : Icons.cloud_done_outlined,
      background: _offline ? colors.errorContainer : colors.primaryContainer,
      foreground: _offline
          ? colors.onErrorContainer
          : colors.onPrimaryContainer,
    );
    return KaisaOrgAdminPageSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth >= 560) {
                return Row(
                  children: [
                    Expanded(child: picker),
                    const SizedBox(width: 16),
                    connection,
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  picker,
                  const SizedBox(height: 10),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: connection,
                  ),
                ],
              );
            },
          ),
          if (opens != null && closes != null) ...[
            const SizedBox(height: 10),
            Text(
              'Check-in window  ${_timestamp(opens)} to ${_timestamp(closes)}',
              style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }

  Widget _metrics() {
    final metrics = [
      (
        'Confirmed check-ins',
        _eventId == null || _attendeesLoading || _attendeeError != null
            ? '\u2014'
            : '${_attendees.length}',
        Icons.fact_check_outlined,
      ),
      ('Pending sync', '${_pending.length}', Icons.sync),
      (
        'Offline roster',
        _hasRoster ? 'Saved' : 'Not saved',
        Icons.download_for_offline_outlined,
      ),
    ];
    final colors = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 580 ? 3 : 2;
        const gap = 12.0;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final (label, value, icon) in metrics)
              SizedBox(
                width: (constraints.maxWidth - gap * (columns - 1)) / columns,
                child: KaisaOrgAdminPageSurface(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              label,
                              style: TextStyle(
                                color: colors.onSurfaceVariant,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          Icon(icon, size: 18, color: colors.primary),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        value,
                        style: KaisaTypography.metric(
                          Theme.of(context).textTheme.headlineSmall!,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _scannerPanel() {
    final colors = Theme.of(context).colorScheme;
    return KaisaOrgAdminPageSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 5,
            children: [
              _sectionTitle('QR pass scanner'),
              _AttendanceBadge(
                text: _scannerOpen ? 'Scanner open' : 'Standby',
                icon: Icons.qr_code_scanner,
                background: colors.surfaceContainerHighest,
                foreground: colors.onSurfaceVariant,
              ),
            ],
          ),
          const SizedBox(height: 12),
          const _ScannerFrame(
            height: 170,
            child: _CameraPlaceholder(
              icon: Icons.qr_code_2,
              label: 'Ready to scan a resident QR pass',
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _controlsLocked || _eventId == null
                ? null
                : _openScanner,
            icon: const Icon(Icons.videocam_outlined),
            label: const Text('Start camera'),
          ),
          const Divider(height: 22),
          OutlinedButton.icon(
            onPressed: _controlsLocked || _eventId == null
                ? null
                : _downloadRoster,
            icon: const Icon(Icons.download_for_offline_outlined),
            label: Text(
              _hasRoster ? 'Refresh offline roster' : 'Download offline roster',
            ),
          ),
          const SizedBox(height: 6),
          OutlinedButton.icon(
            onPressed: _controlsLocked || _pending.isEmpty ? null : _sync,
            icon: const Icon(Icons.sync),
            label: const Text('Sync pending scans'),
          ),
          const SizedBox(height: 8),
          Text(
            'Offline check-ins are provisional. Download the event roster and have residents save their event passes before going offline. Sync scans within 72 hours.',
            style: TextStyle(
              color: colors.onSurfaceVariant,
              fontSize: 12,
              height: 1.45,
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _syncTimer?.cancel();
    _reconciler?.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: KaisaTypography.homeTheme(context),
    child: Scaffold(
      body: _initializing
          ? const Center(child: CircularProgressIndicator())
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1400),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final padding = KaisaResidentDesign.pagePadding(
                      constraints.maxWidth,
                    );
                    final scanner = _scannerPanel();
                    final attendance = _attendeeTable();
                    return ListView(
                      padding: EdgeInsets.fromLTRB(padding, 24, padding, 32),
                      children: [
                        KaisaOrgAdminPageHeader(
                          section: 'Community Operations',
                          title: 'Attendance',
                          subtitle:
                              'Scan resident QR passes and review confirmed check-ins.',
                          trailing: OutlinedButton.icon(
                            onPressed: _controlsLocked ? null : _loadEvents,
                            icon: const Icon(Icons.refresh),
                            label: const Text('Refresh assigned events'),
                          ),
                        ),
                        _eventPanel(),
                        const SizedBox(height: 14),
                        _metrics(),
                        if (_busy || _refreshingEvents) ...[
                          const SizedBox(height: 10),
                          const LinearProgressIndicator(),
                        ],
                        if (_message != null || _legacyPending.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          KaisaOrgAdminPageSurface(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (_message != null) SelectableText(_message!),
                                if (_legacyPending.isNotEmpty)
                                  Text(
                                    '${_legacyPending.length} earlier non-check-in actions are retained on this device for review.',
                                  ),
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                        if (constraints.maxWidth - padding * 2 >= 770)
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(flex: 4, child: scanner),
                              const SizedBox(width: 16),
                              Expanded(flex: 6, child: attendance),
                            ],
                          )
                        else ...[
                          scanner,
                          const SizedBox(height: 14),
                          attendance,
                        ],
                      ],
                    );
                  },
                ),
              ),
            ),
    ),
  );
}

class _AttendanceBadge extends StatelessWidget {
  const _AttendanceBadge({
    required this.text,
    required this.icon,
    required this.background,
    required this.foreground,
  });

  final String text;
  final IconData icon;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(999),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: foreground),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              style: TextStyle(color: foreground, fontSize: 12),
            ),
          ),
        ],
      ),
    ),
  );
}

class _ScannerFrame extends StatelessWidget {
  const _ScannerFrame({required this.height, required this.child});

  final double height;
  final Widget child;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(12),
    child: SizedBox(
      height: height,
      width: double.infinity,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Color(0xFF151C27)),
          child,
          const IgnorePointer(child: CustomPaint(painter: _ScanCorners())),
        ],
      ),
    ),
  );
}

class _ScanCorners extends CustomPainter {
  const _ScanCorners();

  @override
  void paint(Canvas canvas, Size size) {
    const inset = 16.0;
    const length = 19.0;
    final paint = Paint()
      ..color = const Color(0xFFFDBC19)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final side in [-1, 1]) {
      for (final edge in [-1, 1]) {
        final x = side > 0 ? inset : size.width - inset;
        final y = edge > 0 ? inset : size.height - inset;
        canvas.drawPath(
          Path()
            ..moveTo(x + length * side, y)
            ..lineTo(x, y)
            ..lineTo(x, y + length * edge),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _ScanCorners oldDelegate) => false;
}

class _CameraPlaceholder extends StatelessWidget {
  const _CameraPlaceholder({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(23),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 46, color: Colors.white),
          const SizedBox(height: 8),
          Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white),
          ),
        ],
      ),
    ),
  );
}

class _AttendanceCameraDialog extends StatefulWidget {
  const _AttendanceCameraDialog({
    required this.eventName,
    required this.offline,
    required this.recordScan,
  });

  final String eventName;
  final bool offline;
  final Future<_ScanResult?> Function(String code) recordScan;

  @override
  State<_AttendanceCameraDialog> createState() =>
      _AttendanceCameraDialogState();
}

class _AttendanceCameraDialogState extends State<_AttendanceCameraDialog>
    with WidgetsBindingObserver {
  final _camera = MobileScannerController(
    autoStart: false,
    detectionSpeed: DetectionSpeed.noDuplicates,
    formats: const [BarcodeFormat.qrCode],
  );
  bool _changing = false;
  bool _recording = false;
  bool _cameraError = false;
  bool _restoreOnResume = false;
  _ScanResult? _result;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _changeCamera(_camera.start);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _restoreOnResume) {
      _restoreOnResume = false;
      _changeCamera(_camera.start);
    } else if ((state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden) &&
        _camera.value.isRunning) {
      _restoreOnResume = true;
      _changeCamera(_camera.stop);
    }
  }

  Future<void> _changeCamera(Future<void> Function() action) async {
    if (_changing) return;
    setState(() {
      _changing = true;
      _cameraError = false;
    });
    try {
      await action();
    } catch (_) {
      if (mounted) setState(() => _cameraError = true);
    } finally {
      if (mounted) setState(() => _changing = false);
    }
  }

  Future<void> _detect(BarcodeCapture capture) async {
    if (_recording || _changing || !_camera.value.isRunning) return;
    final code = capture.barcodes
        .map((barcode) => barcode.rawValue)
        .whereType<String>()
        .where(
          (raw) => raw.startsWith('KAISA1:') || raw.startsWith('KAISAOFF2:'),
        )
        .firstOrNull;
    if (code == null) return;
    setState(() => _recording = true);
    try {
      final result = await widget.recordScan(code);
      if (mounted && result != null) setState(() => _result = result);
    } finally {
      if (mounted) setState(() => _recording = false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_camera.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ValueListenableBuilder<MobileScannerState>(
      valueListenable: _camera,
      builder: (context, camera, _) {
        final locked = _changing || _recording;
        final failed = _cameraError || camera.error != null;
        final result = _result;
        final (status, icon, tone, foreground) = switch (result?.outcome) {
          _ScanOutcome.confirmed => (
            'Attendance confirmed',
            Icons.check_circle_outline,
            colors.primaryContainer,
            colors.onPrimaryContainer,
          ),
          _ScanOutcome.queued => (
            'Scan queued',
            Icons.sync,
            colors.secondaryContainer,
            colors.onSecondaryContainer,
          ),
          _ScanOutcome.error => (
            'Scan unsuccessful',
            Icons.error_outline,
            colors.errorContainer,
            colors.onErrorContainer,
          ),
          null => (
            '',
            Icons.info_outline,
            colors.surfaceContainerLow,
            colors.onSurfaceVariant,
          ),
        };
        return PopScope(
          canPop: !_recording,
          child: AlertDialog(
            backgroundColor: colors.surface,
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 16,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: colors.outlineVariant),
            ),
            title: Row(
              children: [
                Expanded(
                  child: Text(
                    'QR pass scanner',
                    style: KaisaTypography.heading(
                      Theme.of(context).textTheme.titleLarge!,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Close scanner',
                  onPressed: _recording ? null : () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            content: SizedBox(
              width: 640,
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(widget.eventName),
                        _AttendanceBadge(
                          text: camera.isRunning
                              ? (widget.offline
                                    ? 'Camera active \u00b7 Offline'
                                    : 'Camera active')
                              : 'Camera paused',
                          icon: Icons.videocam_outlined,
                          background: camera.isRunning
                              ? colors.primaryContainer
                              : colors.surfaceContainerHighest,
                          foreground: camera.isRunning
                              ? colors.onPrimaryContainer
                              : colors.onSurfaceVariant,
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    _ScannerFrame(
                      height: MediaQuery.sizeOf(context).height < 650
                          ? 200
                          : 315,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          MobileScanner(
                            controller: _camera,
                            onDetect: _detect,
                            onDetectError: (_, _) {
                              if (mounted) setState(() => _cameraError = true);
                            },
                            placeholderBuilder: (_) => _CameraPlaceholder(
                              icon: Icons.qr_code_scanner,
                              label: _changing
                                  ? 'Starting camera\u2026'
                                  : 'Camera paused',
                            ),
                            errorBuilder: (_, _) => const _CameraPlaceholder(
                              icon: Icons.videocam_off_outlined,
                              label:
                                  'Camera unavailable. Check permissions or try another camera.',
                            ),
                          ),
                          if (_cameraError && !camera.isRunning)
                            const _CameraPlaceholder(
                              icon: Icons.videocam_off_outlined,
                              label: 'Could not start the camera.',
                            ),
                          if (camera.isRunning)
                            Positioned(
                              top: 12,
                              left: 12,
                              right: 12,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  if ((camera.availableCameras ?? 0) > 1)
                                    IconButton.filledTonal(
                                      tooltip: 'Switch camera',
                                      onPressed: locked
                                          ? null
                                          : () => _changeCamera(
                                              _camera.switchCamera,
                                            ),
                                      icon: const Icon(
                                        Icons.cameraswitch_outlined,
                                      ),
                                    ),
                                  if (camera.torchState == TorchState.on ||
                                      camera.torchState == TorchState.off)
                                    IconButton.filledTonal(
                                      tooltip:
                                          camera.torchState == TorchState.on
                                          ? 'Turn flashlight off'
                                          : 'Turn flashlight on',
                                      onPressed: locked
                                          ? null
                                          : () => _changeCamera(
                                              _camera.toggleTorch,
                                            ),
                                      icon: Icon(
                                        camera.torchState == TorchState.on
                                            ? Icons.flashlight_off
                                            : Icons.flashlight_on,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (_recording) const LinearProgressIndicator(),
                    if (!_recording && result != null)
                      Semantics(
                        liveRegion: true,
                        child: ListTile(
                          tileColor: tone,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                          textColor: foreground,
                          iconColor: foreground,
                          leading: Icon(icon),
                          title: Text(status),
                          subtitle: Text(result.message),
                        ),
                      )
                    else if (!_recording && !failed)
                      const Text(
                        'Position the resident\'s KAISA QR pass inside the frame.',
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              OutlinedButton(
                onPressed: locked
                    ? null
                    : () => _changeCamera(
                        camera.isRunning ? _camera.stop : _camera.start,
                      ),
                child: Text(camera.isRunning ? 'Stop camera' : 'Start camera'),
              ),
              FilledButton(
                onPressed: _recording ? null : () => Navigator.pop(context),
                child: const Text('Done'),
              ),
            ],
          ),
        );
      },
    );
  }
}

class KaisaAttendanceScannerPage extends StatelessWidget {
  const KaisaAttendanceScannerPage({super.key, this.initialEventId});
  final String? initialEventId;

  @override
  Widget build(BuildContext context) => _LiveAttendanceScannerPage(
    key: ValueKey(initialEventId),
    initialEventId: initialEventId,
  );
}
