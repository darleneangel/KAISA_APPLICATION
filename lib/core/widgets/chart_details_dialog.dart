import 'dart:math' as math;

import 'package:flutter/material.dart';

typedef ChartDetail = ({String title, String value, String? subtitle});

Future<void> showChartDetails(
  BuildContext context, {
  required String title,
  required String subtitle,
  required List<ChartDetail> rows,
  String? result,
  ValueChanged<int>? onOpen,
  IconData icon = Icons.analytics_outlined,
}) => showDialog<void>(
  context: context,
  builder: (_) => ChartDetailsDialog(
    title: title,
    subtitle: subtitle,
    rows: rows,
    result: result,
    icon: icon,
    onOpen: onOpen,
  ),
);

Future<void> showChartBreakdown(
  BuildContext context,
  String label,
  num count, {
  num? total,
  String unit = 'records',
}) => showChartDetails(
  context,
  title: label,
  subtitle: 'Aggregate breakdown for the current filters.',
  result: '$count $unit',
  rows: [
    (title: label, value: '$count', subtitle: 'Selected measure'),
    if (total != null)
      (
        title: 'Total',
        value: '$total',
        subtitle: 'All groups in the current scope',
      ),
    if (total != null && total > 0)
      (
        title: 'Share of total',
        value: '${(100 * count / total).toStringAsFixed(1)}%',
        subtitle: null,
      ),
  ],
);

class ChartDetailsDialog extends StatefulWidget {
  const ChartDetailsDialog({
    super.key,
    required this.title,
    required this.subtitle,
    required this.rows,
    required this.result,
    required this.icon,
    this.onOpen,
  });

  final String title, subtitle;
  final List<ChartDetail> rows;
  final String? result;
  final IconData icon;
  final ValueChanged<int>? onOpen;

  @override
  State<ChartDetailsDialog> createState() => _ChartDetailsDialogState();
}

class _ChartDetailsDialogState extends State<ChartDetailsDialog> {
  static const _size = 10;
  int _page = 0;
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _change(int delta) {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() => _page += delta);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final rows = widget.rows.skip(_page * _size).take(_size).toList();
    final pages = (widget.rows.length / _size).ceil();
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 610, maxHeight: 660),
        child: SizedBox(
          width: 610,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ColoredBox(
                color: colors.surfaceContainerLow,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 8, 16),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      CircleAvatar(
                        backgroundColor: colors.primaryContainer,
                        foregroundColor: colors.onPrimaryContainer,
                        child: Icon(widget.icon),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.title,
                              style: theme.textTheme.titleLarge,
                            ),
                            Text(
                              widget.subtitle,
                              style: theme.textTheme.bodySmall,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              widget.result ?? '${widget.rows.length} results',
                              style: theme.textTheme.labelLarge,
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close chart details',
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
              ),
              Flexible(
                child: ListView.separated(
                  controller: _scroll,
                  shrinkWrap: true,
                  padding: const EdgeInsets.all(16),
                  itemCount: rows.isEmpty ? 1 : rows.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    if (rows.isEmpty)
                      return const Center(
                        child: Text('No records in this selection.'),
                      );
                    final row = rows[index];
                    return Card(
                      margin: EdgeInsets.zero,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                        side: BorderSide(color: colors.outlineVariant),
                      ),
                      child: ListTile(
                        title: Text(row.title),
                        subtitle: row.subtitle == null && widget.onOpen == null
                            ? null
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (row.subtitle case final subtitle?)
                                    Text(subtitle),
                                  if (widget.onOpen != null)
                                    TextButton(
                                      onPressed: () {
                                        Navigator.pop(context);
                                        widget.onOpen!(_page * _size + index);
                                      },
                                      child: const Text('View Details'),
                                    ),
                                ],
                              ),
                        trailing: Text(
                          row.value,
                          style: theme.textTheme.titleMedium,
                        ),
                        onTap: widget.onOpen == null
                            ? null
                            : () {
                                Navigator.pop(context);
                                widget.onOpen!(_page * _size + index);
                              },
                      ),
                    );
                  },
                ),
              ),
              if (pages > 1)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    children: [
                      OutlinedButton(
                        onPressed: _page > 0 ? () => _change(-1) : null,
                        child: const Text('Previous'),
                      ),
                      Text('${_page + 1} of $pages'),
                      OutlinedButton(
                        onPressed: _page + 1 < pages ? () => _change(1) : null,
                        child: const Text('Next'),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

Widget chartDrilldown({required VoidCallback? onTap, required Widget child}) =>
    InkWell(onTap: onTap, child: child);

Widget chartRingDrilldown({
  required List<int> counts,
  required ValueChanged<int> onSelect,
  required Widget child,
}) => LayoutBuilder(
  builder: (context, bounds) {
    final total = counts.fold(0, (sum, value) => sum + value);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: total == 0
          ? null
          : (event) {
              final center = Offset(bounds.maxWidth / 2, bounds.maxHeight / 2);
              final point = event.localPosition - center;
              final radius = math.min(bounds.maxWidth, bounds.maxHeight) / 2;
              if (point.distance < radius * .3 || point.distance > radius)
                return;
              final turn =
                  (math.atan2(point.dy, point.dx) + math.pi / 2) %
                  (2 * math.pi);
              final position = turn * total / (2 * math.pi);
              var accumulated = 0;
              for (final (index, count) in counts.indexed) {
                accumulated += count;
                if (position < accumulated) {
                  onSelect(index);
                  break;
                }
              }
            },
      child: child,
    );
  },
);
