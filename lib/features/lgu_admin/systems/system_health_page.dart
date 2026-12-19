import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'system_health_probe.dart';

class SystemHealthPage extends StatefulWidget {
  const SystemHealthPage({super.key, this.probe});

  final HealthProbe? probe;

  @override
  State<SystemHealthPage> createState() => _SystemHealthPageState();
}

class _SystemHealthPageState extends State<SystemHealthPage> {
  static const _cooldown = Duration(seconds: 15);

  final _latest = <HealthService, HealthReading>{};
  final _successes = <HealthService, HealthReading>{};
  final _running = <HealthService>{};
  final _history = <HealthReading>[];
  final _revision = ValueNotifier(0);
  late final HealthProbe _probe;
  SystemsHealthSession? _sharedReadings;
  StreamSubscription<AuthState>? _auth;
  Timer? _cooldownTimer;
  String? _owner;
  int _generation = 0;
  HealthService? _historyService;
  Duration? _historyRange;

  bool get _busy => _running.isNotEmpty;
  bool get _canRun => !_busy && _cooldownTimer == null;
  DateTime? get _lastCheck => _latest.values.fold<DateTime?>(
    null,
    (latest, reading) => latest == null || reading.checkedAt.isAfter(latest)
        ? reading.checkedAt
        : latest,
  );

  @override
  void initState() {
    super.initState();
    final injected = widget.probe;
    if (injected != null) {
      _probe = injected;
    } else {
      final client = Supabase.instance.client;
      _probe = HealthProbe.supabase(client);
      final shared = SystemsHealthSession.forClient(client);
      _sharedReadings = shared;
      shared.addListener(_syncSharedReadings);
      _latest.addAll(shared.latest);
      _successes.addAll(shared.successes);
      _owner = client.auth.currentUser?.id;
      _auth = client.auth.onAuthStateChange.listen((event) {
        final owner = event.session?.user.id;
        if (!mounted || _owner == owner) return;
        _owner = owner;
        _generation++;
        _cooldownTimer?.cancel();
        _cooldownTimer = null;
        _update(() {
          _history.clear();
          _latest.clear();
          _successes.clear();
          _running.clear();
        });
      });
    }
  }

  void _syncSharedReadings() {
    final shared = _sharedReadings!;
    _update(() {
      _latest
        ..clear()
        ..addAll(shared.latest);
      _successes
        ..clear()
        ..addAll(shared.successes);
    });
  }

  void _update(VoidCallback change) {
    setState(change);
    _revision.value++;
  }

  @override
  void dispose() {
    _auth?.cancel();
    _sharedReadings?.removeListener(_syncSharedReadings);
    _cooldownTimer?.cancel();
    _revision.dispose();
    super.dispose();
  }

  Future<void> _run(Iterable<HealthService> services) async {
    if (!_canRun) return;
    final generation = _generation;
    final shared = _sharedReadings;
    final owner = _owner;
    final sharedGeneration = shared?.generation;
    _update(() => _running.addAll(services));
    await Future.wait(
      services.map((service) async {
        final reading = await _probe.run(service);
        if (shared != null &&
            sharedGeneration != null &&
            reading.status != HealthStatus.notChecked) {
          shared.record(owner, sharedGeneration, reading);
          return;
        }
        if (!mounted || generation != _generation) return;
        _update(() {
          _latest[service] = reading;
          if (reading.succeeded) _successes[service] = reading;
          _history.insert(0, reading);
          if (_history.length > SystemsHealthSession.historyLimit)
            _history.removeLast();
        });
      }),
    );
    if (!mounted || generation != _generation) return;
    _cooldownTimer = Timer(_cooldown, () {
      if (mounted) _update(() => _cooldownTimer = null);
    });
    _update(_running.clear);
  }

  void _details(HealthService service) {
    unawaited(
      showDialog<void>(
        context: context,
        builder: (context) => ListenableBuilder(
          listenable: _revision,
          builder: (context, _) => _ServiceDetails(
            service: service,
            latest: _latest[service],
            lastSuccess: _successes[service],
            checking: _running.contains(service),
            cooldown: _cooldownTimer != null,
            onRetry: _canRun ? () => _run([service]) : null,
          ),
        ),
      ),
    );
  }

  Widget _summary(
    BuildContext context,
    String heading,
    String subtitle,
    Widget trailing, {
    bool large = false,
  }) {
    final text = Theme.of(context).textTheme;
    return LayoutBuilder(
      builder: (context, box) {
        final description = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              heading,
              style: (large ? text.headlineSmall : text.titleMedium)?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(subtitle, style: text.bodySmall),
          ],
        );
        if (box.maxWidth < 720) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [description, const SizedBox(height: 8), trailing],
          );
        }
        return Row(
          children: [
            Expanded(child: description),
            const SizedBox(width: 12),
            trailing,
          ],
        );
      },
    );
  }

  Widget _header(BuildContext context) {
    final theme = Theme.of(context);
    return _summary(
      context,
      'System Health',
      'Application connectivity and response times for KAISA services.',
      Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          FilledButton.icon(
            onPressed: _canRun ? () => _run(HealthService.values) : null,
            icon: Icon(_busy ? Icons.sync : Icons.play_arrow, size: 17),
            label: Text(_busy ? 'Running checks' : 'Run Health Checks'),
          ),
          const SizedBox(height: 4),
          Text(
            _lastCheck == null
                ? 'Last checked: \u2014'
                : 'Last checked: ${_timestamp(_lastCheck!)}',
            style: theme.textTheme.bodySmall,
          ),
          if (_cooldownTimer != null)
            Text(
              'Retry available after the 15-second cooldown.',
              style: theme.textTheme.bodySmall,
            ),
        ],
      ),
      large: true,
    );
  }

  Widget _connectivity(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return _Panel(
      children: [
        _summary(
          context,
          'Service connectivity',
          'Client-side reachability and response latency for Supabase backend services',
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final status in HealthStatus.values) _StatusBadge(status),
            ],
          ),
        ),
        if (_busy) const LinearProgressIndicator(),
        _HealthTable(
          headings: const [
            'Service',
            'Connectivity Status',
            'Response Time',
            'Last Checked',
            'Details',
          ],
          widths: const [1.65, 1.15, 1, 1.55, .95],
          minimumWidth: 690,
          rows: [
            for (final service in HealthService.values)
              [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(service.label, style: text.labelLarge),
                    Text(service.method, style: text.bodySmall),
                  ],
                ),
                if (_running.contains(service))
                  const Text('Checking\u2026')
                else
                  _StatusBadge(
                    _latest[service]?.status ?? HealthStatus.notChecked,
                  ),
                _Number(_latest[service]?.responseTime ?? '\u2014'),
                Text(_timestamp(_latest[service]?.checkedAt)),
                Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton(
                    key: ValueKey(service),
                    onPressed: () => _details(service),
                    child: const Text('Details'),
                  ),
                ),
              ],
          ],
        ),
      ],
    );
  }

  Widget _historyPanel(BuildContext context) {
    final cutoff = _historyRange == null
        ? null
        : DateTime.now().subtract(_historyRange!);
    final history = _sharedReadings?.history ?? _history;
    final rows = history
        .where(
          (reading) =>
              (_historyService == null || _historyService == reading.service) &&
              (cutoff == null || !reading.checkedAt.isBefore(cutoff)),
        )
        .toList();
    return _Panel(
      children: [
        _summary(
          context,
          'System check history',
          'Last 40 checks from this signed-in app session.',
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _HistoryFilter<HealthService>(
                label: 'All services',
                value: _historyService,
                labels: {
                  for (final service in HealthService.values)
                    service: service.label,
                },
                onChanged: (value) => setState(() => _historyService = value),
              ),
              _HistoryFilter<Duration>(
                label: 'All times',
                value: _historyRange,
                labels: {
                  const Duration(hours: 1): 'Last hour',
                  const Duration(days: 1): 'Last 24 hours',
                },
                onChanged: (value) => setState(() => _historyRange = value),
              ),
            ],
          ),
        ),
        _HealthTable(
          headings: const [
            'Service',
            'Check Result',
            'Response Time',
            'Date & Time',
            'Error Summary',
          ],
          widths: const [1.4, 1.05, .9, 1.35, 1.55],
          minimumWidth: 700,
          rows: [
            for (final reading in rows)
              [
                Text(reading.service.label),
                _StatusBadge(reading.status),
                _Number(reading.responseTime),
                Text(_timestamp(reading.checkedAt)),
                Text(reading.summary ?? '\u2014'),
              ],
          ],
        ),
        if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Center(
              child: Text(
                history.isEmpty
                    ? 'Run health checks to record your first results.'
                    : 'No checks match these filters.',
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => _HealthTheme(
    child: Builder(
      builder: (context) {
        return ColoredBox(
          color: Theme.of(context).colorScheme.surface,
          child: LayoutBuilder(
            builder: (context, box) => ListView(
              padding: EdgeInsets.all(box.maxWidth < 650 ? 12 : 24),
              children: [
                _header(context),
                const SizedBox(height: 18),
                _connectivity(context),
                const SizedBox(height: 18),
                _historyPanel(context),
                const SizedBox(height: 16),
                Text(
                  'A successful check within 500 ms is Operational. Slower successful checks are Degraded. '
                  'Errors or no response within 6 seconds are Unavailable. Checks without a current session are Not Checked. '
                  'Results describe this connection and do not measure infrastructure uptime or capacity.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

class _ServiceDetails extends StatelessWidget {
  const _ServiceDetails({
    required this.service,
    required this.latest,
    required this.lastSuccess,
    required this.checking,
    required this.cooldown,
    required this.onRetry,
  });

  final HealthService service;
  final HealthReading? latest, lastSuccess;
  final bool checking, cooldown;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => _HealthTheme(
    child: Builder(
      builder: (context) {
        final theme = Theme.of(context);
        final colors = theme.colorScheme;
        final status = latest?.status ?? HealthStatus.notChecked;
        final (background, foreground) = _statusColors(context, status);
        return Dialog(
          backgroundColor: colors.surfaceContainerLowest,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 24,
          ),
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            side: BorderSide(color: colors.outlineVariant),
            borderRadius: BorderRadius.circular(12),
          ),
          child: SizedBox(
            width: 672,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 16, 20, 16),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: background,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(
                          Icons.monitor_heart_outlined,
                          size: 22,
                          color: foreground,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  service.label,
                                  style: theme.textTheme.titleLarge,
                                ),
                                _StatusBadge(status),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Application-level connectivity diagnostic (sanitized)',
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton.outlined(
                        tooltip: 'Close modal',
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close, size: 18),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: colors.outlineVariant),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        DecoratedBox(
                          decoration: _border(
                            colors,
                            colors.surfaceContainerLow,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: LayoutBuilder(
                              builder: (context, box) {
                                final width = box.maxWidth >= 340
                                    ? (box.maxWidth - 16) / 2
                                    : box.maxWidth;
                                return Wrap(
                                  spacing: 16,
                                  runSpacing: 14,
                                  children: [
                                    for (final (label, value) in [
                                      (
                                        'Current connectivity result',
                                        checking
                                            ? 'Checking\u2026'
                                            : status.label,
                                      ),
                                      (
                                        'Measured response time',
                                        latest?.responseTime ?? '\u2014',
                                      ),
                                      (
                                        'Last successful check',
                                        lastSuccess == null
                                            ? '\u2014'
                                            : '${_timestamp(lastSuccess!.checkedAt)} (${lastSuccess!.responseTime})',
                                      ),
                                      (
                                        'Last checked',
                                        _timestamp(latest?.checkedAt),
                                      ),
                                    ])
                                      SizedBox(
                                        width: width,
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              label,
                                              style: theme.textTheme.bodySmall,
                                            ),
                                            const SizedBox(height: 4),
                                            Text(
                                              value,
                                              style: theme.textTheme.labelLarge,
                                            ),
                                          ],
                                        ),
                                      ),
                                  ],
                                );
                              },
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),
                        Text(
                          'SANITIZED ERROR DESCRIPTION',
                          style: theme.textTheme.labelMedium,
                        ),
                        const SizedBox(height: 8),
                        DecoratedBox(
                          decoration: _border(
                            colors,
                            colors.surfaceContainerLowest,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text(
                              latest?.summary ??
                                  (latest == null
                                      ? 'No result is available for this service.'
                                      : 'No error was reported.'),
                            ),
                          ),
                        ),
                        if (checking) ...[
                          const SizedBox(height: 12),
                          const LinearProgressIndicator(),
                        ],
                        if (cooldown) ...[
                          const SizedBox(height: 12),
                          const Text(
                            'Retry available after the 15-second cooldown.',
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                Divider(height: 1, color: colors.outlineVariant),
                ColoredBox(
                  color: colors.surfaceContainerLow,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 16,
                    ),
                    child: Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('Close'),
                        ),
                        FilledButton.icon(
                          onPressed: onRetry,
                          icon: const Icon(Icons.refresh, size: 16),
                          label: const Text('Retry Check'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

BoxDecoration _border(ColorScheme colors, Color background) => BoxDecoration(
  color: background,
  border: Border.all(color: colors.outlineVariant),
  borderRadius: BorderRadius.circular(8),
);

class _Panel extends StatelessWidget {
  const _Panel({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: _border(colors, colors.surfaceContainerLowest),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) const SizedBox(height: 12),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}

class _HealthTable extends StatelessWidget {
  const _HealthTable({
    required this.headings,
    required this.widths,
    required this.minimumWidth,
    required this.rows,
  });

  final List<String> headings;
  final List<double> widths;
  final double minimumWidth;
  final List<List<Widget>> rows;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    const padding = EdgeInsets.symmetric(horizontal: 12, vertical: 9);
    return Material(
      color: colors.surfaceContainerLowest,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      child: LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: box.maxWidth < minimumWidth ? minimumWidth : box.maxWidth,
            child: Table(
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              columnWidths: {
                for (var i = 0; i < widths.length; i++)
                  i: FlexColumnWidth(widths[i]),
              },
              border: TableBorder(
                horizontalInside: BorderSide(color: colors.outlineVariant),
              ),
              children: [
                TableRow(
                  decoration: BoxDecoration(color: colors.surfaceContainerLow),
                  children: [
                    for (var i = 0; i < headings.length; i++)
                      Padding(
                        padding: padding,
                        child: Text(
                          headings[i],
                          textAlign: i == 2 || headings[i] == 'Details'
                              ? TextAlign.right
                              : TextAlign.start,
                          style: theme.textTheme.labelMedium,
                        ),
                      ),
                  ],
                ),
                for (final row in rows)
                  TableRow(
                    children: [
                      for (final cell in row)
                        Padding(
                          padding: padding,
                          child: DefaultTextStyle.merge(
                            style: theme.textTheme.bodySmall,
                            child: cell,
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Number extends StatelessWidget {
  const _Number(this.value);
  final String value;
  @override
  Widget build(BuildContext context) => Text(value, textAlign: TextAlign.right);
}

class _HistoryFilter<T> extends StatelessWidget {
  const _HistoryFilter({
    required this.label,
    required this.value,
    required this.labels,
    required this.onChanged,
  });

  final String label;
  final T? value;
  final Map<T, String> labels;
  final ValueChanged<T?> onChanged;

  @override
  Widget build(BuildContext context) => PopupMenuButton<T?>(
    tooltip: 'Filter by ${label == 'All services' ? 'service' : 'time range'}',
    initialValue: value,
    itemBuilder: (_) => [
      PopupMenuItem<T?>(onTap: () => onChanged(null), child: Text(label)),
      for (final entry in labels.entries)
        PopupMenuItem<T?>(value: entry.key, child: Text(entry.value)),
    ],
    onSelected: onChanged,
    child: DecoratedBox(
      decoration: _border(
        Theme.of(context).colorScheme,
        Theme.of(context).colorScheme.surfaceContainerLowest,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              labels[value] ?? label,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(width: 4),
            const Icon(Icons.expand_more, size: 14),
          ],
        ),
      ),
    ),
  );
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge(this.status);
  final HealthStatus status;

  @override
  Widget build(BuildContext context) {
    final (background, foreground) = _statusColors(context, status);
    return Align(
      alignment: Alignment.centerLeft,
      widthFactor: 1,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
          child: Text(
            status.label,
            style: Theme.of(
              context,
            ).textTheme.labelSmall?.copyWith(color: foreground),
          ),
        ),
      ),
    );
  }
}

(Color, Color) _statusColors(BuildContext context, HealthStatus status) {
  final theme = Theme.of(context);
  final colors = theme.colorScheme;
  final dark = theme.brightness == Brightness.dark;
  return switch (status) {
    HealthStatus.operational =>
      dark
          ? (const Color(0xFF17462B), const Color(0xFFB4F4CA))
          : (const Color(0xFFDCFCE7), const Color(0xFF14532D)),
    HealthStatus.degraded =>
      dark
          ? (const Color(0xFF592B16), const Color(0xFFFFD6BC))
          : (const Color(0xFFFFEDD5), const Color(0xFF7C2D12)),
    HealthStatus.unavailable => (
      colors.errorContainer,
      colors.onErrorContainer,
    ),
    HealthStatus.notChecked => (
      colors.surfaceContainer,
      colors.onSurfaceVariant,
    ),
  };
}

class _HealthTheme extends StatelessWidget {
  const _HealthTheme({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.brightness == Brightness.dark
        ? theme.colorScheme
        : theme.colorScheme.copyWith(
            primary: const Color(0xFF003418),
            onPrimary: Colors.white,
            surface: const Color(0xFFF8FAF4),
            surfaceContainerLowest: Colors.white,
            surfaceContainerLow: const Color(0xFFF2F4EF),
            surfaceContainer: const Color(0xFFECEFE9),
            onSurface: const Color(0xFF191C19),
            onSurfaceVariant: const Color(0xFF414941),
            outlineVariant: const Color(0xFFD5DBD4),
          );
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(4),
    );
    const size = Size(0, 34);
    const padding = EdgeInsets.symmetric(horizontal: 12, vertical: 8);
    return Theme(
      data: theme.copyWith(
        colorScheme: colors,
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: colors.onSurface,
            backgroundColor: colors.surfaceContainerLowest,
            side: BorderSide(color: colors.outlineVariant),
            shape: shape,
            minimumSize: size,
            padding: padding,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            shape: shape,
            minimumSize: size,
            padding: padding,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
      ),
      child: child,
    );
  }
}

String _timestamp(DateTime? time) {
  if (time == null) return '\u2014';
  final manila = time.toUtc().add(const Duration(hours: 8));
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final hour = (manila.hour + 11) % 12 + 1;
  final minute = manila.minute.toString().padLeft(2, '0');
  final period = manila.hour < 12 ? 'AM' : 'PM';
  return '${months[manila.month - 1]} ${manila.day}, ${manila.year} \u00b7 $hour:$minute $period PHT';
}
