part of 'operations_reports_page.dart';

List<String> _options(Iterable<String> values) =>
    values.toSet().toList()..sort();

Map<String, int> _tally(Iterable<String> values) {
  final totals = <String, int>{};
  for (final value in values) {
    totals.update(value, (n) => n + 1, ifAbsent: () => 1);
  }
  return Map.fromEntries(
    totals.entries.toList()..sort(
      (a, b) => b.value == a.value
          ? a.key.compareTo(b.key)
          : b.value.compareTo(a.value),
    ),
  );
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child, this.padding = const EdgeInsets.all(14)});
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    elevation: 0,
    color: Theme.of(context).colorScheme.surface,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
      side: const BorderSide(color: _border),
    ),
    child: Padding(padding: padding, child: child),
  );
}

class _Across extends StatelessWidget {
  const _Across({
    required this.heading,
    required this.actions,
    this.breakpoint = 640,
  });
  final Widget heading;
  final List<Widget> actions;
  final double breakpoint;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final buttons = Wrap(spacing: 8, runSpacing: 8, children: actions);
      if (box.maxWidth < breakpoint) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [heading, const SizedBox(height: 10), buttons],
        );
      }
      return Row(
        children: [
          Expanded(child: heading),
          const SizedBox(width: 12),
          buttons,
        ],
      );
    },
  );
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Text(
    text,
    style: Theme.of(
      context,
    ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
  );
}

class _LoadError extends StatelessWidget {
  const _LoadError({required this.message, required this.retry});
  final String message;
  final VoidCallback retry;
  @override
  Widget build(BuildContext context) => _Panel(
    child: _Across(
      heading: Text(message),
      actions: [OutlinedButton(onPressed: retry, child: const Text('Retry'))],
    ),
  );
}

class _SelectBox extends StatelessWidget {
  const _SelectBox({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.display,
    this.allowAll = true,
    this.width = 166,
  });
  final String label;
  final String? value;
  final List<String> options;
  final ValueChanged<String?> onChanged;
  final String Function(String)? display;
  final bool allowAll;
  final double width;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    child: InputDecorator(
      decoration: const InputDecoration(
        border: OutlineInputBorder(),
        isDense: true,
        contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: value ?? '',
          isExpanded: true,
          items: [
            if (allowAll) DropdownMenuItem(value: '', child: Text(label)),
            for (final item in {...options, ?value}..remove(''))
              DropdownMenuItem(
                value: item,
                child: Text(
                  display?.call(item) ?? item,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (selected) => onChanged(selected == '' ? null : selected),
        ),
      ),
    ),
  );
}

class _DateControl extends StatelessWidget {
  const _DateControl({required this.range, required this.onChanged});
  final DateTimeRange? range;
  final ValueChanged<DateTimeRange?> onChanged;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: () async {
      final year = DateTime.now().toUtc().add(const Duration(hours: 8)).year;
      final selected = await showDateRangePicker(
        context: context,
        firstDate: DateTime(2000),
        lastDate: DateTime(year + 10),
        initialDateRange: range,
      );
      if (context.mounted && selected != null) onChanged(selected);
    },
    icon: const Icon(Icons.date_range_outlined, size: 16),
    label: Text(
      OperationsReportFilters(range: range).period,
      overflow: TextOverflow.ellipsis,
    ),
  );
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.label, this.child);
  final String label;
  final Widget child;
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: Theme.of(context).textTheme.labelLarge),
      const SizedBox(height: 5),
      child,
    ],
  );
}

class _FilterForm extends StatelessWidget {
  const _FilterForm({
    required this.filters,
    required this.hosts,
    required this.categories,
    required this.onChanged,
    this.onClear,
    this.showType = true,
  });
  final OperationsReportFilters filters;
  final List<String> hosts, categories;
  final ValueChanged<OperationsReportFilters> onChanged;
  final VoidCallback? onClear;
  final bool showType;

  @override
  Widget build(BuildContext context) {
    final f = filters;
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.end,
      children: [
        _FieldLabel(
          'Date Range',
          _DateControl(
            range: f.range,
            onChanged: (value) => onChanged(
              OperationsReportFilters(
                type: f.type,
                range: value,
                host: f.host,
                category: f.category,
              ),
            ),
          ),
        ),
        if (showType)
          _FieldLabel(
            'Report Type',
            _ReportTypeSelect(
              type: f.type,
              onChanged: (type) => onChanged(
                OperationsReportFilters(
                  type: type,
                  range: f.range,
                  host: type == OperationsReportType.announcements
                      ? null
                      : f.host,
                  category: type == OperationsReportType.announcements
                      ? null
                      : f.category,
                ),
              ),
            ),
          ),
        if (!f.isAnnouncement) ...[
          _FieldLabel(
            'Organization',
            _SelectBox(
              label: 'All Organizations',
              value: f.host,
              options: hosts,
              onChanged: (host) => onChanged(
                OperationsReportFilters(
                  type: f.type,
                  range: f.range,
                  host: host,
                  category: f.category,
                ),
              ),
            ),
          ),
          _FieldLabel(
            'Event Category',
            _SelectBox(
              label: 'All Categories',
              value: f.category,
              options: categories,
              onChanged: (category) => onChanged(
                OperationsReportFilters(
                  type: f.type,
                  range: f.range,
                  host: f.host,
                  category: category,
                ),
              ),
            ),
          ),
        ],
        if (onClear != null)
          OutlinedButton(
            onPressed: onClear,
            child: const Text('Clear Filters'),
          ),
      ],
    );
  }
}

class _ReportTypeSelect extends StatelessWidget {
  const _ReportTypeSelect({
    required this.type,
    required this.onChanged,
    this.width = 200,
  });
  final OperationsReportType type;
  final ValueChanged<OperationsReportType> onChanged;
  final double width;
  @override
  Widget build(BuildContext context) => _SelectBox(
    label: 'Report Type',
    value: type.name,
    width: width,
    allowAll: false,
    options: OperationsReportType.values.map((t) => t.name).toList(),
    display: (name) => OperationsReportType.values.byName(name).label,
    onChanged: (name) {
      if (name != null) onChanged(OperationsReportType.values.byName(name));
    },
  );
}

class _Metrics extends StatelessWidget {
  const _Metrics({required this.values, required this.icons});
  final Map<String, int> values;
  final List<IconData> icons;
  @override
  Widget build(BuildContext context) => _Grid(
    columns: 4,
    minWidth: 174,
    children: [
      for (final (index, metric) in values.entries.indexed)
        _Panel(
          padding: EdgeInsets.zero,
          child: chartDrilldown(
            onTap: () => showChartBreakdown(context, metric.key, metric.value),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ColoredBox(
                    color: index == 3 ? _gold : _green,
                    child: const SizedBox(width: 3),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(13),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  metric.key,
                                  style: Theme.of(
                                    context,
                                  ).textTheme.labelMedium,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${metric.value}',
                                  style: Theme.of(context)
                                      .textTheme
                                      .headlineSmall
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: (index == 3 ? _gold : _green).withValues(
                                alpha: .14,
                              ),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Icon(
                              icons[index],
                              size: 19,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
    ],
  );
}

class _Grid extends StatelessWidget {
  const _Grid({
    required this.columns,
    required this.minWidth,
    required this.children,
  });
  final int columns;
  final double minWidth;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const gap = 12.0;
      final n = ((box.maxWidth + gap) / (minWidth + gap)).floor().clamp(
        1,
        columns,
      );
      final width = (box.maxWidth - gap * (n - 1)) / n;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final child in children) SizedBox(width: width, child: child),
        ],
      );
    },
  );
}

class _StatusPill extends StatelessWidget {
  const _StatusPill(this.label);
  final String label;
  @override
  Widget build(BuildContext context) {
    final (background, foreground) = switch (label.toLowerCase()) {
      'resolved' ||
      'published' ||
      'upcoming' => (const Color(0xffdff3e8), _green),
      'pending review' ||
      'ongoing' ||
      'draft' => (const Color(0xffffedc3), const Color(0xff634600)),
      _ => (const Color(0xffe5eaf6), const Color(0xff364763)),
    };
    return Align(
      alignment: Alignment.centerLeft,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(30),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          child: Text(
            label,
            style: TextStyle(
              color: foreground,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

class _ReportTable extends StatefulWidget {
  const _ReportTable({
    super.key,
    required this.headers,
    required this.count,
    this.cells,
    this.empty = 'No records match the selected filters.',
  });
  final List<String> headers;
  final int count;
  final List<Widget> Function(int)? cells;
  final String empty;
  @override
  State<_ReportTable> createState() => _ReportTableState();
}

class _ReportTableState extends State<_ReportTable> {
  static const _pageSize = 6;
  int _page = 0;

  @override
  Widget build(BuildContext context) {
    final total = widget.count;
    final maxPage = total == 0 ? 0 : (total - 1) ~/ _pageSize;
    final page = _page.clamp(0, maxPage);
    final start = page * _pageSize;
    final end = math.min(start + _pageSize, total);
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, box) => SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: math.max(box.maxWidth, widget.headers.length * 102.0),
              child: Table(
                defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                columnWidths: {
                  0: const FlexColumnWidth(1.6),
                  1: const FlexColumnWidth(1.35),
                },
                border: TableBorder(
                  horizontalInside: BorderSide(color: scheme.outlineVariant),
                ),
                children: [
                  TableRow(
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerLow,
                    ),
                    children: [
                      for (final column in widget.headers)
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(
                            column,
                            style: text.labelMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                    ],
                  ),
                  for (var i = start; i < end; i++)
                    TableRow(
                      children: [
                        for (final cell in widget.cells!(i))
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            child: DefaultTextStyle(
                              style: text.bodySmall!,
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
        if (total == 0)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(widget.empty, textAlign: TextAlign.center),
          ),
        if (total > 0) ...[
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: _Across(
              heading: Text('Showing ${start + 1}–$end of $total records'),
              actions: [
                OutlinedButton(
                  onPressed: page == 0
                      ? null
                      : () => setState(() => _page = page - 1),
                  child: const Text('Previous'),
                ),
                Text('${page + 1} / ${maxPage + 1}'),
                OutlinedButton(
                  onPressed: page == maxPage
                      ? null
                      : () => setState(() => _page = page + 1),
                  child: const Text('Next'),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _Charts extends StatelessWidget {
  const _Charts({
    required this.categoryTitle,
    required this.breakdownTitle,
    required this.monthTitle,
    required this.categories,
    required this.statuses,
    required this.months,
    required this.firstLabel,
    this.secondLabel,
  });
  final String categoryTitle, breakdownTitle, monthTitle, firstLabel;
  final String? secondLabel;
  final Map<String, int> categories, statuses;
  final List<(String, int, int)> months;

  @override
  Widget build(BuildContext context) {
    final peak = categories.isEmpty ? 1 : categories.values.reduce(math.max);
    final monthPeak = months.fold(
      1,
      (n, m) => math.max(n, math.max(m.$2, m.$3)),
    );
    final total = statuses.values.fold(0, (a, b) => a + b);
    return _Grid(
      columns: 3,
      minWidth: 230,
      children: [
        _chart(
          categoryTitle,
          categories.isEmpty
              ? null
              : ListView.separated(
                  primary: false,
                  itemCount: categories.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 7),
                  itemBuilder: (context, i) {
                    final row = categories.entries.elementAt(i);
                    return chartDrilldown(
                      onTap: () =>
                          showChartBreakdown(context, row.key, row.value),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Expanded(child: Text(row.key)),
                              Text('${row.value}'),
                            ],
                          ),
                          const SizedBox(height: 4),
                          LinearProgressIndicator(
                            value: row.value / peak,
                            color: _series[i % _series.length],
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
        _chart(
          breakdownTitle,
          total == 0
              ? null
              : Row(
                  children: [
                    SizedBox.square(
                      dimension: 90,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Positioned.fill(
                            child: chartRingDrilldown(
                              counts: statuses.values.toList(),
                              onSelect: (i) {
                                final entry = statuses.entries.elementAt(i);
                                showChartBreakdown(
                                  context,
                                  entry.key,
                                  entry.value,
                                  total: total,
                                );
                              },
                              child: CustomPaint(
                                painter: _Donut(statuses.values.toList()),
                              ),
                            ),
                          ),
                          Text(
                            '$total',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ListView(
                        primary: false,
                        shrinkWrap: true,
                        children: [
                          for (final (i, entry) in statuses.entries.indexed)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 3),
                              child: chartDrilldown(
                                onTap: () => showChartBreakdown(
                                  context,
                                  entry.key,
                                  entry.value,
                                  total: total,
                                ),
                                child: _legend(
                                  _series[i % _series.length],
                                  '${entry.key} · ${entry.value}',
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
        ),
        _chart(
          monthTitle,
          months.isEmpty
              ? null
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 12,
                      runSpacing: 4,
                      children: [
                        chartDrilldown(
                          onTap: () =>
                              _showMonths(context, firstLabel, second: false),
                          child: _legend(_green, firstLabel),
                        ),
                        if (secondLabel != null)
                          chartDrilldown(
                            onTap: () => _showMonths(
                              context,
                              secondLabel!,
                              second: true,
                            ),
                            child: _legend(_gold, secondLabel!),
                          ),
                      ],
                    ),
                    const SizedBox(height: 7),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, box) => ListView.builder(
                          primary: false,
                          scrollDirection: Axis.horizontal,
                          itemCount: months.length,
                          itemBuilder: (context, i) {
                            final month = months[i];
                            final scaler = MediaQuery.textScalerOf(context);
                            final labelHeight =
                                (scaler.scale(10) + scaler.scale(11)) * 1.2 + 6;
                            final plotHeight = math.max(
                              0.0,
                              box.maxHeight - labelHeight,
                            );
                            return SizedBox(
                              width: math.max(56, box.maxWidth / months.length),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      chartDrilldown(
                                        onTap: () => showChartBreakdown(
                                          context,
                                          '${_monthLabel(month.$1)} · $firstLabel',
                                          month.$2,
                                        ),
                                        child: _bar(
                                          month.$2,
                                          monthPeak,
                                          _green,
                                          firstLabel,
                                          plotHeight,
                                        ),
                                      ),
                                      if (secondLabel != null) ...[
                                        const SizedBox(width: 3),
                                        chartDrilldown(
                                          onTap: () => showChartBreakdown(
                                            context,
                                            '${_monthLabel(month.$1)} · $secondLabel',
                                            month.$3,
                                          ),
                                          child: _bar(
                                            month.$3,
                                            monthPeak,
                                            _gold,
                                            secondLabel!,
                                            plotHeight,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    _monthLabel(month.$1),
                                    style: const TextStyle(
                                      fontSize: 11,
                                      height: 1.2,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  void _showMonths(
    BuildContext context,
    String label, {
    required bool second,
  }) => showChartDetails(
    context,
    title: label,
    subtitle: 'Monthly totals in the selected report scope.',
    rows: [
      for (final month in months)
        (
          title: _monthLabel(month.$1),
          value: '${second ? month.$3 : month.$2}',
          subtitle: null,
        ),
    ],
  );

  Widget _chart(String title, Widget? child) => _Panel(
    child: SizedBox(
      height: 185,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SectionTitle(title),
          const SizedBox(height: 10),
          Expanded(
            child: child ?? const Center(child: Text('No matching data.')),
          ),
        ],
      ),
    ),
  );

  Widget _legend(Color color, String label) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(width: 9, height: 9, color: color),
      const SizedBox(width: 5),
      Flexible(child: Text(label, style: const TextStyle(fontSize: 11))),
    ],
  );

  Widget _bar(int value, int max, Color color, String name, double height) =>
      Tooltip(
        message: '$name: $value',
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('$value', style: const TextStyle(fontSize: 10, height: 1.2)),
            Container(width: 12, height: value / max * height, color: color),
          ],
        ),
      );

  String _monthLabel(String key) {
    final date = DateTime.tryParse('$key-01');
    if (date == null) return key;
    const names = [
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
    return '${names[date.month - 1]} ${date.year}';
  }
}

class _Donut extends CustomPainter {
  _Donut(this.values);
  final List<int> values;
  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(9);
    final total = values.fold(0, (a, b) => a + b);
    var angle = -math.pi / 2;
    for (final (i, count) in values.indexed) {
      final sweep = count / total * math.pi * 2;
      canvas.drawArc(
        rect,
        angle,
        sweep,
        false,
        Paint()
          ..color = _series[i % _series.length]
          ..strokeWidth = 14
          ..style = PaintingStyle.stroke,
      );
      angle += sweep;
    }
  }

  @override
  bool shouldRepaint(_Donut oldDelegate) => oldDelegate.values != values;
}
