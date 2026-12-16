import 'dart:convert';
import 'dart:typed_data';

import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/database_reconciler.dart';

class OperationsParticipationPage extends StatefulWidget {
  const OperationsParticipationPage({super.key});

  @override
  State<OperationsParticipationPage> createState() =>
      _OperationsParticipationPageState();
}

class _OperationsParticipationPageState
    extends State<OperationsParticipationPage> {
  final _client = Supabase.instance.client;
  late final DatabaseReconciler _sync;
  Map<String, dynamic>? _result;
  DateTimeRange? _range;
  String? _organization, _category, _error;
  bool _loading = true, _saving = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _sync = DatabaseReconciler(
      client: _client,
      tables: const {
        'kaisa_events': null,
        'kaisa_event_registrations': null,
        'kaisa_event_attendance': null,
      },
      refresh: () async {
        if (!_loading && !_saving) await _load(background: true);
      },
      visible: () => mounted && ModalRoute.isCurrentOf(context) != false,
    );
    _load();
  }

  @override
  void dispose() {
    _sync.dispose();
    super.dispose();
  }

  String? _day(DateTime? date) => date?.toIso8601String().split('T').first;

  Future<void> _load({bool background = false}) async {
    final request = ++_request;
    if (!background) setState(() => _loading = true);
    try {
      final result = await _client.rpc<Map<String, dynamic>>(
        'kaisa_operations_participation_monitoring',
        params: {
          'p_from': _day(_range?.start),
          'p_to': _day(_range?.end),
          'p_organization': _organization,
          'p_category': _category,
        },
      );
      if (!mounted || request != _request) return;
      setState(() {
        _result = result;
        _error = null;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        _result = null;
        _error =
            'Unable to load participation records. Check your access and connection.';
      });
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  List<Map<String, dynamic>> get _events => (_result?['events'] as List? ?? [])
      .map((row) => Map<String, dynamic>.from(row as Map))
      .toList();

  String _counts(Map<String, dynamic> row) =>
      '${row['registrations']} registrations · ${row['check_ins']} attended · ${row['check_outs']} recorded departures (historical)';

  Future<void> _chooseDates() async {
    final now = DateTime.now().toUtc().add(const Duration(hours: 8));
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: now,
      initialDateRange: _range,
    );
    if (!mounted || range == null) return;
    setState(() => _range = range);
    await _load();
  }

  Future<void> _export() async {
    if (_result == null || _loading || _saving) return;
    setState(() => _saving = true);
    final entries = [
      ['From', _day(_range?.start) ?? 'All dates'],
      ['To', _day(_range?.end) ?? 'All dates'],
      ['Organization', _organization ?? 'All organizations'],
      ['Category', _category ?? 'All categories'],
      [
        'Event',
        'Organization',
        'Category',
        'Registrations',
        'Attendance',
        'Recorded departures',
        'Unique attendees',
      ],
      for (final row in _events)
        [
          row['title'],
          row['organization_name'],
          row['category'],
          row['registrations'],
          row['check_ins'],
          row['check_outs'],
          row['unique_attendees'],
        ].map((value) => value?.toString() ?? '').toList(),
    ];
    String cell(String value) {
      final prefix = RegExp(r'^\s*[=+\-@\t\r]').hasMatch(value) ? "'" : '';
      return '"$prefix${value.replaceAll('"', '""')}"';
    }

    try {
      await FileSaver.instance.saveFile(
        name: 'KAISA-participation',
        bytes: Uint8List.fromList(
          utf8.encode(
            entries.map((row) => row.map(cell).join(',')).join('\r\n'),
          ),
        ),
        fileExtension: 'csv',
        mimeType: MimeType.csv,
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Unable to export participation.')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _filter(
    String label,
    String key,
    String? selected,
    ValueChanged<String?> change,
  ) {
    final filters = _result?['filters'] as Map?;
    final options = {
      ...((filters?[key] as List? ?? []).whereType<String>().where(
        (value) => value.isNotEmpty,
      )),
      if (selected != null) selected,
    };
    return DropdownButton<String>(
      value: selected ?? '',
      items: [
        DropdownMenuItem(value: '', child: Text(label)),
        for (final option in options)
          DropdownMenuItem(value: option, child: Text(option)),
      ],
      onChanged: _loading || _saving
          ? null
          : (value) {
              setState(() => change(value == '' ? null : value));
              _load();
            },
    );
  }

  @override
  Widget build(BuildContext context) {
    final metrics = _result?['metrics'] as Map?;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text(
          'Participation Monitoring',
          style: Theme.of(context).textTheme.headlineMedium,
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 14,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _filter(
              'All organizations',
              'organizations',
              _organization,
              (value) => _organization = value,
            ),
            _filter(
              'All categories',
              'categories',
              _category,
              (value) => _category = value,
            ),
            OutlinedButton(
              onPressed: _loading || _saving ? null : _chooseDates,
              child: Text(
                _range == null
                    ? 'All dates'
                    : '${_day(_range!.start)} – ${_day(_range!.end)}',
              ),
            ),
            if (_range != null)
              TextButton(
                onPressed: _loading || _saving
                    ? null
                    : () {
                        setState(() => _range = null);
                        _load();
                      },
                child: const Text('Clear dates'),
              ),
            OutlinedButton(
              onPressed: _loading || _saving ? null : _load,
              child: const Text('Refresh'),
            ),
            FilledButton.icon(
              onPressed: _result == null || _loading || _saving
                  ? null
                  : _export,
              icon: const Icon(Icons.download_outlined),
              label: const Text('Export CSV'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (_loading)
          const LinearProgressIndicator()
        else if (_error != null)
          Text(_error!)
        else ...[
          if (metrics != null)
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                for (final (label, key) in [
                  ('Registrations', 'registrations'),
                  ('Attendance', 'check_ins'),
                  ('Unique attendees', 'unique_attendees'),
                  ('Repeat attendees', 'repeat_attendees'),
                ])
                  Chip(label: Text('$label · ${metrics[key]}')),
              ],
            ),
          if (_events.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Text(
                'No participation records match the selected filters.',
              ),
            ),
          for (final row in _events)
            Card(
              child: ListTile(
                title: Text('${row['title']}'),
                subtitle: Text('${row['organization_name']}\n${_counts(row)}'),
              ),
            ),
        ],
      ],
    );
  }
}
